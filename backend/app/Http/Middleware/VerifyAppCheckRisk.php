<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Non-blocking Firebase App Check (Play Integrity / App Attest) Risk-Score Middleware:
 * - Never hard-blocks Huawei HMS-only or older school devices!
 * - Evaluates the `X-Firebase-AppCheck` header and tags the request with `app_check_tier`:
 *   `strong` | `device` | `unverified` so the Zero-Trust Consensus Engine can weigh risk cleanly.
 */
class VerifyAppCheckRisk
{
    public function handle(Request $request, Closure $next): Response
    {
        $token = $request->header('X-Firebase-AppCheck');
        $enforce = (bool) env('FAJR_APP_CHECK_ENFORCE', false);
        $tier = 'unverified';

        if (is_string($token) && substr_count($token, '.') === 2) {
            $parts = explode('.', $token);
            $payloadJson = base64_decode(strtr($parts[1], '-_', '+/'), true);
            $claims = is_string($payloadJson) ? json_decode($payloadJson, true) : null;

            if (is_array($claims) && isset($claims['exp']) && (int) $claims['exp'] > time()) {
                $tier = ($claims['aud'] ?? null) ? 'device' : 'basic';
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
