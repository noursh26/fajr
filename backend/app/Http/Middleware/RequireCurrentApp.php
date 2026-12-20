<?php

namespace App\Http\Middleware;

use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Refuses mobile endpoints to installs older than FAJR_MIN_APP_BUILD, with a message
 * the app shows as-is. Old installs cannot read newer peers' QR/Bluetooth codes and
 * otherwise fail at the mosque without saying why. Builds sent no header before
 * this check existed; local/dev builds send 0 and are let through.
 */
class RequireCurrentApp
{
    public function handle(Request $request, Closure $next): Response
    {
        $minimum = (int) config('fajr.min_app_build', 0);
        $header = $request->header('X-Fajr-App-Build');
        $build = is_numeric($header) ? (int) $header : null;

        if ($minimum > 0 && $build !== 0 && ($build === null || $build < $minimum)) {
            $url = rtrim((string) config('fajr.app_download_url'), '/');

            return response()->json([
                'message' => 'نسخة التطبيق قديمة ولم تعد تعمل مع المسجد. حمّل آخر نسخة من '.$url.' ثم سجّل الدخول.',
                'code' => 'APP_UPDATE_REQUIRED',
                'download_url' => $url,
            ], 426);
        }

        return $next($request);
    }
}
