#!/usr/bin/env bash
# Run from a checkout with backend/vendor, a local Laravel .env and flutter pub get.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
cleanup() {
  if [[ -n "${server:-}" ]]; then kill "$server" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
cd "$root/backend"
export APP_ENV=testing DB_CONNECTION=sqlite DB_DATABASE="$tmp/server.sqlite"
export CACHE_STORE=array QUEUE_CONNECTION=sync SESSION_DRIVER=array BCRYPT_ROUNDS=4
export APP_CONFIG_CACHE="$tmp/config.php" DB_URL=""
touch "$DB_DATABASE"
php artisan migrate --quiet
php <<'PHP'
<?php
use App\Models\Campaign;
use App\Models\Mosque;
use App\Models\User;
use Illuminate\Support\Facades\Hash;
require 'vendor/autoload.php';
$app = require 'bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
if (!$app->environment('testing') || config('database.connections.sqlite.database') !== getenv('DB_DATABASE')) exit(1);
Campaign::create([
    'name' => 'محلي', 'slug' => 'offline-local', 'starts_at' => now()->subDay()->toDateString(),
    'ends_at' => now()->addDays(30)->toDateString(), 'points_base' => 10, 'points_early' => 5,
    'quorum_min_devices' => 3, 'checkin_window_minutes' => 30, 'status' => 'active',
]);
$m = Mosque::create([
    'name' => 'مسجد الاختبار', 'city' => 'عمّان', 'latitude' => 31.9539, 'longitude' => 35.9106,
    'geofence_radius_m' => 100, 'timezone' => 'Asia/Amman', 'calc_method' => 'JORDAN',
    'iqamah_offset_min' => 20, 'status' => 'active', 'test_mode_started_at' => now()->subMinute(),
    'test_mode_until' => now()->addMinutes(15),
]);
User::create([
    'name' => 'اختبار', 'username' => 'offline_roundtrip', 'role' => User::ROLE_COORDINATOR,
    'mosque_id' => $m->id, 'pin_hash' => Hash::make('5827'), 'age_group' => User::AGE_ADULT,
    'trust_score' => 1.0, 'is_absolute_trusted' => true, 'status' => 'active',
]);
PHP
port="$(php -r '$socket = stream_socket_server("tcp://127.0.0.1:0"); echo explode(":",stream_socket_get_name($socket, false))[1];')"
php -S "127.0.0.1:$port" -t public public/index.php >"$tmp/server.log" 2>&1 &
server=$!
cd "$root/mobile"
flutter test --no-pub --dart-define="LOCAL_PORT=$port" -r expanded test/localhost/offline_roundtrip.dart
