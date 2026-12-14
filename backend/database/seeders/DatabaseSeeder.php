<?php

namespace Database\Seeders;

use App\Models\AuditChainEntry;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\MosqueQuorumRun;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use App\Models\UserDevice;
use App\Services\CryptoEnvelopeService;
use App\Services\PostQuantumAuditService;
use Carbon\CarbonImmutable;
use Illuminate\Database\Seeder;
use Illuminate\Support\Facades\Hash;

class DatabaseSeeder extends Seeder
{
    public function run(): void
    {
        if (! app()->environment(['local', 'testing'])) {
            throw new \LogicException('The demo seeder is only available in local and testing environments.');
        }

        $crypto = app(CryptoEnvelopeService::class);
        $audit = app(PostQuantumAuditService::class);

        $campaign = Campaign::firstOrCreate(
            ['slug' => 'fajr-pilot-2026'],
            [
                'name' => 'حملة رجال الفجر — التجربة الميدانية',
                'starts_at' => now()->subDays(7)->toDateString(),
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

        // Demo points rules (editable from the admin console → «النقاط»)
        if (! $campaign->pointRules()->exists()) {
            $demoRules = [
                ['name' => 'حضور الفجر', 'kind' => 'completion', 'config' => ['points' => 10]],
                ['name' => 'التبكير', 'kind' => 'early_bonus', 'config' => ['points' => 5]],
                ['name' => 'نقاط الاستمرار', 'kind' => 'escalating', 'config' => ['base' => 0, 'step' => 1, 'max' => 10, 'on_break' => 'percent', 'break_value' => 50]],
                ['name' => 'أسبوع كامل', 'kind' => 'streak_bonus', 'config' => ['length' => 7, 'points' => 30, 'repeat' => true]],
                ['name' => 'شهر الثبات', 'kind' => 'streak_bonus', 'config' => ['length' => 30, 'points' => 150, 'repeat' => false]],
            ];
            foreach ($demoRules as $order => $rule) {
                $campaign->pointRules()->create($rule + ['sort_order' => $order, 'is_active' => true]);
            }
        }

        $mosque1 = Mosque::firstOrCreate(
            ['name' => 'مسجد النور الكبير'],
            [
                'city' => 'عمّان',
                'country' => 'JO',
                'latitude' => 31.9539000,
                'longitude' => 35.9106000,
                'geofence_radius_m' => 100,
                'timezone' => 'Asia/Amman',
                'calc_method' => 'JORDAN',
                'adhan_offset_min' => 0,
                'iqamah_offset_min' => 20,
                'status' => 'active',
            ]
        );

        $mosque2 = Mosque::firstOrCreate(
            ['name' => 'مسجد التقوى'],
            [
                'city' => 'إربد',
                'country' => 'JO',
                'latitude' => 32.5568000,
                'longitude' => 35.8469000,
                'geofence_radius_m' => 100,
                'timezone' => 'Asia/Amman',
                'calc_method' => 'JORDAN',
                'adhan_offset_min' => 0,
                'iqamah_offset_min' => 20,
                'status' => 'active',
            ]
        );

        // Local Dev Super Admin (configured via SEED_ADMIN_EMAIL / SEED_ADMIN_PASSWORD — NEVER use defaults in production!)
        $adminEmail = (string) config('fajr.seed_admin.email', 'admin@example.com');
        $adminPassword = (string) (config('fajr.seed_admin.password') ?: 'ChangeMeLocal123!');

        $admin = User::firstOrCreate(
            ['email' => $adminEmail],
            [
                'name' => 'مدير النظام العام',
                'username' => 'superadmin',
                'role' => User::ROLE_SUPER_ADMIN,
                'mosque_id' => $mosque1->id,
                'password' => Hash::make($adminPassword),
                'pin_hash' => Hash::make('999999'),
                'age_group' => User::AGE_ADULT,
                'trust_score' => 1.0000,
                'is_absolute_trusted' => true,
                'trust_override_reason' => 'حساب السوبر أدمن التأسيسي',
                'status' => 'active',
            ]
        );

        // Absolute-Trusted Imam / Supervisor (Root Anchor!)
        $imam = User::firstOrCreate(
            ['username' => 'imam_alnoor'],
            [
                'name' => 'الشيخ عبد الله الخطيب',
                'short_code' => '1001',
                'role' => User::ROLE_COORDINATOR,
                'mosque_id' => $mosque1->id,
                'pin_hash' => Hash::make('123456'),
                'age_group' => User::AGE_ADULT,
                'trust_score' => 1.0000,
                'is_absolute_trusted' => true,
                'trust_override_reason' => 'إمام المسجد — مشرف موثوق مطلقاً',
                'trust_override_by' => $admin->id,
                'diversity_index' => 0.9500,
                'status' => 'active',
            ]
        );

        // Two Low/Mid-Trust Supervisors (Demonstrate Co-Signing Quorum!)
        $supA = User::firstOrCreate(
            ['username' => 'sup_bilal'],
            [
                'name' => 'بلال السالم',
                'short_code' => '1002',
                'role' => User::ROLE_COORDINATOR,
                'mosque_id' => $mosque1->id,
                'pin_hash' => Hash::make('123456'),
                'age_group' => User::AGE_ADULT,
                'trust_score' => 0.5500,
                'is_absolute_trusted' => false,
                'diversity_index' => 0.6500,
                'status' => 'active',
            ]
        );

        $supB = User::firstOrCreate(
            ['username' => 'sup_tariq'],
            [
                'name' => 'طارق المنصور',
                'short_code' => '1003',
                'role' => User::ROLE_COORDINATOR,
                'mosque_id' => $mosque1->id,
                'pin_hash' => Hash::make('123456'),
                'age_group' => User::AGE_ADULT,
                'trust_score' => 0.5000,
                'is_absolute_trusted' => false,
                'diversity_index' => 0.5500,
                'status' => 'active',
            ]
        );

        // Sample Students across Child (phoneless), Middle, and High school
        $studentsData = [
            ['name' => 'أحمد العتيبي', 'username' => 'ahmad_01', 'short_code' => '2001', 'age_group' => 'high', 'has_phone' => true, 'trust' => 0.78, 'mosque' => $mosque1->id, 'points' => 120, 'streak' => 8, 'early' => 6],
            ['name' => 'عمر الزهراني', 'username' => 'omar_02', 'short_code' => '2002', 'age_group' => 'high', 'has_phone' => true, 'trust' => 0.64, 'mosque' => $mosque1->id, 'points' => 105, 'streak' => 7, 'early' => 5],
            ['name' => 'يوسف الحسن', 'username' => 'yousef_03', 'short_code' => '2003', 'age_group' => 'middle', 'has_phone' => true, 'trust' => 0.42, 'mosque' => $mosque1->id, 'points' => 75, 'streak' => 5, 'early' => 3],
            ['name' => 'زيد الصغير', 'username' => 'zaid_child', 'short_code' => '2004', 'age_group' => 'child', 'has_phone' => false, 'trust' => 0.22, 'mosque' => $mosque1->id, 'points' => 60, 'streak' => 4, 'early' => 4],
            ['name' => 'أنس الابتدائي', 'username' => 'anas_child', 'short_code' => '2005', 'age_group' => 'child', 'has_phone' => false, 'trust' => 0.18, 'mosque' => $mosque1->id, 'points' => 45, 'streak' => 3, 'early' => 2],
            ['name' => 'حمزة الخالد', 'username' => 'hamza_06', 'short_code' => '3001', 'age_group' => 'high', 'has_phone' => true, 'trust' => 0.72, 'mosque' => $mosque2->id, 'points' => 110, 'streak' => 7, 'early' => 6],
            ['name' => 'معاذ النجار', 'username' => 'muath_07', 'short_code' => '3002', 'age_group' => 'middle', 'has_phone' => true, 'trust' => 0.38, 'mosque' => $mosque2->id, 'points' => 70, 'streak' => 5, 'early' => 2],
        ];

        $students = [];
        foreach ($studentsData as $sd) {
            $u = User::firstOrCreate(
                ['username' => $sd['username']],
                [
                    'name' => $sd['name'],
                    'short_code' => $sd['short_code'],
                    'role' => User::ROLE_STUDENT,
                    'mosque_id' => $sd['mosque'],
                    'pin_hash' => Hash::make('1234'),
                    'age_group' => $sd['age_group'],
                    'has_phone' => $sd['has_phone'],
                    'trust_score' => $sd['trust'],
                    'diversity_index' => min(0.95, $sd['trust']),
                    'status' => 'active',
                ]
            );
            $students[$sd['username']] = $u;

            if ($sd['has_phone'] && ! $u->activeDevice) {
                $kp = sodium_crypto_sign_keypair();
                $pub = base64_encode(sodium_crypto_sign_publickey($kp));
                UserDevice::create([
                    'user_id' => $u->id,
                    'device_uid' => 'seed-dev-'.$u->id,
                    'platform' => 'android',
                    'sig_alg' => 'ed25519',
                    'public_key_ed25519' => $pub,
                    'ble_ephemeral_seed_encrypted' => $crypto->encryptSeed($crypto->generateDeviceBleSeed()),
                    'app_check_tier' => 'device',
                    'is_active' => true,
                ]);
            }

            StreakState::firstOrCreate(
                ['student_id' => $u->id, 'campaign_id' => $campaign->id],
                [
                    'current_streak' => $sd['streak'],
                    'longest_streak' => $sd['streak'],
                    'total_points' => $sd['points'],
                    'checkin_points' => $sd['points'],
                    'early_count' => $sd['early'],
                    'approved_days' => $sd['streak'],
                    'last_approved_date' => now('Asia/Amman')->toDateString(),
                ]
            );
        }

        // Seed today's sample Quorum Run & Transparency Event for the Admin Dashboard
        $today = CarbonImmutable::now('Asia/Amman')->toDateString();

        MosqueQuorumRun::firstOrCreate(
            ['mosque_id' => $mosque1->id, 'fajr_date' => $today],
            [
                'main_cluster_size' => 5,
                'main_cluster_user_ids' => [$imam->id, $supA->id, $students['ahmad_01']->id, $students['omar_02']->id, $students['yousef_03']->id],
                'cumulative_trust' => 3.3900,
                'has_absolute_anchor' => true,
                'sybil_islands_rejected' => 1,
                'sybil_details_json' => [['user_ids' => [], 'size' => 2, 'trust_sum' => 0.20, 'note' => 'جزيرة معزولة تجريبية مرفوضة']],
                'status' => 'valid',
                'computed_at' => now()->utc(),
            ]
        );

        $childCheckin = Checkin::firstOrCreate(
            ['campaign_id' => $campaign->id, 'student_id' => $students['zaid_child']->id, 'fajr_date' => $today],
            [
                'mosque_id' => $mosque1->id,
                'checked_in_mosque_id' => $mosque1->id,
                'primary_method' => 'supervisor_direct',
                'in_main_cluster' => true,
                'cumulative_witness_weight' => 1.0000,
                'confidence_score' => 1.0000,
                'status' => Checkin::STATUS_APPROVED,
                'is_early' => true,
                'points_awarded' => 15,
                'synced_at' => now()->utc(),
            ]
        );

        CheckinWitness::firstOrCreate(
            ['checkin_id' => $childCheckin->id, 'witness_user_id' => $imam->id],
            [
                'witness_trust_snapshot' => 1.0000,
                'witness_is_absolute' => true,
                'witness_verified_present_today' => true,
                'captured_at_utc' => now()->utc(),
            ]
        );

        if (! SupervisorTransparencyEvent::where('checkin_id', $childCheckin->id)->exists()) {
            SupervisorTransparencyEvent::create([
                'mosque_id' => $mosque1->id,
                'fajr_date' => $today,
                'checkin_id' => $childCheckin->id,
                'actor_user_id' => $imam->id,
                'student_id' => $students['zaid_child']->id,
                'action_type' => 'direct_high_trust_checkin',
                'actor_trust_snapshot' => 1.0000,
                'summary_ar' => 'قام المشرف (الشيخ عبد الله الخطيب) بتسجيل حضور (زيد الصغير) بتسجيل إشرافي مباشر — شفافية كاملة لباقي المشرفين.',
                'notified_supervisors_count' => 2,
            ]);
        }

        // Low-trust awaiting quorum check-in demo
        $pendingChildCheckin = Checkin::firstOrCreate(
            ['campaign_id' => $campaign->id, 'student_id' => $students['anas_child']->id, 'fajr_date' => $today],
            [
                'mosque_id' => $mosque1->id,
                'checked_in_mosque_id' => $mosque1->id,
                'primary_method' => 'supervisor_direct',
                'cumulative_witness_weight' => 0.5500,
                'confidence_score' => 0.5500,
                'status' => Checkin::STATUS_AWAITING_QUORUM,
                'is_early' => true,
                'points_awarded' => 0,
                'synced_at' => now()->utc(),
            ]
        );

        CheckinWitness::firstOrCreate(
            ['checkin_id' => $pendingChildCheckin->id, 'witness_user_id' => $supA->id],
            [
                'witness_trust_snapshot' => 0.5500,
                'witness_is_absolute' => false,
                'witness_verified_present_today' => true,
                'captured_at_utc' => now()->utc(),
            ]
        );

        if (! SupervisorTransparencyEvent::where('checkin_id', $pendingChildCheckin->id)->exists()) {
            SupervisorTransparencyEvent::create([
                'mosque_id' => $mosque1->id,
                'fajr_date' => $today,
                'checkin_id' => $pendingChildCheckin->id,
                'actor_user_id' => $supA->id,
                'student_id' => $students['anas_child']->id,
                'action_type' => 'quorum_cosign_started',
                'actor_trust_snapshot' => 0.5500,
                'summary_ar' => 'بادر (بلال السالم) بتسجيل حضور (أنس الابتدائي) بثقة جزئية (55%) — بانتظار تأييد مشرفين حاضرين اليوم لإكمال النصاب (متبقٍ 45%).',
                'notified_supervisors_count' => 2,
            ]);
        }

        // Seed 1 realistic pending Streak Freeze excuse for Admin review testing
        StreakFreeze::firstOrCreate(
            [
                'student_id' => $students['yousef_03']->id,
                'campaign_id' => $campaign->id,
                'fajr_date' => $today,
            ],
            [
                'reason' => 'ارتفاع حرارة ومرض طارئ (عذر طبي)',
                'status' => 'pending',
            ]
        );

        // Record genesis ML-DSA-65 signed audit entry if chain is empty
        if (AuditChainEntry::count() === 0) {
            $audit->record(
                action: 'system_genesis_seeded',
                payload: ['campaign' => $campaign->slug, 'mosques' => [$mosque1->name, $mosque2->name]],
                actorId: $admin->id,
                mosqueId: $mosque1->id,
                subjectType: 'campaign',
                subjectId: $campaign->id,
            );
        }
    }
}
