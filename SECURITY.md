# سياسة الأمان (`SECURITY.md`)

## 1. سياسة عدم وجود أسرار في المستودع (`Zero-Secrets Policy`)
هذا المستودع عام (`Public`) ولا يحتوي على أي أسرار إنتاجية أو مفاتيح خاصة أو قواعد بيانات فعلية:
* جميع ملفات `.env` و`.env.local` و`database.sqlite` ومفاتيح Firebase (`google-services.json`, `GoogleService-Info.plist`) ومفاتيح التوقيع (`.pem`, `.key`, `.jks`) مستبعدة تماماً عبر `.gitignore`.
* يتم توفير ملفات قوالب فقط (`backend/.env.example` و`admin/.env.example`) بقيم فارغة أو وصفية.
* كلمة مرور السوبر أدمن في `DatabaseSeeder` مخصصة للتطوير المحلي فقط وتُضبط عبر متغير البيئة `SEED_ADMIN_PASSWORD`.

## 2. الضمانات التشفيرية المطبّقة
* **التشفير أثناء النقل (`In-Transit`):** دعم `Hybrid PQ-TLS 1.3 (X25519MLKEM768 — NIST FIPS 203)` في [infra/nginx-pqtls.conf](infra/nginx-pqtls.conf).
* **سجل التدقيق غير القابل للتلاعب:** سلسلة هاش `SHA3-256` موقّعة بـ **`ML-DSA-65` (NIST FIPS 204)** مع دالة تحقق كاملة (`PostQuantumAuditService::verifyChain()`).
* **توقيع الأجهزة والمزامنة:** `Ed25519` مع دعم المظروف الهجين **`Ed25519 + ML-DSA-44`**.
* **تشفير البيانات البيومترية:** `AES-256-GCM` مع اشتقاق مفاتيح بـ `SHA3-256` وعدم تخزين أي صور خام للوجوه إطلاقاً، وحذف تلقائي للمتجهات المؤقتة خلال 24 ساعة.
* **حماية الشاشة والوقت أوفلاين:** `FLAG_SECURE` على Android لمنع تصوير شاشة الـ `Peer QR`، وساعة مزدوجة `SystemClock.elapsedRealtime() + BOOT_COUNT + GNSS Satellite UTC`.

## 3. قائمة التحصين الإلزامية قبل النشر الإنتاجي
1. تعيين `APP_ENV=production` و`APP_DEBUG=false` وتوليد `APP_KEY` جديد عبر `php artisan key:generate`.
2. توليد بذرة عشوائية قوية بـ 64 محرفاً ست عشرياً لـ `FAJR_PQC_AUDIT_SEED_HEX` وحفظها في مدير الأسرار فقط.
3. تغيير كلمة مرور السوبر أدمن الافتراضية فوراً بعد التأسيس الأولي.
4. تقييد `CORS_ALLOWED_ORIGINS` بدومين لوحة التحكم الإنتاجي فقط (`https://admin.example.com`).
5. عدم استخدام قاعدة SQLite في الإنتاج؛ الاعتماد على `PostgreSQL 17` + `Redis 7` مع نسخ احتياطي مشفّر يومي.

## 4. الإبلاغ عن الثغرات الأمنية
في حال اكتشاف أي ثغرة أمنية، يرجى عدم فتح Issue علني يحتوي على تفاصيل الاستغلال؛ تواصل مباشرةً عبر آلية **GitHub Security Advisories (Private Vulnerability Reporting)** في المستودع.
