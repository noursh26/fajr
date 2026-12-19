<?php

namespace App\Services;

use App\Models\User;
use App\Models\UserDevice;
use Illuminate\Support\Facades\DB;

class DeviceIdentity
{
    public function __construct(private CryptoEnvelopeService $crypto) {}

    public function bind(User $user, array $fields, string $seed): string
    {
        $key = base64_decode($fields['public_key_ed25519'], true);
        abort_unless(is_string($key) && strlen($key) === SODIUM_CRYPTO_SIGN_PUBLICKEYBYTES, 422, 'مفتاح الجهاز غير صالح.');

        return DB::transaction(function () use ($user, $fields, $seed, $key) {
            $device = UserDevice::firstOrCreate(['device_uid' => $fields['device_uid']], [
                'user_id' => $user->id, 'platform' => $fields['platform'] ?? 'android', 'sig_alg' => 'ed25519',
                'public_key_ed25519' => base64_encode($key),
                'ble_ephemeral_seed_encrypted' => $this->crypto->encryptSeed($seed),
                'last_synced_at' => now()->utc(), 'is_active' => true,
            ]);
            $device = UserDevice::lockForUpdate()->findOrFail($device->id);
            abort_unless($device->is_active && $device->user_id === $user->id &&
                hash_equals($device->public_key_ed25519, base64_encode($key)), 409, 'تغيّر ارتباط الجهاز. تواصل مع الإدارة لاستعادته.');

            return $this->crypto->decryptSeed($device->ble_ephemeral_seed_encrypted);
        });
    }
}
