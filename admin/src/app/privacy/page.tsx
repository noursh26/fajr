import Link from "next/link";
import { ShieldCheck, Lock, Trash2, Users, Download, Fingerprint } from "lucide-react";

export const metadata = {
  title: "سياسة الخصوصية وحماية القُصَّر — تطبيق رجال الفجر",
  description:
    "السياسة الرسمية للخصوصية وحماية بيانات الطلاب والأطفال وتشفير البصمة الوجهية الفريدة في تطبيق رجال الفجر.",
};

export default function PrivacyPolicyPage() {
  return (
    <div className="min-h-dvh overflow-x-clip bg-[var(--paper)] px-4 py-6 text-[var(--night)] sm:px-5 sm:py-10">
      <div className="mx-auto w-full max-w-3xl space-y-6">
        <header className="fajr-courtyard-hero rounded-[24px] p-5 text-[var(--ivory)] shadow-xl sm:rounded-[28px] sm:p-8">
          <div className="mb-4 flex flex-wrap items-center justify-between gap-3 sm:mb-5">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img
              src="/brand/lockup-light.png"
              alt="رجال الفجر"
              className="h-9 w-auto object-contain sm:h-10"
            />
            <span className="fajr-pill fajr-pill-present !px-3 !py-1 !text-[11px]">
              <ShieldCheck className="h-4 w-4 shrink-0" />
              <span>حماية القُصَّر والبيانات المشفّرة</span>
            </span>
          </div>
          <h1 className="font-display text-2xl leading-snug text-[var(--ivory)] sm:text-3xl">
            سياسة الخصوصية وحماية الطلاب — «رجال الفجر»
          </h1>
          <p className="mt-2.5 text-sm leading-7 text-[var(--ivory)]/88">
            آخر تحديث: ديسمبر 2026 · صفر إعلانات (Zero Ad SDKs) · صفر بيع أو مشاركة
            للبيانات · لا حفظ لصور الوجوه الخام نهائياً.
          </p>
        </header>

        <section className="space-y-5 rounded-[24px] bg-[var(--ivory)] p-5 text-sm leading-8 sm:p-7">
          <div className="space-y-2">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Lock className="h-4 w-4 shrink-0 text-[var(--emerald)]" />
              <span>١. عدم تخزين صور الوجوه الخام نهائياً</span>
            </h2>
            <p className="text-[var(--dusk)]">
              لا يقوم تطبيق «رجال الفجر» بحفظ أو رفع أي صورة خام لوجه أي مستخدم أو
              ولي أمر. تتم معالجة الكاميرا لحظياً داخل ذاكرة الهاتف العشوائية فقط
              لاستخراج متجه رياضي رقمي، ثم تُحذف مصفوفات البكسل فوراً من الذاكرة
              (Zero Photo Retention).
            </p>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Fingerprint className="h-4 w-4 shrink-0 text-[var(--accent-light)]" />
              <span>٢. المتجه الرياضي المشفّر (معرّف وجه فريد لكل حساب)</span>
            </h2>
            <p className="text-[var(--dusk)]">
              يُشفَّر المتجه الرياضي للوجه بخوارزمية <strong className="text-[var(--night)]">AES-256-GCM</strong>{" "}
              ويُربط بمعرّف فريد (<span dir="ltr" className="font-mono text-xs">biometric_uid</span>)
              لكل حساب بهدف ضمان عدم تكرار الحسابات لنفس الشخص، ومنع انتحال الوجه أثناء
              التسجيل، وتمكين المطابقة الدقيقة والآمنة دون إمكانية إعادة بناء صورة الوجه من المتجه.
            </p>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Users className="h-4 w-4 shrink-0 text-[var(--accent-light)]" />
              <span>٣. توثيق ولي الأمر لحسابات القُصَّر (دون 18 سنة)</span>
            </h2>
            <ul className="list-disc space-y-1.5 pe-2 ps-5 text-[var(--dusk)]">
              <li>
                يتطلب إنشاء أي حساب لقاصر (ابتدائي، إعدادي، أو ثانوي) حضور ولي الأمر
                وإتمام التحقق الحي من وجه ولي الأمر، لمنع إنشاء حسابات عشوائية دون
                إشراف عائلي.
              </li>
              <li>
                يُشفَّر متجه التحقق الخاص بولي الأمر أيضاً بـ AES-256-GCM دون حفظ أي
                صورة خام، ويمكن للولي توثيق أبنائه في العائلة نفسها ضمن حد أمان مضبوط.
              </li>
              <li>
                بالنسبة لأطفال الابتدائي الذين لا يملكون هواتف شخصية، يمكن توثيق حضورهم
                في المسجد بسهولة عبر المشرف أو رفيق موثوق مع شفافية كاملة.
              </li>
            </ul>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display text-base text-[var(--night)]">
              ٤. الموقع الجغرافي والبلوتوث (أثناء نافذة الفجر فقط)
            </h2>
            <p className="text-[var(--dusk)]">
              يُستخدم الموقع الجغرافي (GPS) والبلوتوث منخفض الطاقة (BLE) حصرياً عند
              ضغط المستخدم على زر «سجّل حضور الفجر» داخل نافذة الـ 30 دقيقة بعد أذان
              الفجر للتحقق من الوجود الفعلي في المسجد أوفلاين. لا يوجد أي تتبع في
              الخلفية خارج وقت التسجيل.
            </p>
          </div>

          <div className="space-y-2 border-t border-[var(--border)] pt-4">
            <h2 className="font-display text-base text-[var(--night)]">
              ٥. التشفير ما بعد الكمي وأمان البيانات
            </h2>
            <p className="text-[var(--dusk)]">
              تُحمى الاتصالات بتشفير النقل الحديث (HTTPS/TLS 1.3)، وتُشفَّر
              البيانات البيومترية الرياضية بـ AES-256-GCM، وتُوثَّق سجلات الأمان
              بسلسلة تدقيق مربوطة بـ SHA3-256 وموقّعة بـ NIST FIPS 204 ML-DSA-65.
            </p>
          </div>

          <div className="space-y-2 rounded-[18px] bg-[var(--action-needed)]/75 p-4">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)]">
              <Trash2 className="h-4 w-4 shrink-0 text-[var(--crimson)]" />
              <span>٦. حق الحذف النهائي الفوري داخل التطبيق</span>
            </h2>
            <p className="text-[var(--night)]/88">
              يملك كل مستخدم أو ولي أمر زرّاً مباشراً داخل شاشة «حسابي والإعدادات»
              في التطبيق لحذف الحساب وكافة البصمات الرياضية المشفّرة نهائياً وفوراً
              من الهاتف ومن الخادم.
            </p>
          </div>
        </section>

        <div className="flex flex-col items-start justify-between gap-3 text-xs text-[var(--dusk)] sm:flex-row sm:items-center">
          <Link
            href="/"
            className="inline-flex min-h-11 items-center gap-2 rounded-[12px] bg-[var(--night)] px-4 py-2.5 font-bold text-[var(--amber)] transition hover:bg-[var(--slate)]"
          >
            <Download className="h-4 w-4 shrink-0" />
            <span>العودة لصفحة تحميل التطبيق</span>
          </Link>
          <span className="py-1">رجال الفجر · على الفجر منلتقي</span>
        </div>
      </div>
    </div>
  );
}
