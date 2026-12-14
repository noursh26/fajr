#!/usr/bin/env bash
# Serve an existing development split build and a disposable Laravel database.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
: "${ADMIN_SECRET_PATH:?Set the local split build path}"
: "${ADMIN_GATE_KEY:?Set the local split build key}"
test -f "$root/admin/dist-bundle/$ADMIN_SECRET_PATH/index.html" || {
  echo "Build the local console with node scripts/build-split.mjs first." >&2
  exit 1
}
tmp="$(mktemp -d)"
cleanup() {
  if [[ -n "${server:-}" ]]; then kill "$server" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
export APP_ENV=testing DB_CONNECTION=sqlite DB_DATABASE="$tmp/admin.sqlite"
export CACHE_STORE=array QUEUE_CONNECTION=sync SESSION_DRIVER=array BCRYPT_ROUNDS=4
export APP_CONFIG_CACHE="$tmp/config.php" DB_URL=""
export FAJR_ADMIN_GATE_KEY="$ADMIN_GATE_KEY"
export FAJR_TEST_LOGIN="console@example.test"
FAJR_TEST_PASSWORD="$(php -r 'echo bin2hex(random_bytes(16));')"
export FAJR_TEST_PASSWORD
export SEED_ADMIN_EMAIL="$FAJR_TEST_LOGIN" SEED_ADMIN_PASSWORD="$FAJR_TEST_PASSWORD"
export TEST_LARAVEL_ROOT="$root/backend/public"
touch "$DB_DATABASE"
cd "$root/backend"
php artisan migrate --seed --quiet
cat > "$tmp/router.php" <<'PHP'
<?php
if (!str_starts_with(parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH), '/api/')) return false;
chdir(getenv('TEST_LARAVEL_ROOT'));
require 'index.php';
PHP
port="$(php -r '$socket = stream_socket_server("tcp://127.0.0.1:0"); echo explode(":",stream_socket_get_name($socket, false))[1];')"
export FAJR_TEST_ORIGIN="http://127.0.0.1:$port"
cd "$root/admin"
php -S "127.0.0.1:$port" -t dist-bundle "$tmp/router.php" > "$tmp/server.log" 2>&1 &
server=$!
npm run test:ui
