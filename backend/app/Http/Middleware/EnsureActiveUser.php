<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Sanctum only checks that a token exists. A suspended or deleted account must lose access
 * immediately, even with a token that was issued before the suspension.
 */
class EnsureActiveUser
{
    public function handle(Request $request, Closure $next): Response
    {
        $user = $request->user();
        if ($user && $user->status !== 'active') {
            $token = $user->currentAccessToken();
            if ($token instanceof \Laravel\Sanctum\PersonalAccessToken) {
                $token->delete();
            }

            return response()->json([
                'message' => 'الحساب غير مفعّل حالياً. تواصل مع مشرف المسجد.',
                'code' => 'ACCOUNT_INACTIVE',
            ], 401);
        }

        return $next($request);
    }
}
