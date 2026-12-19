<?php

namespace App\Http\Controllers\Api\V1;

use App\Http\Controllers\Controller;
use App\Models\Mosque;
use App\Models\SupervisorTransparencyEvent;
use App\Models\User;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class SupervisorController extends Controller
{
    public function transparencyFeed(Request $request): JsonResponse
    {
        /** @var User $user */
        $user = $request->user();
        // Supervisors only see their own mosque; only the super admin may look at another one.
        // Students never receive the feed (it names supervisors and their trust scores).
        if (! in_array($user->role, [User::ROLE_COORDINATOR, User::ROLE_SUPER_ADMIN], true)) {
            return response()->json(['events' => [], 'awaiting_quorum' => []]);
        }
        $mosqueId = $user->role === User::ROLE_SUPER_ADMIN
            ? ($request->integer('mosque_id') ?: $user->mosque_id)
            : $user->mosque_id;

        if (! $mosqueId) {
            return response()->json(['events' => [], 'awaiting_quorum' => []]);
        }

        $events = SupervisorTransparencyEvent::query()
            ->where('mosque_id', $mosqueId)
            ->with(['actor:id,name', 'student:id,name', 'disputer:id,name'])
            ->latest('id')
            ->limit(50)
            ->get();

        return response()->json(['events' => $events, 'awaiting_quorum' => []]);
    }
}
