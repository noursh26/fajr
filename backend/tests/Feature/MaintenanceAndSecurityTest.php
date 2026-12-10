<?php

namespace Tests\Feature;

use App\Models\Campaign;
use App\Models\Checkin;
use App\Models\CheckinWitness;
use App\Models\Mosque;
use App\Models\User;
use App\Services\CryptoEnvelopeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class MaintenanceAndSecurityTest extends TestCase
{
    use RefreshDatabase;

    public function test_trust_decay_reduces_inactive_users_but_exempts_absolute_trusted_anchors(): void
    {
        $mosque = Mosque::create([
            'name' => 'مسجد الصيانة',
            'city' => 'عمّان',
            'latitude' => 31.95,
            'longitude' => 35.91,
        ]);

        $inactive = User::create([
            'name' => 'طالب غائب',
            'role' => User::ROLE_STUDENT,
            'mosque_id' => $mosque->id,
            'trust_score' => 0.50,
            'is_absolute_trusted' => false,
            'status' => 'active',
        ]);

        $imam = User::create([
            'name' => 'الإمام الموثوق',
            'role' => User::ROLE_COORDINATOR,
            'mosque_id' => $mosque->id,
            'trust_score' => 1.00,
            'is_absolute_trusted' => true,
            'status' => 'active',
        ]);

        $this->artisan('fajr:apply-trust-decay')->assertExitCode(0);

        $this->assertEquals(0.48, $inactive->fresh()->trust_score);
        $this->assertEquals(1.00, $imam->fresh()->trust_score);
    }

    public function test_ephemeral_face_probes_older_than_24_hours_are_purged(): void
    {
        $campaign = Campaign::create([
            'name' => 'حملة',
            'slug' => 'purge-test',
            'starts_at' => now()->subDays(5)->toDateString(),
            'ends_at' => now()->addDays(20)->toDateString(),
            'status' => 'active',
        ]);
        $mosque = Mosque::create([
            'name' => 'مسجد',
            'city' => 'عمّان',
            'latitude' => 31.95,
            'longitude' => 35.91,
        ]);
        $student = User::create(['name' => 'طالب', 'role' => User::ROLE_STUDENT, 'mosque_id' => $mosque->id]);
        $witness = User::create(['name' => 'شاهد', 'role' => User::ROLE_STUDENT, 'mosque_id' => $mosque->id]);

        $checkin = Checkin::create([
            'campaign_id' => $campaign->id,
            'student_id' => $student->id,
            'mosque_id' => $mosque->id,
            'checked_in_mosque_id' => $mosque->id,
            'fajr_date' => now()->subDays(2)->toDateString(),
            'primary_method' => 'peer_assist',
            'status' => Checkin::STATUS_APPROVED,
        ]);

        $crypto = app(CryptoEnvelopeService::class);
        $w = CheckinWitness::create([
            'checkin_id' => $checkin->id,
            'witness_user_id' => $witness->id,
            'face_probe_encrypted' => $crypto->encryptVector(array_fill(0, 64, 0.125)),
            'captured_at_utc' => now()->subHours(30),
        ]);
        // Backdate created_at beyond 24h TTL
        CheckinWitness::where('id', $w->id)->update(['created_at' => now()->subHours(30)]);

        $this->artisan('fajr:purge-ephemeral-probes')->assertExitCode(0);

        $this->assertNull($w->fresh()->face_probe_encrypted);
    }

    public function test_leaderboards_rebuild_command_runs_cleanly(): void
    {
        Campaign::create([
            'name' => 'حملة صدارة',
            'slug' => 'lb-test',
            'starts_at' => now()->subDay()->toDateString(),
            'ends_at' => now()->addDays(20)->toDateString(),
            'status' => 'active',
        ]);

        $this->artisan('leaderboards:rebuild')->assertExitCode(0);
    }
}
