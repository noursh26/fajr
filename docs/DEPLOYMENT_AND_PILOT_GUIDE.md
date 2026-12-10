# دليل النشر الإنتاجي وخطة التجربة الميدانية (أسبوعان)
## مشروع «رجال الفجر»

---

## 01 النشر الإنتاجي على خادم VPS (`10–15 دولار/شهر`)

### المتطلبات الموصى بها
* خادم `Ubuntu 24.04 / Debian 13` (2 vCPU, 4 GB RAM) مع `OpenSSL 3.5 LTS` (أو خلف **Cloudflare Proxy** لتفعيل `Hybrid PQ-TLS X25519MLKEM768` تلقائياً).
* `Docker` & `Docker Compose` + `PHP 8.4` + `Node 24` + `Nginx`.

### خطوات التشغيل السريعة
1. **تشغيل PostgreSQL 17 وRedis 7:**
   ```bash
   cd infra
   DB_PASSWORD="STRONG_RANDOM_PASSWORD" docker compose -f docker-compose.prod.yml up -d
   ```
2. **تهيئة الباك-إند (`Laravel 13`):**
   ```bash
   cd ../backend
   cp .env.example .env
   # عدّل القيم التالية في .env:
   # APP_ENV=production
   # APP_DEBUG=false
   # APP_URL=https://api.fajr.app
   # DB_CONNECTION=pgsql
   # DB_HOST=127.0.0.1
   # DB_DATABASE=fajr
   # DB_USERNAME=fajr
   # DB_PASSWORD=STRONG_RANDOM_PASSWORD
   # CACHE_STORE=redis
   # QUEUE_CONNECTION=redis
   # CORS_ALLOWED_ORIGINS=https://admin.fajr.app
   # FAJR_PQC_AUDIT_SEED_HEX=<64-char-hex-secret>
   # FAJR_APP_CHECK_ENFORCE=false  # أبقها false خلال التجربة لعدم حظر أجهزة Huawei
   # FIREBASE_PROJECT_ID=<your-firebase-project-id>
   # FIREBASE_FCM_ACCESS_TOKEN=<your-oauth-token-or-service-account>

   composer install --no-dev --optimize-autoloader
   php artisan key:generate
   php artisan migrate --force
   php artisan db:seed --force   # لتوليد حساب السوبر أدمن الأولي ثم غيّر كلمة المرور فوراً!
   php artisan config:cache && php artisan route:cache
   ```
3. **تفعيل جدولة المهام التلقائية (`Cron`) في السيرفر:**
   ```cron
   * * * * * cd /var/www/fajr/backend && php artisan schedule:run >> /dev/null 2>&1
   ```
   *(يتولى تلقائياً: حذف متجهات التحقق المؤقتة بعد 24 ساعة، تآكل الثقة الأسبوعي مع استثناء الثقة المطلقة، وإعادة بناء الصدارة بعد الفجر).*
4. **بناء وتشغيل لوحة الإدارة (`Next.js 16 RTL`):**
   ```bash
   cd ../admin
   echo "NEXT_PUBLIC_API_BASE_URL=https://api.fajr.app/api/v1" > .env.local
   npm ci && npm run build
   npm run start -- --port 3000
   ```
5. **تفعيل `Nginx` بالتشفير ما بعد الكمي (`X25519MLKEM768`):**
   - انسخ [infra/nginx-pqtls.conf](../infra/nginx-pqtls.conf) إلى `/etc/nginx/sites-available/fajr.conf` ثم أعد تحميل `nginx`.
   - تحقق عبر: `openssl s_client -connect api.fajr.app:443 -groups X25519MLKEM768`.

---

## 01.5 النشر التلقائي الآمن على الاستضافة المشتركة (`Hostinger Shared Hosting` + `GitHub Actions CI/CD`)

للمشاريع التي تُستضاف على `Hostinger Shared Hosting (LiteSpeed + PHP 8.4 + MariaDB)` دون الحاجة لـ VPS منفصل:

1. **معمارية الدومين الموحّد (`infra/hostinger/`):**
   - يُبنى `admin/` كتصدير ساكن (`NEXT_STATIC_EXPORT=true NEXT_PUBLIC_API_BASE_URL=/api/v1 npm run build`) ويُوضع داخل `public_html`.
   - يقوم [public_html.htaccess](../infra/hostinger/public_html.htaccess) بتمرير `/api/*` و`/up` إلى [laravel-api.php](../infra/hostinger/laravel-api.php) مع تعطيل تخزين LiteSpeed/CDN لردود الـ API وتمرير ترويسات `Authorization` لـ Sanctum.
2. **الأسرار المطلوبة في `GitHub Repository Secrets` لتفعيل [.github/workflows/deploy-hostinger.yml](../.github/workflows/deploy-hostinger.yml):**
   - `HOSTINGER_SSH_HOST`, `HOSTINGER_SSH_PORT`, `HOSTINGER_SSH_USER`
   - `HOSTINGER_SSH_KEY` (مفتاح `Ed25519` مخصّص للنشر فقط)
   - `HOSTINGER_SSH_KNOWN_HOSTS` (بصمة السيرفر المثبتة لمنع هجمات MITM)
   - `HOSTINGER_APP_DIR`, `HOSTINGER_PUBLIC_HTML_DIR`, `HOSTINGER_HEALTH_URL`
   - متغيّرات المستودع (`Repository Variables`): `PRODUCTION_URL` و`FAJR_API_URL`.
3. **آلية النشر عند أي دفع إلى `main`:**
   - تشغيل اختبارات `Laravel 13 PHPUnit` وبناء `Next.js 16` الساكن مع حارس يمنع تسرب `localhost` إلى الحزمة.
   - النشر الذري باستخدام `flock` وقفل المزامنة على نفس الـ `commit SHA` المختبر + `migrate --force` + `config:cache` + التحقق التشفيري من سلسلة `ML-DSA-65 + SHA3-256` + فحص صحة HTTPS الحي (`200 OK`) ثم مسح مفتاح SSH المؤقت فوراً.

---

## 02 إنتاج ملف `Android APK` للتجربة الميدانية (أسبوعان)

### الخيار الأسرع (بدون تثبيت Flutter على جهازك!)
1. ارفع المستودع إلى **GitHub**.
2. يعمل المسار التلقائي [.github/workflows/ci.yml](../.github/workflows/ci.yml) فوراً ويختبر `Laravel` و`Next.js` و`Flutter` ويرفع لك ملف **`fajr-pilot-android-apk`** جاهزاً للتنزيل من تبويب `Actions → Artifacts`!
3. وزّع الملف على هواتف المسجد التجريبي عبر `Firebase App Distribution` أو مباشرةً.

### الخيار المحلي (بعد تثبيت Flutter SDK)
```powershell
cd c:\Projects\fajr\mobile
flutter create . --platforms=android,ios --org app.fajr --no-overwrite
flutter pub get
flutter test
flutter build apk --release --dart-define=FAJR_API_URL=https://api.fajr.app/api/v1
```

---

## 03 جدول التشغيل اليومي للأسبوعين التجريبيين (`2-Week Field Pilot`)

### الأسبوع الأول (التشغيل الميداني الأوفلاين)
* **اليوم 1 (قبل الفجر):**
  - إدخال إحداثيات المسجد التجريبي من لوحة `Next.js` وضبط `adhan_offset_min` و`iqamah_offset_min`.
  - إضافة إمام المسجد (أو المشرف الموثوق) وإدراجه في **قائمة الثقة المطلقة (`Root Anchor`)**؛ وإضافة مشرفين آخرين بثقة أولية (`0.10–0.50`) والطلاب (أطفال بلا هاتف + إعدادي + ثانوي).
  - يقوم ذوو الهواتف بتسجيل الدخول مرة واحدة في المنزل لتحميل حزمة الأوفلاين (`30 يوماً`).
* **الأيام 2–5:** تشغيل الفجر بوضع الأوفلاين داخل المسجد (البلوتوث يكتشف الأجهزة تلقائياً ← دائرة الوجه ← حفظ فوري ← مزامنة تلقائية في المنزل)، وتجربة تسجيل طلاب الابتدائي في 3 لمسات بدون بطاقات.
* **الأيام 6–7:** التحقق من لوحة الشفافية الرقابية (`الشفافية الرقابية`) ونصاب المشرفين الحاضرين (`awaiting_quorum` ← `co-sign`).

### الأسبوع الثاني (اختبار المقاومة واللامركزية بدون مشرف)
* **الأيام 8–10 (أيام بلا مشرف):** غياب متعمد لصاحب الثقة المطلقة للتحقق من نجاح **الإجماع اللامركزي (`Mutual BLE Graph`)** وتصاعد درجات الثقة التدريجية للطلاب تلقائياً.
* **اليوم 11 (اختبار الاختراق الميداني Red-Team):**
  1. محاولة طالب تغيير ساعة هاتفه في وضع الطيران لوقت الفجر ← يجب الرفض (`offline_clock_tampering` + `Slashing`).
  2. محاولة 2–3 طلاب التسجيل معاً من بيت بعيد بـ GPS وهمي ← يجب عزلهم كـ **جزيرة `Sybil`** ورفضهم.
  3. محاولة طالب تسجيل صديقه الغائب باستخدام وجهه الشخصي ← يجب الرفض الفوري أوفلاين (`isRecorderOwnFace`).
  4. محاولة مشرف غائب تأييد حضور طالب ← يجب الرفض (`403 SUPERVISOR_NOT_PRESENT_TODAY`).
* **الأيام 12–14:** تشغيل اختبار الضغط `k6` (`infra/k6-fajr-peak.js`)، تصدير تقرير الحضور `Excel (CSV)`، ومراجعة سجل التدقيق الكمّي (`ML-DSA-65 ✓`) قبل التعميم على المتاجر.

---

## 04 قائمة التحقق النهائية للنشر على `Google Play` و`Apple App Store`
- [x] رابط سياسة الخصوصية الرسمية متاح علنياً على `https://admin.fajr.app/privacy` (`admin/src/app/privacy/page.tsx`).
- [x] زر حذف الحساب وكافة البيانات البيومترية نهائياً متاح داخل شاشة `حسابي والإعدادات` (`DELETE /api/v1/account`).
- [x] صفر تخزين لصور الوجوه الخام + حذف تلقائي لمتجهات التحقق المؤقتة خلال 24 ساعة.
- [x] فئة الأطفال `< 13` تعمل بالكامل عبر الإجماع اللامركزي والشهود دون تخزين أي بصمة وجه سحابية.
- [x] صفر إعلانات أو حزم تتبع (`Zero Ad SDKs`).
- [x] أذونات `AndroidManifest.xml` و`Info.plist` مشروحة بالعربية بوضوح تام.
