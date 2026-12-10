<?php

namespace App\Services;

use App\Models\Mosque;
use App\Models\User;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Log;

/**
 * Firebase Cloud Messaging (FCM HTTP v1) Notification Service.
 * Fires transparent alerts to all mosque supervisors on direct check-ins / co-sign requests / disputes,
 * and sends check-in confirmations to students once their offline Outbox syncs.
 */
class PushNotificationService
{
    /**
     * Broadcast a transparency notification to all active coordinators/supervisors in a mosque (except actor).
     *
     * @param  array<string, string>  $data
     */
    public function notifyMosqueSupervisors(
        Mosque $mosque,
        int $excludeUserId,
        string $titleAr,
        string $bodyAr,
        array $data = [],
    ): int {
        $supervisors = User::query()
            ->where('mosque_id', $mosque->id)
            ->whereIn('role', [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN])
            ->where('id', '!=', $excludeUserId)
            ->where('status', 'active')
            ->get(['id', 'name']);

        foreach ($supervisors as $sup) {
            $this->dispatchToTopic("mosque_{$mosque->id}_sup_{$sup->id}", $titleAr, $bodyAr, $data);
        }

        return $supervisors->count();
    }

    /**
     * Notify a student once their offline check-in is approved by the Zero-Trust Consensus Engine.
     *
     * @param  array<string, string>  $data
     */
    public function notifyStudent(int $studentId, string $titleAr, string $bodyAr, array $data = []): void
    {
        $this->dispatchToTopic("student_{$studentId}", $titleAr, $bodyAr, $data);
    }

    /**
     * Send an FCM HTTP v1 message when configured, or log structured payload in local/pilot mode.
     *
     * @param  array<string, string>  $data
     */
    private function dispatchToTopic(string $topic, string $title, string $body, array $data): void
    {
        $projectId = config('fajr.firebase.project_id');
        $accessToken = config('fajr.firebase.fcm_access_token');

        if (! $projectId || ! $accessToken) {
            Log::info('fajr.fcm.dry_run', [
                'topic' => $topic,
                'title' => $title,
                'body' => $body,
                'data' => $data,
            ]);

            return;
        }

        try {
            Http::withToken($accessToken)
                ->timeout(4)
                ->post("https://fcm.googleapis.com/v1/projects/{$projectId}/messages:send", [
                    'message' => [
                        'topic' => $topic,
                        'notification' => [
                            'title' => $title,
                            'body' => $body,
                        ],
                        'data' => $data,
                    ],
                ]);
        } catch (\Throwable $e) {
            Log::warning('fajr.fcm.failed', ['topic' => $topic, 'error' => $e->getMessage()]);
        }
    }
}
