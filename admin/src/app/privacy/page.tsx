import Link from "next/link";
import { ShieldCheck, Lock, Trash2, Users } from "lucide-react";

export const metadata = {
  title: "سياسة الخصوصية وحماية القُصَّر — تطبيق رجال الفجر",
  description:
    "السياسة الرسمية للخصوصية وحماية بيانات الطلاب والأطفال وفق متطلبات Google Play Families وApple App Store.",
};

export default function PrivacyPolicyPage() {
  return (
    <div className="min-h-screen bg-[var(--canvas)] px-5 py-10 text-[var(--ink)]">
      <div className="mx-auto max-w-3xl space-y-6">
        <header className="rounded-3xl bg-[var(--fajr-night)] p-8 text-white">
          <div className="mb-3 inline-flex items-center gap-2 rounded-full bg-white/10 px-3 py-1 text-xs font-semibold text-[var(--gold)]">
            <ShieldCheck className="h-4 w-4" />
            متوافق مع Google Play Families &amp; Apple App Store
          </div>
          <h1 className="text-2xl font-bold sm:text-3xl">
            سياسة الخصوصية وحماية الطلاب — تطبيق «رجال الفجر»
          </h1>
          <p className="mt-2 text-sm text-white/75">
            آخر تحديث: ديسمبر 2026 • بدون أي إعلانات (Zero Ad SDKs) وبدون بيع أو مشاركة أي بيانات مع أطراف ثالثة.
          </p>
        </header>

        <section className="space-y-4 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-6 text-sm leading-7">
          <h2 className="flex items-center gap-2 text-base font-bold text-[var(--ink)]">
            <Lock className="h-4 w-4 text-[var(--emerald)]" />
            1. عدم تخزين صور الوجوه الخام نهائياً
          </h2>
          <p className="text-[var(--ink-muted)]">
            لا يقوم تطبيق «رجال الفجر» بحفظ أو رفع أي صورة خام لوجه أي طالب أو طفل. تتم معالجة الكاميرا لحظياً داخل ذاكرة الهاتف العشوائية فقط، ثم تُحذف مصفوفات البكسل فوراً من الذاكرة (Zero Retention).
          </p>

          <h2 className="flex items-center gap-2 pt-2 text-base font-bold text-[var(--ink)]">
            <Users className="h-4 w-4 text-[var(--gold)]" />
            2. حماية خاصة لفئة الأطفال (أقل من 13 سنة)
          </h2>
          <ul className="list-disc space-y-1.5 pr-5 text-[var(--ink-muted)]">
            <li>لا يُشترط للأطفال أقل من 13 سنة تخزين أي متجه بيومتري على السيرفر؛ يُوثَّق حضورهم عبر الإجماع اللامركزي وشهادة الحاضرين أو المشرفين.</li>
            <li>في حال اختيار تفعيل البصمة الوجهية المشفّرة (AES-256-GCM) لفئة الإعدادي والثانوي (13–18 سنة)، يتطلب ذلك موافقة صريحة (وموافقة ولي الأمر للقُصَّر)، وتُحذف أي متجهات مؤقتة للمطابقة تلقائياً خلال 24 ساعة.</li>
            <li>لا يُطلب رقم هاتف أو بريد إلكتروني من الطفل؛ يكفي اسم مستخدم/كود قصير ورمز PIN.</li>
          </ul>

          <h2 className="pt-2 text-base font-bold text-[var(--ink)]">
            3. الموقع الجغرافي والبلوتوث (أثناء نافذة الفجر فقط)
          </h2>
          <p className="text-[var(--ink-muted)]">
            يُستخدم الموقع الجغرافي (GPS) والبلوتوث منخفض الطاقة (BLE) حصرياً عند ضغط الطالب على زر «سجّل حضوري الآن» داخل نافذة الـ 30 دقيقة بعد أذان الفجر للتحقق من الوجود الفعلي في المسجد أوفلاين. لا يوجد أي تتبع في الخلفية خارج وقت التسجيل.
          </p>

          <h2 className="pt-2 text-base font-bold text-[var(--ink)]">
            4. التشفير ما بعد الكمي وأمان البيانات
          </h2>
          <p className="text-[var(--ink-muted)]">
            تُحمى جميع الاتصالات بتشفير النقل الهجين ما بعد الكمي (TLS 1.3 X25519MLKEM768)، وتُشفَّر البيانات الحساسة بـ AES-256-GCM، وتُوثَّق الإجراءات الإدارية بسلسلة تدقيق مربوطة بـ SHA3-256 وموقّعة بـ ML-DSA-65.
          </p>

          <h2 className="flex items-center gap-2 pt-2 text-base font-bold text-[var(--crimson)]">
            <Trash2 className="h-4 w-4" />
            5. حق الحذف النهائي الفوري داخل التطبيق
          </h2>
          <p className="text-[var(--ink-muted)]">
            يملك كل مستخدم أو ولي أمر زرّاً مباشراً داخل شاشة «حسابي والإعدادات» لحذف الحساب وكافة البيانات البيومترية المشفّرة نهائياً وفوراً من الهاتف ومن الخادم.
          </p>
        </section>

        <div className="flex items-center justify-between text-xs text-[var(--ink-muted)]">
          <Link
            href="/"
            className="font-semibold text-[var(--fajr-night)] underline"
          >
            ← العودة إلى لوحة التحكم
          </Link>
          <span>تطبيق رجال الفجر • Zero-Trust &amp; Privacy-First</span>
        </div>
      </div>
    </div>
  );
}
