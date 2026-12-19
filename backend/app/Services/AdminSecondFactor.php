<?php

namespace App\Services;

use App\Models\User;
use Illuminate\Support\Facades\Cache;
use PragmaRX\Google2FA\Google2FA;

class AdminSecondFactor
{
    public function accept(User $admin, string $otp): bool
    {
        $secret = config('fajr.admin_totp_secrets.'.$admin->id);
        if (! is_string($secret) || $secret === '') {
            return ! config('fajr.require_admin_totp');
        }
        if (! preg_match('/^\d{6}$/D', $otp) || ! (new Google2FA)->verifyKey($secret, $otp, 1)) {
            return false;
        }

        return Cache::add('admin-code:'.$admin->id.':'.hash('sha256', $otp), 1, 120);
    }
}
