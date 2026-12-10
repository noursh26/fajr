#!/usr/bin/env bash
# ==============================================================================
# Fajr Men (رجال الفجر) — Hostinger Shared Hosting Backend Deploy Script
# Usage (over SSH on Hostinger):
#   bash ~/fajr/infra/hostinger/deploy-backend.sh
# Safe for Hostinger low-process shared plans & strictly isolated from other apps.
# ==============================================================================
set -euo pipefail

APP_ROOT="${APP_ROOT:-$HOME/fajr}"
BACKEND_DIR="$APP_ROOT/backend"
BRANCH="${DEPLOY_BRANCH:-main}"

# Detect PHP 8.4+ binary on Hostinger
if [ -x /opt/alt/php84/usr/bin/php ]; then
    PHP_BIN=/opt/alt/php84/usr/bin/php
elif [ -x /opt/alt/php85/usr/bin/php ]; then
    PHP_BIN=/opt/alt/php85/usr/bin/php
else
    PHP_BIN="$(command -v php)"
fi

COMPOSER_BIN="$(command -v composer || echo /usr/local/bin/composer)"

echo "[fajr-deploy] Using PHP: $PHP_BIN ($($PHP_BIN -r 'echo PHP_VERSION;'))"
echo "[fajr-deploy] Repo root: $APP_ROOT"

cd "$APP_ROOT"
git fetch origin "$BRANCH"
git checkout "$BRANCH"
git reset --hard "origin/$BRANCH"

cd "$BACKEND_DIR"

if [ ! -f .env ]; then
    echo "[fajr-deploy] ERROR: $BACKEND_DIR/.env is missing. Create it before deploying." >&2
    exit 1
fi

chmod 600 .env
mkdir -p storage/framework/{cache/data,sessions,views} storage/logs bootstrap/cache
chmod -R 775 storage bootstrap/cache

echo "[fajr-deploy] Installing production Composer dependencies (Hostinger safe concurrency)..."
COMPOSER_MEMORY_LIMIT=-1 \
COMPOSER_MAX_PARALLEL_PROCESSES=1 \
COMPOSER_MAX_PARALLEL_HTTP=2 \
"$PHP_BIN" "$COMPOSER_BIN" install --no-dev --no-interaction --prefer-dist --optimize-autoloader

echo "[fajr-deploy] Clearing config/route caches before migration..."
"$PHP_BIN" artisan config:clear
"$PHP_BIN" artisan route:clear

echo "[fajr-deploy] Running database migrations..."
"$PHP_BIN" artisan migrate --force

echo "[fajr-deploy] Refreshing application caches..."
"$PHP_BIN" artisan optimize:clear

echo "[fajr-deploy] Caching production config, routes, and events..."
"$PHP_BIN" artisan config:cache
"$PHP_BIN" artisan route:cache
"$PHP_BIN" artisan event:cache

echo "[fajr-deploy] Verifying PQC ML-DSA-65 + SHA3-256 audit chain..."
"$PHP_BIN" artisan tinker --execute='echo json_encode(app(\App\Services\PostQuantumAuditService::class)->verifyChain());'

echo ""
echo "[fajr-deploy] Backend deployment completed cleanly!"
