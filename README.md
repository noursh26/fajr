# رجال الفجر (Fajr Men) — نظام التحقق اللامركزي الأوفلاين لحضور صلاة الفجر

[![CI & Pilot APK](https://img.shields.io/badge/CI-Laravel%2013%20%7C%20Next.js%2016%20%7C%20Flutter-0C1B2A?style=flat-square)](#الاختبارات-والـ-cicd)
[![Post-Quantum](https://img.shields.io/badge/PQC-NIST%20FIPS%20203%20%26%20204-147A5C?style=flat-square)](#التشفير-ما-بعد-الكمي)
[![Offline First](https://img.shields.io/badge/Mosque%20Mode-100%25%20Offline-C68627?style=flat-square)](#كيف-يعمل-داخل-المسجد-بدون-إنترنت)

نظام متكامل مفتوح المصدر للتحقق الذكي من حضور الطلاب لصلاة الفجر في المساجد وإدارة المنافسة اليومية العادلة بين الطلاب والمساجد (لفئات **الابتدائي والإعدادي والثانوي**)، مصمم ليعمل **100% بدون إنترنت داخل المسجد**، و**بدون تكلفة ذكاء اصطناعي سحابي (`0 دولار` Gemini)**، و**بدون بطاقات ورقية**، وبمعمارية **صفر ثقة (`Zero-Trust`) محصّنة ما بعد كمّياً**.

---

## المزايا والركائز المعمارية

1. **العمل 100% أوفلاين داخل المسجد (`Offline-First`):**
   * يعمل التحقق داخل المسجد دون الحاجة لإنترنت أو Wi-Fi، وتُحفظ السجلات موقّعة رقمياً في `SQLite Outbox` وتُرفع تلقائياً فور عودة الاتصال بالإنترنت (`connectivity_plus` + `Workmanager`).
   * **توقيت مزدوج مانع للتلاعب:** يجمع بين ساعة العتاد المونوتونية (`SystemClock.elapsedRealtime()` + `BOOT_COUNT`) والساعة الذرية لأقمار `GNSS Satellite UTC` مع قفل `GPS Pre-Lock` عند باب المسجد.
   * **نافذة حضور صارمة:** 30 دقيقة فقط تبدأ من أذان الفجر لكل مسجد (`[الأذان, الأذان + 30 دقيقة]`) مع مكافأة تبكير (`+5` نقاط) قبل إقامة المسجد، تُحسب محلياً بالكامل بدون API خارجي عبر `islamic-network/prayer-times`.

2. **الإجماع اللامركزي `Zero-Trust` + صلاحيات السوبر أدمن للثقة المطلقة:**
   * **لا أحد موثوق افتراضياً:** كل حساب جديد يبدأ بثقة `0.10` وتصعد تدريجياً (`EigenTrust: 0.10 → 0.95`) بشرط تنوّع التلاقيات (`DiversityFactor`)، وتسقط فوراً عند أي محاولة تلاعب (`Asymmetric Slashing`).
   * **التلاقي المتبادل التلقائي بالبلوتوث (`Mutual BLE Mesh`):** يبث كل هاتف ويمسح `16-byte Rotating BLE Service UUID` (`0xFA1A...` بتوقيع `HMAC-SHA256` كل 15 ثانية) عبر Android وiOS وHuawei بدون اقتران. يبني السيرفر رسم التلاقي المتبادل ويعزل تلقائياً أي «جزر تواطؤ (`Sybil Islands`)» خارج العنقود الرئيسي للمسجد.
   * **قائمة الثقة المطلقة (`Root Anchors`):** يستطيع السوبر أدمن من لوحة التحكم رفع موثوقية أي شخص أو إدراج المشرف/الإمام الموثوق حقاً في قائمة الثقة المطلقة (`100%`) بتوقيع كمّي فوري.

3. **واجهة الطالب فائقة البساطة + الشفافية الرقابية بين المشرفين:**
   * **واجهة بزر واحد:** لا يرى الطالب أي تعقيد تقني؛ فقط زر **«سجّل حضوري الآن»** ← مسح `BLE` صامت لثانيتين ← دائرة وجه سريعة (مع `Peer QR` محمي بـ `FLAG_SECURE` كبديل صامت تلقائي).
   * **تسجيل طلاب الابتدائي بلا هاتف في 3 لمسات (بدون بطاقات ورقية):** عبر قائمة المسجد المخبّأة أوفلاين.
   * **شفافية كاملة للمشرفين:** تسجيل المشرف عالي الثقة (`>= 85%`) يرسل إشعاراً فورياً (`FCM` + سجل حي) لجميع مشرفي المسجد مع زر **«اعتراض 🚩»**. أما المشرف ذو الثقة الضعيفة فيدخل وضع **`awaiting_quorum`** ويحتاج تأييد مشرفين **ثبت حضورهم في المسجد في نفس ذلك اليوم فقط** لإكمال النصاب (`>= 100%`).

4. **الخصوصية وحماية الأطفال + منع انتحال الوجه (`Anti-Face-Swap`):**
   * **صفر صور وجوه خام:** تُعالج الإطارات لحظياً في الذاكرة عبر `ML Kit + MiniFASNetV2 + EdgeFace-XXS` وتُصفّر فوراً.
   * **حماية ثلاثية ضد انتحال الوجه:** منع تسجيل نفس الوجه لحسابين في نفس المسجد (`1:N`)، رفض فوري أوفلاين لو وضع المُسجِّل وجهه الشخصي مكان صديقه (`isRecorderOwnFace`)، ومنع استخدام نفس الوجه لطالبين في نفس الفجر مع حذف تلقائي للمتجهات المؤقتة خلال 24 ساعة.
   * **امتثال كامل لـ `Google Play Families` و`Apple App Store`:** فئة الأطفال `< 13` تعمل بالكامل عبر الإجماع والشهود بدون بصمة وجه سحابية، مع صفحة خصوصية رسمية (`/privacy`) وزر حذف نهائي للحساب داخل التطبيق (`DELETE /api/v1/account`).

---

## التشفير ما بعد الكمي (`Post-Quantum Cryptography`)

| الطبقة | الخوارزمية | المعيار |
| :--- | :--- | :--- |
| **نقل البيانات (HTTPS/TLS)** | `Hybrid PQ-TLS 1.3 (X25519MLKEM768)` | NIST FIPS 203 (عبر `Nginx + OpenSSL 3.5` / Cloudflare) |
| **سجل التدقيق غير القابل للتلاعب** | `SHA3-256` Hash Chain + توقيع `ML-DSA-65` | NIST FIPS 204 (عبر `paragonie/pqcrypto_compat`) |
| **توقيع دفعة المزامنة (`Outbox`)** | مظروف مرن `Ed25519` + هجين `Ed25519 + ML-DSA-44` | NIST FIPS 204 |
| **تشفير البصمات وحزم `BLE/QR`** | `AES-256-GCM` + `HMAC-SHA256` (مقاومة للكمّ أصلاً) | أمان `128-bit` ما بعد كمّي ضد Grover |

---

## مخطط التدفق المعماري

```mermaid
flowchart LR
    M["تطبيق Flutter (أوفلاين 100%)\nBLE 16B UUID + GPS UTC + Face AI + SQLite Outbox"]
    M -- "مزامنة تلقائية عبر PQ-TLS\n(Ed25519 / ML-DSA-44)" --> API["خادم Laravel 13 API\nZero-Trust Graph + EigenTrust + ML-DSA-65 Audit"]
    API --> DB["PostgreSQL 17\n(مصدر الحقيقة)"]
    API --> RD["Redis 7\n(الصدارة والكاش)"]
    ADM["لوحة التحكم Next.js 16 (RTL)\nالإدارة، الثقة المطلقة، الشفافية، /privacy"] <--> API
```

---

## هيكل المستودع (`Monorepo`)

```text
fajr/
├── backend/                     # Laravel 13 API + Sanctum + PQC (ML-DSA-65/44) + Zero-Trust Engine
├── admin/                       # Next.js 16 + TypeScript + Tailwind RTL Super Admin Dashboard & /privacy
├── mobile/                      # Flutter Offline-First App (BLE Mesh, Face AI, Peer QR, Native Android/iOS)
├── infra/                       # Nginx PQ-TLS, Docker Compose (PostgreSQL + Redis), Dockerfile, k6 Load Test
├── docs/
│   ├── PLAN_FINAL.md            # المخطط الهندسي والأمني الكامل (v5.0)
│   ├── DEPLOYMENT_AND_PILOT_GUIDE.md  # دليل النشر على VPS وخطة الأسبوعين التجريبيين
│   └── PROGRESS.md              # سجل التقدم وحالة الاكتمال
├── .github/workflows/ci.yml     # اختبارات Laravel + بناء Next.js + بناء Android Pilot APK تلقائياً
├── SECURITY.md                  # سياسة الأمان وخلو المستودع من الأسرار
└── LICENSE                      # رخصة MIT
```

---

## التشغيل المحلي السريع (`Quickstart`)

### 1. تشغيل الباك-إند (`Laravel 13` — يتطلب PHP `8.3/8.4` وComposer)
```bash
cd backend
cp .env.example .env
composer install
php artisan key:generate
touch database/database.sqlite
php artisan migrate --seed
php artisan test      # يشغّل 12 اختباراً آلياً (Zero-Trust, Sybil, Anti-Face-Swap, ML-DSA-65/44)
php artisan serve     # http://127.0.0.1:8000
```

> **ملاحظة أمنية:** كلمة مرور السوبر أدمن التجريبية للبيئة المحلية تُقرأ من متغير البيئة `SEED_ADMIN_PASSWORD` (راجع `backend/.env.example`) ويجب تغييرها فوراً في أي بيئة إنتاجية.

### 2. تشغيل لوحة التحكم (`Next.js 16` — يتطلب Node `22/24`)
```bash
cd admin
cp .env.example .env.local
npm install
npm run dev           # http://localhost:3000  (صفحة الخصوصية: http://localhost:3000/privacy)
```

### 3. تشغيل وبناء تطبيق الموبايل (`Flutter 3.x`)
```bash
cd mobile
flutter create . --platforms=android,ios --org app.fajr --no-overwrite
flutter pub get
flutter test
flutter run --dart-define=FAJR_API_URL=http://10.0.2.2:8000/api/v1
```
*(كما يقوم مسار [ci.yml](.github/workflows/ci.yml) ببناء ملف `fajr-pilot-android-apk` تلقائياً في GitHub Actions عند كل Push).*

---

## التوثيق التفصيلي
* **المخطط المعماري والأمني الكامل:** [docs/PLAN_FINAL.md](docs/PLAN_FINAL.md)
* **دليل النشر على VPS وخطة الأسبوعين التجريبيين:** [docs/DEPLOYMENT_AND_PILOT_GUIDE.md](docs/DEPLOYMENT_AND_PILOT_GUIDE.md)
* **ملف التقدم والتحقق:** [docs/PROGRESS.md](docs/PROGRESS.md)
* **سياسة الأمان وحماية الأسرار:** [SECURITY.md](SECURITY.md)
