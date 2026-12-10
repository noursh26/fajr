<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Stealth Admin Gate Middleware:
 * Runs at the front of the API pipeline (BEFORE Sanctum auth) so any probe to
 * `/api/v1/admin/*` without the exact cryptographic `X-Fajr-Admin-Gate` header
 * silently receives `404 Not Found` (never leaking 401/403 route existence).
 */
class VerifyAdminGate
{
    public function handle(Request $request, Closure $next): Response
    {
        if (! $request->is('api/v1/admin', 'api/v1/admin/*')) {
            return $next($request);
        }

        $configuredKey = (string) config('fajr.admin_gate_key', '');

        if ($configuredKey !== '') {
            $providedKey = (string) $request->header('X-Fajr-Admin-Gate', '');
            if ($providedKey === '' || ! hash_equals($configuredKey, $providedKey)) {
                return response()->json(['message' => 'Not Found'], 404);
            }
        }

        return $next($request);
    }
}
