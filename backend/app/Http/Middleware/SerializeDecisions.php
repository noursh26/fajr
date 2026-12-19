<?php

namespace App\Http\Middleware;

use App\Models\User;
use Closure;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Laravel\Sanctum\PersonalAccessToken;
use Symfony\Component\HttpFoundation\Response;

class SerializeDecisions
{
    public function handle(Request $request, Closure $next): Response
    {
        if ($request->is('api/v1/admin/*')) {
            $token = $request->user()?->currentAccessToken();
            if ($token instanceof PersonalAccessToken) {
                abort_unless($token->name === 'admin-web' && $request->user()->role === User::ROLE_SUPER_ADMIN, 403);
                $sensitive = $request->isMethod('DELETE') ||
                    (! $request->isMethodSafe() && $request->is('api/v1/admin/users/*', 'api/v1/admin/point-adjustments', 'api/v1/admin/checkins/*'));
                if ($sensitive && $token->created_at->lt(now()->subMinutes(30))) {
                    $token->delete();

                    return response()->json(['message' => 'أعد تسجيل الدخول لحماية هذه العملية.'], 401);
                }
            }
        }
        if ($request->isMethodSafe()) {
            return $next($request);
        }

        return DB::transaction(function () use ($request, $next) {
            DB::table('decision_locks')->where('scope', 'admin')->lockForUpdate()->first();
            foreach ($request->route()->parameters() as $name => $model) {
                if ($model instanceof Model) {
                    $request->route()->setParameter($name, $model->newQuery()->lockForUpdate()->findOrFail($model->getKey()));
                }
            }

            return $next($request);
        }, 3);
    }
}
