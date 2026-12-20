<?php

namespace App\Http\Middleware;

use App\Models\User;
use Closure;
use Illuminate\Contracts\Encryption\DecryptException;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Str;
use Symfony\Component\HttpFoundation\Cookie;
use Symfony\Component\HttpFoundation\Response;

final class ConsoleSession
{
    // Only the console opts in. Native clients and direct API consumers keep bearer auth.
    public function handle(Request $request, Closure $next): Response
    {
        $nonce = (string) $request->header('X-Fajr-Console', '');
        if ($nonce === '') {
            return $next($request);
        }

        $secure = ! app()->environment('local', 'testing') || $request->isSecure();
        // The Laravel cookie helper inherits SESSION_DOMAIN, forbidden for __Host- cookies.
        $name = $secure ? '__Host-fajr-console' : 'fajr-console-local';
        $gate = (string) config('fajr.admin_gate_key', '');
        if ($request->is('api/v1/auth/login') && $nonce === 'start') {
            $response = $next($request);
            if (! $response instanceof JsonResponse || ! $response->isSuccessful()) {
                return $response;
            }
            $data = $response->getData(true);
            if (($data['user']['role'] ?? null) !== User::ROLE_SUPER_ADMIN) {
                return $response;
            }
            $id = Str::random(48);
            $payload = Crypt::encryptString(json_encode([
                'id' => $id,
                'token' => $data['token'],
                'gate' => hash('sha256', $gate),
            ], JSON_THROW_ON_ERROR));
            unset($data['token']);
            $response->setData([...$data, 'console_id' => $id]);
            $response->headers->set('Cache-Control', 'private, no-store');

            return $response->withCookie(Cookie::create($name, $payload, now()->addHours(12), secure: $secure, sameSite: Cookie::SAMESITE_STRICT));
        }

        if (! $request->is('api/v1/admin/*', 'api/v1/auth/logout')) {
            return $next($request);
        }

        // Neither the cookie nor the tab identifier is sufficient by itself.
        try {
            $session = json_decode(Crypt::decryptString((string) $request->cookie($name)), true);
        } catch (DecryptException) {
            $session = null;
        }
        if (! is_array($session) || ! isset($session['token'], $session['id'], $session['gate'])
            || ! hash_equals($session['id'], $nonce)
            || ! hash_equals($session['gate'], hash('sha256', $gate))) {
            return response()->json(['message' => 'انتهت الجلسة. سجّل الدخول مجدداً.'], 401);
        }

        // Continue through the normal gate, Sanctum expiry, role and activity checks.
        $request->headers->set('Authorization', 'Bearer '.$session['token']);
        $request->headers->set('X-Fajr-Admin-Gate', $gate);
        $response = $next($request);
        $response->headers->set('Cache-Control', 'private, no-store');
        if ($request->is('api/v1/auth/logout') && $response instanceof JsonResponse) {
            $response->withCookie(Cookie::create($name, null, 1, secure: $secure, sameSite: Cookie::SAMESITE_STRICT));
        }

        return $response;
    }
}
