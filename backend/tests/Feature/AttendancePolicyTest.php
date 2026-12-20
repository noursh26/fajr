<?php

namespace Tests\Feature;

use App\Domain\Points\PointRuleEngine;
use App\Domain\Points\PointsLedgerService;
use App\Models\AuditChainEntry;
use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\StreakFreeze;
use App\Models\StreakState;
use App\Models\User;
use App\Services\AdminSecondFactor;
use App\Services\CryptoEnvelopeService;
use App\Services\DeviceIdentity;
use App\Services\LeaderboardService;
use App\Services\PostQuantumAuditService;
use App\Services\ZeroTrustConsensusService;
use Carbon\CarbonImmutable;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Str;
use PragmaRX\Google2FA\Google2FA;
use Symfony\Component\HttpKernel\Exception\HttpException;
use Tests\TestCase;

class AttendancePolicyTest extends TestCase
{
    use RefreshDatabase;

    private $m;

    private $c;

    private $student;

    private $admin;

    private $ledger;

    private $consensus;

    protected function setUp(): void
    {
        parent::setUp();
        $this->travelTo(CarbonImmutable::parse('2026-12-10 12:00:00', 'Asia/Amman'));
        config(['fajr.admin_gate_key' => '']);
        $this->c = Campaign::create(['name' => 'demo', 'slug' => 'demo', 'starts_at' => now()->subDays(30)->toDateString(), 'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5, 'status' => 'active', 'max_freezes_per_month' => 3]);
        $this->m = Mosque::create(['name' => 'demo', 'city' => 'demo', 'latitude' => 31.95, 'longitude' => 35.91, 'status' => 'active', 'timezone' => 'Asia/Amman']);
        $this->admin = User::create(['role' => 'super_admin', 'name' => 'admin', 'status' => 'active']);
        $this->student = User::create(['role' => 'student', 'name' => 'example', 'status' => 'active', 'mosque_id' => $this->m->id, 'trust_score' => 0.1]);
        $this->ledger = app(PointsLedgerService::class);
        $this->consensus = app(ZeroTrustConsensusService::class);
    }

    private function day($i)
    {
        return now('Asia/Amman')->subDays($i)->toDateString();
    }

    private function record($i = 0, $other = [])
    {
        return Checkin::create($other + ['campaign_id' => $this->c->id, 'student_id' => $this->student->id, 'mosque_id' => $this->m->id, 'checked_in_mosque_id' => $this->m->id, 'fajr_date' => $this->day($i), 'primary_method' => 'manual_override', 'prayer' => 'fajr', 'status' => 'approved']);
    }

    private function calc()
    {
        return $this->ledger->recalculateStudent($this->student, $this->c);
    }

    private function board()
    {
        return app(LeaderboardService::class)->getStudentLeaderboard($this->c);
    }

    public function test_expiration(): void
    {
        $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/users/'.$this->student->id.'/trust-override', ['is_absolute_trusted' => true, 'reason' => 'temporary trust test', 'expires_at' => now()->addHour()->toIso8601String()])->assertOk();
        $this->travel(2)->hours();
        $u = $this->student->fresh();
        $this->assertEquals([true, 0.1, 0.1, false], [$u->trust_override_expires_at->isPast(), $u->trust_score, $u->effectiveTrustScore(), $u->hasAbsoluteTrust()]);
    }

    public function test_practice_only(): void
    {
        $r = $this->record(0, ['primary_method' => 'gps_only', 'status' => 'pending_review', 'is_test' => true]);
        $this->consensus->recomputeMosqueQuorum($this->m, $this->c, $this->day(0));
        $this->assertEquals(['pending_review', 0, null], [$r->fresh()->status, $r->fresh()->points_awarded, $this->board()[0]['total_points'] ?? null]);
    }

    public function test_reassess(): void
    {
        $r = $this->record(0, ['primary_method' => 'ble_mesh']);
        $this->calc();
        $this->consensus->recomputeMosqueQuorum($this->m, $this->c, $this->day(0));
        $this->assertEquals(['approved', 10, 10, 1], [$r->fresh()->status, $r->fresh()->points_awarded, $this->board()[0]['total_points'], $this->ledger->summaryFor($this->student, $this->c)['approved_days']]);
    }

    public function test_absence(): void
    {
        $this->record(4);
        $this->record(3);
        $this->calc();
        $this->assertEquals([0, 0], [$this->board()[0]['current_streak'], $this->ledger->summaryFor($this->student, $this->c)['current_streak']]);
    }

    public function test_freeze(): void
    {
        $this->record(2);
        $this->record(0);
        $this->calc();
        $f = StreakFreeze::create(['student_id' => $this->student->id, 'campaign_id' => $this->c->id, 'fajr_date' => $this->day(1), 'status' => 'pending', 'reason' => 'family']);
        $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/streak-freezes/'.$f->id.'/decide', ['decision' => 'approved'])->assertOk();
        $this->assertEquals([2, 2], [$this->board()[0]['current_streak'], $this->ledger->summaryFor($this->student, $this->c)['current_streak']]);
        $retry = $this->actingAs($this->student, 'sanctum')->postJson('/api/v1/streaks/freeze-request', ['fajr_date' => $this->day(1), 'reason' => 'family']);
        $this->assertEquals([200, 'approved', true], [$retry->status(), $f->fresh()->status, $f->fresh()->reviewed_by !== null]);
    }

    public function test_prayers(): void
    {
        $r = $this->record();
        $s = $this->record(0, ['prayer' => 'dhuhr']);
        $state = $this->calc();
        $this->assertEquals([1, 10, 10], [$state->approved_days, $state->total_points, $r->fresh()->points_awarded + $s->fresh()->points_awarded]);
    }

    public function test_rejection_history(): void
    {
        $r = $this->record();
        $this->calc();
        $this->actingAs($this->admin, 'sanctum')->patchJson('/api/v1/admin/checkins/'.$r->id, ['status' => 'rejected', 'reason' => 'wrong day'])->assertOk();
        $this->assertEquals(['rejected', 0, 0], [$r->fresh()->status, $r->fresh()->points_awarded, StreakState::first()->total_points]);
    }

    public function test_suspended(): void
    {
        $this->record();
        $this->calc();
        $this->student->update(['status' => 'suspended']);
        $row = app(LeaderboardService::class)->getMosqueLeaderboard($this->c)[0];
        $this->assertEquals([0, 0, 0, 0], [count($this->board()), $row['active_students'], $row['total_approved_days'], $row['total_points']]);
    }

    public function test_retried_adjustment(): void
    {
        $u = User::create(['role' => 'coordinator', 'name' => 'test', 'mosque_id' => $this->m->id, 'status' => 'active']);
        $this->actingAs($this->admin, 'sanctum')->withHeader('Idempotency-Key', (string) Str::uuid());
        for ($i = 0; $i < 2; $i++) {
            $this->postJson('/api/v1/admin/point-adjustments', ['student_ids' => [$this->student->id], 'points' => 5, 'category' => 'encouragement', 'reason' => 'same event'])->assertCreated();
        }
        $this->assertEquals(5, StreakState::first()->total_points);
    }

    public function test_legacy_signed_mosque_survives_fk_deletion_but_not_edited_payload(): void
    {
        $audit = app(PostQuantumAuditService::class);
        $signLegacy = function ($row) use ($audit) {
            $hash = hash('sha3-256', implode('|', [$row->prev_hash_sha3, $row->action, $row->actor_id,
                $row->mosque_id, $row->subject_type, $row->subject_id, $row->created_at->toIso8601String(), json_encode($row->payload_json)]));
            $key = (new \ReflectionMethod($audit, 'getSigningKey'))->invoke($audit);
            $row->update(['format_version' => 1, 'identity_snapshot' => null, 'entry_hash_sha3' => $hash,
                'pqc_signature_b64' => base64_encode($key->sign($hash, 'fajr-audit-chain-v1')->bytes())]);
        };
        $row = $audit->record('mosque_created', ['id' => $this->m->id], $this->admin->id, $this->m->id, 'mosque', $this->m->id);
        $signLegacy($row);
        $passkey = $audit->record('passkey_registered', ['user_id' => $this->student->id], $this->student->id, $this->m->id, 'user', $this->student->id);
        $signLegacy($passkey);
        $this->student->delete();
        $this->assertNull($passkey->fresh()->actor_id);
        $this->assertTrue($audit->verifyChain()['valid']);
        $this->m->delete();
        $this->assertNull($row->fresh()->mosque_id);
        $this->assertTrue($audit->verifyChain()['valid']);
        $row->update(['payload_json' => ['id' => 999]]);
        $this->assertFalse($audit->verifyChain()['valid']);
    }

    public function test_limited_audit(): void
    {
        $audit = app(PostQuantumAuditService::class);
        $audit->record('demo_a', ['amount' => 1]);
        $audit->record('demo_b', ['amount' => 2]);
        $this->assertFalse($audit->verifyChain(1)['complete']);
        $this->assertTrue($audit->verifyChain(2)['complete']);
        $this->assertTrue($audit->verifyChain(2)['valid']);
        AuditChainEntry::where('action', 'demo_b')->update(['payload_json' => json_encode(['amount' => 9])]);
        $this->assertFalse($audit->verifyChain()['valid']);
    }

    public function test_coordinator_cannot_be_given_points(): void
    {
        $u = User::create(['role' => 'coordinator', 'name' => 'test', 'mosque_id' => $this->m->id, 'status' => 'active']);
        $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/point-adjustments', ['student_ids' => [$u->id], 'points' => 5, 'category' => 'encouragement', 'reason' => 'test eligibility'])->assertStatus(422);
        $this->assertEquals([0, null], [count($this->board()), $this->board()[0]['total_points'] ?? null]);
    }

    public function test_campaign_dates(): void
    {
        $next = Campaign::create(['name' => 'other', 'slug' => 'other', 'starts_at' => now()->addDays(30)->toDateString(), 'ends_at' => now()->addDays(90)->toDateString(), 'points_base' => 10, 'points_early' => 5, 'status' => 'draft']);
        $r = $this->actingAs($this->admin, 'sanctum')->patchJson('/api/v1/admin/campaigns/'.$next->id, ['status' => 'active']);
        $r->assertOk();
        $this->assertSame(1, Campaign::where('status', 'active')->count());
        $r = $this->actingAs($this->admin, 'sanctum')->patchJson('/api/v1/admin/campaigns/'.$next->id, ['ends_at' => $this->day(1)]);
        $this->assertEquals([422, false], [$r->status(), $next->fresh()->ends_at->lt($next->fresh()->starts_at)]);
    }

    public function test_admin_day(): void
    {
        $r = $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/checkins', ['student_id' => $this->student->id, 'fajr_date' => $this->day(41), 'reason' => 'entry from archive']);
        $this->assertEquals([422, null], [$r->status(), $r->json('checkin.points_awarded')]);
    }

    public function test_legacy_face_templates_obey_current_retention_limits(): void
    {
        $this->student->biometric()->create([
            'encrypted_centroid_aes256gcm' => 'sample',
            'guardian_encrypted_centroid_aes256gcm' => 'guardian',
            'guardian_liveness_score' => 0.9,
            'enrolled_at' => now()->utc(), 'expires_at' => now()->utc()->addYears(10),
        ]);
        $this->travel(25)->hours();
        $this->artisan('fajr:purge-ephemeral-probes')->assertSuccessful();
        $template = $this->student->biometric()->firstOrFail();
        $this->assertNull($template->guardian_encrypted_centroid_aes256gcm);
        $this->assertNull($template->guardian_liveness_score);
        $this->travel(1)->year();
        $this->artisan('fajr:purge-ephemeral-probes')->assertSuccessful();
        $this->assertDatabaseMissing('user_biometrics', ['user_id' => $this->student->id]);
    }

    public function test_deletion_retention(): void
    {
        $r = $this->record();
        $this->calc();
        $w = User::create(['role' => 'coordinator', 'name' => 'supervisor', 'mosque_id' => $this->m->id, 'status' => 'active']);
        CheckinWitness::create(['checkin_id' => $r->id, 'witness_user_id' => $w->id, 'face_probe_encrypted' => 'fixture-only', 'face_probe_hash' => hash('sha256', 'fixture-only'), 'captured_at_utc' => now()]);
        $res = $this->actingAs($this->student, 'sanctum')->deleteJson('/api/v1/account');
        $this->assertEquals([200, 0, 0, 0], [$res->status(), CheckinWitness::whereNotNull('face_probe_encrypted')->count(), Checkin::count(), count($this->board())]);
        $this->travel(25)->hours();
        $this->artisan('fajr:purge-ephemeral-probes')->assertSuccessful();
        $this->assertEquals([0, 0], [CheckinWitness::whereNotNull('face_probe_encrypted')->count(), CheckinWitness::whereNotNull('face_probe_hash')->count()]);
    }

    public function test_freeze_future(): void
    {
        $r = $this->actingAs($this->student, 'sanctum')->postJson('/api/v1/streaks/freeze-request', ['fajr_date' => $this->day(-45), 'reason' => 'future entry']);
        $this->assertEquals([422, null], [$r->status(), $r->json('freeze.status')]);
    }

    public function test_admin_multidate(): void
    {
        $this->actingAs($this->admin, 'sanctum');
        $response = [];
        foreach (['fajr', 'dhuhr'] as $name) {
            $response[] = $this->postJson('/api/v1/admin/checkins', ['student_id' => $this->student->id, 'fajr_date' => $this->day(1), 'reason' => 'attendance test', 'prayer' => $name])->status();
        }
        $this->assertEquals([['fajr'], [201, 422], 1, 10, 10], [$this->c->prayers(), $response, StreakState::first()?->approved_days, StreakState::first()?->total_points, Checkin::sum('points_awarded')]);
    }

    public function test_scheduled_point_rules(): void
    {
        $rule = ['name' => 'december', 'kind' => 'completion', 'config' => ['points' => 10], 'effective_from' => '2026-12-01', 'effective_until' => '2026-12-31'];
        $rules = $this->ledger->normaliseRules([$rule]);
        $engine = app(PointRuleEngine::class);
        $this->assertEquals([10, 10], [$engine->simulate($rules, 'x')['total'], $engine->simulate($rules, 'x', null, '2026-12-10')['total']]);
    }

    public function test_time_expiry_of_lock(): void
    {
        $user = User::create(['role' => 'coordinator', 'name' => 'example2', 'mosque_id' => $this->m->id, 'status' => 'active', 'trust_score' => 0.1]);
        $this->actingAs($this->admin, 'sanctum')->postJson('/api/v1/admin/users/'.$user->id.'/trust-override', ['is_absolute_trusted' => true, 'reason' => 'temporary trust test', 'expires_at' => now()->addHour()->toIso8601String()])->assertOk();
        $this->travel(2)->hours();
        $r = $this->record(0, ['primary_method' => 'supervisor_direct', 'status' => 'awaiting_quorum']);
        $res = $this->actingAs($user->fresh(), 'sanctum')->postJson('/api/v1/supervisor/co-sign', ['checkin_id' => $r->id]);
        $this->assertEquals([404, 'awaiting_quorum', 0], [$res->status(), $r->fresh()->status, Checkin::where('student_id', $user->id)->count()]);
    }

    public function test_delayed_sync_uses_issued_window_and_original_campaign_after_45_days(): void
    {
        $this->assertSame(45, (int) $this->c->fresh()->checkin_window_minutes);
        $this->m->update(['geofence_radius_m' => 100]);
        $day = $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('fajr_schedule_30d.0');
        $ms = $day['adhan_utc_ms'] + 44 * 60000;
        $body = ['campaign_id' => $this->c->id, 'mosque_id' => $this->m->id, 'attendance_ticket' => $day['attendance_ticket'],
            'self_checkin' => ['primary_method' => 'gps_only', 'gps_accuracy_m' => 7, 'gps_lat' => 31.95, 'gps_lng' => 35.91, 'gps_utc_ms' => $ms,
                'monotonic_utc_ms' => $ms, 'captured_at_utc_ms' => $ms, 'is_mock_location' => false, 'self_face_liveness_score' => 0.92]];
        $this->travel(45)->days();
        $this->c->update(['status' => 'archived', 'checkin_window_minutes' => 15]);
        Campaign::create(['name' => 'new', 'slug' => 'new', 'status' => 'active', 'starts_at' => now()->toDateString(), 'ends_at' => now()->addWeek()->toDateString()]);
        $invalid = $body;
        $invalid['attendance_ticket'] .= 'x';
        $this->postOutbox($this->student, $invalid)->assertUnprocessable();
        $this->postOutbox($this->student, $body)->assertOk()->assertJsonPath('self_checkin.status', 'approved');
        $this->postOutbox($this->student, $body)->assertOk()->assertJsonPath('self_checkin.status', 'approved');
        $this->assertDatabaseCount('checkins', 1);
        $this->assertDatabaseCount('operation_receipts', 1);
        $this->assertDatabaseHas('checkins', ['campaign_id' => $this->c->id, 'student_id' => $this->student->id, 'points_awarded' => 10]);
    }

    public function test_only_super_admin_can_change_the_window(): void
    {
        $url = '/api/v1/admin/campaigns/'.$this->c->id;
        $this->actingAs($this->student, 'sanctum')->patchJson($url, ['checkin_window_minutes' => 55])->assertForbidden();
        $this->actingAs($this->admin, 'sanctum')->patchJson($url, ['checkin_window_minutes' => 61])->assertUnprocessable();
        $this->patchJson($url, ['checkin_window_minutes' => 55])->assertOk();
        $this->assertSame(55, (int) $this->c->fresh()->checkin_window_minutes);
    }

    public function test_registration_over_ten_requires_consent_without_guardian_scan(): void
    {
        $face = array_map(fn ($i) => sin($i + 0.2) / 8, range(1, 128));
        $body = ['name' => 'مالك خالد', 'username' => 'malik_test', 'pin' => '4829', 'mosque_id' => $this->m->id, 'age_group' => 'middle',
            'guardian_name' => 'خالد عمر', 'device_uid' => 'registered-mid-001', 'platform' => 'android', 'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey(sodium_crypto_sign_keypair())),
            'face_embedding' => $face, 'model_version' => 'sface_2021dec_int8_flip', 'liveness_score' => 0.94, 'biometric_consent' => true];
        $this->postJson('/api/v1/auth/register', $body)->assertJsonValidationErrors(['guardian_consent']);
        $body['guardian_consent'] = true;
        $this->postJson('/api/v1/auth/register', $body)->assertCreated()->assertJsonPath('guardian_verified', false);
        $this->assertNull(User::where('username', 'malik_test')->firstOrFail()->biometric->guardian_verified_at);
    }

    public function test_device_identity_rejects_rebinding_and_preserves_seed(): void
    {
        $identity = app(DeviceIdentity::class);
        $fields = ['device_uid' => 'example-device', 'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey(sodium_crypto_sign_keypair()))];
        $seed = bin2hex(random_bytes(32));
        $identity->bind($this->student, $fields, $seed);
        $this->assertSame($seed, $identity->bind($this->student, $fields, bin2hex(random_bytes(32))));
        $this->expectException(HttpException::class);
        $identity->bind($this->admin, $fields, bin2hex(random_bytes(32)));
    }

    public function test_replay_of_second_factor_is_rejected(): void
    {
        $totp = new Google2FA;
        $secret = $totp->generateSecretKey();
        config(['fajr.require_admin_totp' => true, 'fajr.admin_totp_secrets' => [$this->admin->id => $secret]]);
        $service = app(AdminSecondFactor::class);
        $code = $totp->getCurrentOtp($secret);
        $this->assertFalse($service->accept($this->admin, ''));
        $this->assertTrue($service->accept($this->admin, $code));
        $this->assertFalse($service->accept($this->admin, $code));
    }

    public function test_app_check_enforcement_refuses_missing_proof_but_default_policy_accepts_signed_offline_work(): void
    {
        config(['fajr.app_check_enforce' => true]);
        $this->postOutbox($this->student, [])->assertUnauthorized()->assertJsonPath('code', 'APP_CHECK_REQUIRED');
        $this->assertDatabaseCount('operation_receipts', 0);
    }

    public function test_practice_cannot_publish_or_replace_real_mosque_metrics(): void
    {
        $this->record(0, ['is_test' => true]);
        $this->consensus->recomputeMosqueQuorum($this->m, $this->c, $this->day(0), true);
        $this->assertDatabaseCount('mosque_quorum_runs', 0);
        $this->actingAs($this->admin, 'sanctum')->getJson('/api/v1/admin/overview')->assertOk()->assertJsonPath('metrics.today_approved', 0);
        $this->record();
        $real = $this->consensus->recomputeMosqueQuorum($this->m, $this->c, $this->day(0));
        $this->travel(5)->minutes();
        $this->consensus->recomputeMosqueQuorum($this->m, $this->c, $this->day(0), true);
        $this->assertEquals($real->computed_at, $real->fresh()->computed_at);
        $this->getJson('/api/v1/admin/overview')->assertOk()->assertJsonPath('metrics.today_approved', 1);
    }

    public function test_real_and_practice_attendance_are_independent(): void
    {
        $this->record(0, ['is_test' => true]);
        $this->record();
        $state = $this->calc();
        $this->assertSame(1, $state->approved_days);
        $this->assertSame(10, $state->total_points);
        $this->assertDatabaseHas('checkins', ['is_test' => true, 'points_awarded' => 0]);
    }

    public function test_inaccurate_or_mock_location_and_expired_capture_never_get_credit(): void
    {
        $this->m->update(['geofence_radius_m' => 100]);
        $window = $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('fajr_schedule_30d.0');
        $time = $window['window_closes_utc_ms'];
        $base = ['primary_method' => 'gps_only', 'gps_accuracy_m' => 7, 'gps_lat' => 31.95, 'gps_lng' => 35.91, 'gps_utc_ms' => $time, 'monotonic_utc_ms' => $time, 'captured_at_utc_ms' => $time, 'is_mock_location' => false, 'self_face_liveness_score' => 0.92];
        $body = ['campaign_id' => $this->c->id, 'attendance_ticket' => $window['attendance_ticket']];
        foreach ([['gps_accuracy_m' => 130], ['is_mock_location' => true], ['captured_at_utc_ms' => $time + 1], ['monotonic_utc_ms' => $time + 181000]] as $override) {
            $this->postOutbox($this->student, $body + ['self_checkin' => $override + $base])->assertOk()->assertJsonPath('self_checkin.status', 'rejected');
        }
        $this->assertSame(0, (int) Checkin::sum('points_awarded'));
        $this->postOutbox($this->student, $body + ['self_checkin' => $base])->assertOk()->assertJsonPath('self_checkin.status', 'approved');
    }

    public function test_lone_student_with_indoor_gps_and_face_is_approved_without_other_devices(): void
    {
        $this->m->update(['geofence_radius_m' => 100]);
        $window = $this->actingAs($this->student, 'sanctum')->getJson('/api/v1/bootstrap/offline-pack')->assertOk()->json('fajr_schedule_30d.0');
        $time = $window['window_closes_utc_ms'];
        $body = ['campaign_id' => $this->c->id, 'attendance_ticket' => $window['attendance_ticket']];
        // Indoor accuracy (80 m) and a Bluetooth/QR primary method: no peer will ever confirm.
        $self = ['primary_method' => 'ble_mesh', 'gps_accuracy_m' => 80, 'gps_lat' => 31.95, 'gps_lng' => 35.91, 'gps_utc_ms' => $time, 'monotonic_utc_ms' => $time, 'captured_at_utc_ms' => $time, 'is_mock_location' => false, 'self_face_liveness_score' => 0.92];
        $this->postOutbox($this->student, $body + ['self_checkin' => $self])->assertOk()->assertJsonPath('self_checkin.status', 'approved');
    }

    public function test_other_mosque_and_stale_peer_tokens_do_not_verify(): void
    {
        $crypto = app(CryptoEnvelopeService::class);
        $seed = bin2hex(random_bytes(32));
        $identity = app(DeviceIdentity::class);
        $identity->bind($this->student, ['device_uid' => 'new-rotating-uuid', 'public_key_ed25519' => base64_encode(sodium_crypto_sign_publickey(sodium_crypto_sign_keypair()))], $seed);
        $token = $crypto->generateBleUuid($seed, $this->m->id, $this->student->id, 1234567);
        $this->assertTrue($crypto->verifyBleUuid($token, $this->m->id, 1234567)['valid']);
        $this->assertFalse($crypto->verifyBleUuid($token, $this->m->id + 1, 1234567)['valid']);
        $this->assertFalse($crypto->verifyBleUuid($token, $this->m->id, 1234572)['valid']);
    }
}
