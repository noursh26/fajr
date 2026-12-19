<?php

namespace App\Http\Middleware;

use Closure;
use Firebase\JWT\JWK;
use Firebase\JWT\JWT;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Symfony\Component\HttpFoundation\Response;

/** Only a verified Firebase token earns the device tier. Enforcement is opt-in. */
class VerifyAppCheckRisk
{
    public function handle(Request $request, Closure $next): Response
    {
        $token = $request->header('X-Firebase-AppCheck');
        $enforce = config('fajr.app_check_enforce');
        $tier = 'unverified';
        $number = config('fajr.project_number');
        if (is_string($token) && strlen($token) < 8192 && $number && config('fajr.app_ids')) {
            try {
                $jwks = Cache::remember('firebase-appcheck-keys', 21600, fn () => Http::timeout(4)->get('https://firebaseappcheck.googleapis.com/v1/jwks')->throw()->json());
                $headers = new \stdClass;
                $claims = JWT::decode($token, JWK::parseKeySet($jwks, 'RS256'), $headers);
                if (($headers->alg ?? '') === 'RS256' && ($headers->typ ?? '') === 'JWT'
                    && ($claims->iss ?? '') === "https://firebaseappcheck.googleapis.com/$number"
                    && in_array("projects/$number", (array) ($claims->aud ?? []), true)
                    && in_array($claims->sub ?? null, config('fajr.app_ids'), true)
                    && ($claims->exp ?? 0) > time()) {
                    $tier = 'device';
                }
            } catch (\Throwable) {
                $tier = 'unverified';
            }
        }

        if ($enforce && $tier === 'unverified') {
            return response()->json([
                'message' => 'يتطلب هذا المسار شهادة سلامة تطبيق صالحة.',
                'code' => 'APP_CHECK_REQUIRED',
            ], 401);
        }

        $request->attributes->set('app_check_tier', $tier);

        return $next($request);
    }
}
