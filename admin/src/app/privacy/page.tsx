import Link from "next/link";
import { ShieldCheck, Lock, Trash2, Users, Download } from "lucide-react";

export const metadata = {
  title: "سياسة الخصوصية وحماية القُصَّر — تطبيق رجال الفجر",
  description:
    "السياسة الرسمية للخصوصية وحماية بيانات الطلاب والأطفال وفق متطلبات Google Play Families وApple App Store.",
};

export default function PrivacyPolicyPage() {
  return (
    <div className="min-h-screen bg-[var(--paper)] px-5 py-10 text-[var(--night)]">
      <div className="mx-auto max-w-3xl space-y-6">
        <header className="fajr-courtyard-hero rounded-[28px] p-8 text-[var(--ivory)] shadow-xl">
          <div className="mb-5 flex flex-wrap items-center justify-between gap-3">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img
              src="/brand/lockup-light.png"
              alt="رجال الفجر"
              className="h-10 w-auto object-contain"
            />
            <span className="fajr-pill fajr-pill-present">
              <ShieldCheck className="h-4 w-4" />
              Google Play Families &amp; App Store
            </span>
          </div>
          <h1 className="font-display text-2xl leading-snug text-[var(--ivory)] sm:text-3xl">
            سياسة الخصوصية وحماية الطلاب — «رجال الفجر»
          </h1>
          <p className="mt-2.5 text-sm leading-7 text-[var(--muted-dark)]">
            آخر تحديث: ديسمبر 2026 · صفر إعلانات (Zero Ad SDKs) · صفر بيع أو مشاركة
            للبيانات · لا مقارنة علنية للعبادة ولا نشر لصور الوجوه.
          </p>
        </header>

        <section className="space-y-5 rounded-[24px] bg-[var(--ivory)] p-7 text-sm leading-8">
          <div className="space-y-2">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Lock className="h-4 w-4 text-[var(--emerald)]" />
              ١. عدم تخزين صور الوجوه الخام نهائياً
            </h2>
            <p className="text-[var(--dusk)]">
              لا يقوم تطبيق «رجال الفجر» بحفظ أو رفع أي صورة خام لوجه أي طالب أو
              طفل. تتم معالجة الكاميرا لحظياً داخل ذاكرة الهاتف العشوائية فقط، ثم
              تُحذف مصفوفات البكسل فوراً من الذاكرة (Zero Retention).
            </p>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Users className="h-4 w-4 text-[var(--accent-light)]" />
              ٢. حماية خاصة لفئة الأطفال (أقل من 13 سنة)
            </h2>
            <ul className="list-disc space-y-1.5 pe-2 ps-5 text-[var(--dusk)]">
              <li>
                لا يُشترط للأطفال أقل من 13 سنة تخزين أي متجه بيومتري على السيرفر؛
                يُوثَّق حضورهم عبر الإجماع اللامركزي وشهادة الحاضرين أو المشرفين.
              </li>
              <li>
                في حال اختيار تفعيل البصمة الوجهية المشفّرة (AES-256-GCM) لفئة
                الإعدادي والثانوي (13–18 سنة)، يتطلب ذلك موافقة صريحة وموافقة ولي
                الأمر، وتُحذف أي متجهات مؤقتة للمطابقة تلقائياً خلال 24 ساعة.
              </li>
              <li>
                لا يُطلب رقم هاتف أو بريد إلكتروني من الطفل؛ يكفي اسم مستخدم أو كود
                قصير ورمز PIN.
              </li>
            </ul>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display text-base text-[var(--night)]">
              ٣. الموقع الجغرافي والبلوتوث (أثناء نافذة الفجر فقط)
            </h2>
            <p className="text-[var(--dusk)]">
              يُستخدم الموقع الجغرافي (GPS) والبلوتوث منخفض الطاقة (BLE) حصرياً عند
              ضغط الطالب على زر «سجّل حضور الفجر» داخل نافذة الـ 30 دقيقة بعد أذان
              الفجر للتحقق من الوجود الفعلي في المسجد أوفلاين. لا يوجد أي تتبع في
              الخلفية خارج وقت التسجيل.
            </p>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display text-base text-[var(--night)]">
              ٤. التشفير ما بعد الكمي وأمان البيانات
            </h2>
            <p className="text-[var(--dusk)]">
              تُحمى الاتصالات بتشفير النقل الحديث (HTTPS/TLS 1.3)، وتُشفَّر
              البيانات الحساسة بـ AES-256-GCM، وتُوثَّق الإجراءات الإدارية بسلسلة
              تدقيق مربوطة بـ SHA3-256 وموقّعة بـ NIST FIPS 204 ML-DSA-65.
            </p>
          </div>

          <div className="space-y-2 rounded-[18px] bg-[var(--action-needed)]/70 p-4">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Trash2 className="h-4 w-4 text-[var(--crimson)]" />
              ٥. حق الحذف النهائي الفوري داخل التطبيق
            </h2>
            <p className="text-[var(--night)]/85">
              يملك كل مستخدم أو ولي أمر زرّاً مباشراً داخل شاشة «حسابي والإعدادات»
              لحذف الحساب وكافة البيانات البيومترية المشفّرة نهائياً وفوراً من
              الهاتف ومن الخادم.
            </p>
          </div>
        </section>

        <div className="flex flex-wrap items-center justify-between gap-3 text-xs text-[var(--dusk)]">
          <div className="flex items-center gap-4">
            <Link
              href="/"
              className="font-bold text-[var(--night)] underline underline-offset-4"
            >
              ← العودة إلى لوحة التحكم
            </Link>
            <Link
              href="/download/"
              className="inline-flex items-center gap-1 font-bold text-[var(--accent-light)] underline underline-offset-4"
            >
              <Download className="h-3.5 w-3.5" />
              تحميل التطبيق (APK)
            </Link>
          </div>
          <span>رجال الفجر · على الفجر منلتقي</span>
        </div>
      </div>
    </div>
  );
}
