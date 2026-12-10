<?php

namespace Database\Seeders;

use App\Models\AuditChainEntry;
use App\Models\Campaign;
use App\Models\User;
use App\Services\PostQuantumAuditService;
use Illuminate\Database\Seeder;
use Illuminate\Support\Facades\Hash;

/**
 * Clean production bootstrap seeder:
 * Creates ONLY the initial Super Admin account, an active pilot campaign,
 * and the genesis ML-DSA-65 + SHA3-256 audit chain entry (zero dummy students).
 */
class ProductionSeeder extends Seeder
{
    public function run(): void
    {
        $audit = app(PostQuantumAuditService::class);

        $campaign = Campaign::firstOrCreate(
            ['slug' => 'fajr-pilot-2026'],
            [
                'name' => 'حملة رجال الفجر — التجربة الميدانية',
                'starts_at' => now()->toDateString(),
                'ends_at' => now()->addDays(45)->toDateString(),
                'points_base' => 10,
                'points_early' => 5,
                'points_helper' => 2,
                'max_freezes_per_month' => 2,
                'quorum_min_devices' => 3,
                'checkin_window_minutes' => 30,
                'status' => 'active',
            ]
        );

        $adminEmail = (string) config('fajr.seed_admin.email');
        $adminPassword = (string) config('fajr.seed_admin.password');
        $adminName = (string) config('fajr.seed_admin.name', 'مدير النظام العام');

        if ($adminEmail === '' || $adminEmail === 'admin@example.com' || $adminPassword === '' || $adminPassword === 'ChangeMeLocal123!') {
            throw new \RuntimeException('Refusing to run ProductionSeeder with default/empty SEED_ADMIN_EMAIL or SEED_ADMIN_PASSWORD.');
        }

        $admin = User::firstOrCreate(
            ['email' => $adminEmail],
            [
                'name' => $adminName,
                'username' => 'superadmin',
                'role' => User::ROLE_SUPER_ADMIN,
                'mosque_id' => null,
                'password' => Hash::make($adminPassword),
                'pin_hash' => null,
                'age_group' => User::AGE_ADULT,
                'trust_score' => 1.0000,
                'is_absolute_trusted' => true,
                'trust_override_reason' => 'حساب السوبر أدمن التأسيسي للإنتاج',
                'status' => 'active',
            ]
        );

        if (AuditChainEntry::count() === 0) {
            $audit->record(
                action: 'production_genesis_initialized',
                payload: ['campaign' => $campaign->slug, 'env' => config('app.env')],
                actorId: $admin->id,
                mosqueId: null,
                subjectType: 'campaign',
                subjectId: $campaign->id,
            );
        }
    }
}
