# تطبيق الموبايل «رجال الفجر» (Flutter — Offline-First)

## تشغيل المشروع بعد تثبيت Flutter SDK
```bash
cd mobile
flutter create . --platforms=android,ios --org app.fajr --no-overwrite
flutter pub get
flutter test
flutter run --dart-define=FAJR_API_URL=http://10.0.2.2:8000/api/v1
```

## الملفات الأساسية الجاهزة
- `lib/core/crypto/ble_token_service.dart`: توليد `16-byte Rotating BLE Service UUID` (`HMAC-SHA256`) مطابق تماماً للسيرفر + توقيع `Ed25519` + فحص منع انتحال الوجه الأوفلاين (`isRecorderOwnFace`).
- `lib/core/time/offline_clock_service.dart`: ساعة الأوفلاين المانعة للتلاعب (`Monotonic + GNSS Satellite UTC`) وتثبيت `GPS Pre-Lock`.
- `lib/core/ble/mosque_mesh_service.dart`: بوابة تفعيل البلوتوث + البث والمسح المتبادل (`Mutual BLE Sweep`) بـ `RSSI >= -80 dBm`.
- `lib/core/sync/offline_outbox_service.dart`: قاعدة `SQLite` المحلية (Outbox + قائمة المسجد الأوفلاين) + المزامنة الفورية عبر `connectivity_plus`.
- `lib/features/checkin/student_home_screen.dart`: واجهة الطالب البسيطة جداً بزر واحد (`سجّل حضوري الآن`) مع خطوات احتياطية صامتة (`BLE -> Face -> QR Fallback`).
- `lib/features/assist/assist_child_sheet.dart`: تسجيل طلاب الابتدائي بلا هاتف في 3 لمسات بدون بطاقات ورقية.

## أذونات Android وiOS المطلوبة عند البناء
- **Android (`AndroidManifest.xml`):** `BLUETOOTH_SCAN`, `BLUETOOTH_ADVERTISE`, `BLUETOOTH_CONNECT`, `ACCESS_FINE_LOCATION`, `CAMERA`.
- **iOS (`Info.plist`):** `NSBluetoothAlwaysUsageDescription`, `NSBluetoothPeripheralUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSCameraUsageDescription`.
