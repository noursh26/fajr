"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import {
  Check,
  Copy,
  Download,
  ExternalLink,
  FileCheck2,
  Fingerprint,
  Lock,
  Share2,
  ShieldCheck,
  Smartphone,
  WifiOff,
} from "lucide-react";

interface ReleaseManifest {
  app_name: string;
  version_name: string;
  build_number: number;
  build_type: string;
  file_name: string;
  latest_file_name: string;
  download_url: string;
  versioned_url: string;
  size_bytes: number;
  size_mb: string;
  sha256: string;
  min_android: string;
  commit_short: string;
  built_at_utc: string;
}

export default function DownloadClient() {
  const [release, setRelease] = useState<ReleaseManifest | null>(null);
  const [loading, setLoading] = useState(true);
  const [manifestMissing, setManifestMissing] = useState(false);
  const [origin, setOrigin] = useState("https://fajr.nourxtech.com");
  const [copiedField, setCopiedField] = useState<string | null>(null);

  useEffect(() => {
    if (typeof window !== "undefined") {
      setOrigin(window.location.origin);
    }

    fetch("/downloads/release.json", { cache: "no-store" })
      .then(async (res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return (await res.json()) as ReleaseManifest;
      })
      .then((data) => {
        setRelease(data);
        setManifestMissing(false);
      })
      .catch(() => {
        setManifestMissing(true);
      })
      .finally(() => setLoading(false));
  }, []);

  const directApkPath = release?.download_url || "/downloads/fajr-latest.apk";
  const directApkFullUrl = `${origin}${directApkPath}`;
  const downloadPageUrl = `${origin}/download/`;

  async function copyText(key: string, value: string) {
    try {
      await navigator.clipboard.writeText(value);
      setCopiedField(key);
      setTimeout(() => setCopiedField((prev) => (prev === key ? null : prev)), 2200);
    } catch {
      // Fallback ignored on restricted clipboards
    }
  }

  async function shareDownloadPage() {
    if (typeof navigator !== "undefined" && navigator.share) {
      try {
        await navigator.share({
          title: "تحميل تطبيق رجال الفجر (Android)",
          text: `حمّل أحدث نسخة من تطبيق رجال الفجر (${release ? `v${release.version_name}` : "Release APK"}):`,
          url: downloadPageUrl,
        });
        return;
      } catch {
        // User cancelled or share unavailable — fall through to copy
      }
    }
    await copyText("page", downloadPageUrl);
  }

  const formattedDate = release?.built_at_utc
    ? new Date(release.built_at_utc).toLocaleString("ar-JO", {
        dateStyle: "medium",
        timeStyle: "short",
      })
    : null;

  return (
    <div className="min-h-screen bg-[var(--canvas)] px-4 py-8 text-[var(--ink)] sm:px-6 sm:py-12">
      <div className="mx-auto max-w-3xl space-y-6">
        {/* Hero Card */}
        <header className="relative overflow-hidden rounded-3xl bg-[var(--fajr-night)] p-7 text-white shadow-xl sm:p-9">
          <div className="pointer-events-none absolute -left-20 -top-20 h-56 w-56 rounded-full bg-[var(--gold)]/15 blur-3xl" />
          <div className="pointer-events-none absolute -bottom-24 -right-16 h-56 w-56 rounded-full bg-[var(--emerald)]/20 blur-3xl" />

          <div className="relative space-y-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <span className="inline-flex items-center gap-2 rounded-full border border-white/15 bg-white/10 px-3.5 py-1 text-xs font-semibold text-[var(--gold)]">
                <ShieldCheck className="h-4 w-4" />
                نسخة Release رسمية موقّعة رقمياً • أندرويد وهواوي
              </span>

              {release && (
                <span className="tabular-nums rounded-full bg-[var(--emerald)]/25 px-3 py-1 text-xs font-bold text-emerald-200">
                  v{release.version_name} (Build #{release.build_number})
                </span>
              )}
            </div>

            <div className="flex items-start gap-4">
              <div className="flex h-14 w-14 shrink-0 items-center justify-center rounded-2xl border border-white/15 bg-[var(--fajr-night-elevated)] text-[var(--gold)] shadow-lg">
                <Smartphone className="h-7 w-7" />
              </div>
              <div>
                <h1 className="text-2xl font-bold tracking-tight sm:text-3xl">
                  تحميل تطبيق «رجال الفجر»
                </h1>
                <p className="mt-1.5 text-sm leading-6 text-white/75">
                  تطبيق حضور الفجر اللامركزي للمساجد والطلاب — يعمل داخل المسجد{" "}
                  <strong className="text-white">100% بدون إنترنت</strong> عبر البلوتوث وQR
                  وبصمة الوجه المحلية دون تخزين أي صور.
                </p>
              </div>
            </div>

            {/* Primary Download CTA */}
            <div className="flex flex-col gap-3 pt-1 sm:flex-row sm:items-center">
              <a
                href={directApkPath}
                download={release?.latest_file_name || "fajr-latest.apk"}
                className="inline-flex flex-1 items-center justify-center gap-2.5 rounded-2xl bg-[var(--emerald)] px-6 py-4 text-base font-bold text-white shadow-lg transition hover:brightness-110 active:scale-[0.99]"
              >
                <Download className="h-5 w-5" />
                <span>
                  تحميل التطبيق الآن (APK)
                  {release?.size_mb ? ` — ${release.size_mb}` : ""}
                </span>
              </a>

              <button
                type="button"
                onClick={shareDownloadPage}
                className="inline-flex items-center justify-center gap-2 rounded-2xl border border-white/20 bg-white/10 px-5 py-4 text-sm font-semibold text-white transition hover:bg-white/15"
              >
                {copiedField === "page" ? (
                  <>
                    <Check className="h-4 w-4 text-emerald-300" />
                    <span>تم نسخ رابط الصفحة</span>
                  </>
                ) : (
                  <>
                    <Share2 className="h-4 w-4 text-[var(--gold)]" />
                    <span>مشاركة لمجموعة المسجد</span>
                  </>
                )}
              </button>
            </div>

            {/* Release Metadata Grid */}
            <div className="grid grid-cols-2 gap-3 pt-2 sm:grid-cols-4">
              <div className="rounded-2xl border border-white/10 bg-white/5 p-3">
                <div className="text-[11px] text-white/60">الإصدار الحالي</div>
                <div className="tabular-nums mt-0.5 text-sm font-bold text-white">
                  {loading
                    ? "جارٍ التحميل..."
                    : release
                      ? `v${release.version_name}`
                      : "أحدث إصدار"}
                </div>
              </div>
              <div className="rounded-2xl border border-white/10 bg-white/5 p-3">
                <div className="text-[11px] text-white/60">حجم الملف</div>
                <div className="tabular-nums mt-0.5 text-sm font-bold text-white">
                  {loading ? "—" : release?.size_mb || "APK Release"}
                </div>
              </div>
              <div className="rounded-2xl border border-white/10 bg-white/5 p-3">
                <div className="text-[11px] text-white/60">النظام المطلوب</div>
                <div className="mt-0.5 text-sm font-bold text-white">
                  {release?.min_android || "Android 7.0+"}
                </div>
              </div>
              <div className="rounded-2xl border border-white/10 bg-white/5 p-3">
                <div className="text-[11px] text-white/60">آخر تحديث</div>
                <div className="mt-0.5 text-xs font-semibold text-white/90">
                  {loading ? "—" : formattedDate || "متاح للتحميل"}
                </div>
              </div>
            </div>
          </div>
        </header>

        {/* Direct Link & Cryptographic Checksum */}
        <section className="space-y-4 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-6 shadow-sm">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="flex items-center gap-2 text-base font-bold text-[var(--ink)]">
              <FileCheck2 className="h-5 w-5 text-[var(--emerald)]" />
              الرابط المباشر والتحقق من سلامة الملف
            </h2>
            {release?.versioned_url && (
              <a
                href={release.versioned_url}
                download={release.file_name}
                className="inline-flex items-center gap-1 text-xs font-semibold text-[var(--emerald)] underline hover:opacity-80"
              >
                <span>تحميل النسخة المرقّمة ({release.file_name})</span>
                <ExternalLink className="h-3.5 w-3.5" />
              </a>
            )}
          </div>

          <div className="space-y-3">
            {/* Permanent Direct Link */}
            <div className="rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-3.5">
              <div className="mb-1.5 flex items-center justify-between gap-2">
                <span className="text-xs font-semibold text-[var(--ink-muted)]">
                  الرابط المباشر الدائم لملف APK (يتحدث تلقائياً مع كل إصدار):
                </span>
                <button
                  type="button"
                  onClick={() => copyText("apk", directApkFullUrl)}
                  className="inline-flex items-center gap-1 rounded-lg bg-[var(--fajr-night)] px-2.5 py-1 text-xs font-semibold text-white transition hover:bg-[var(--fajr-night-elevated)]"
                >
                  {copiedField === "apk" ? (
                    <>
                      <Check className="h-3.5 w-3.5 text-emerald-300" />
                      <span>تم النسخ</span>
                    </>
                  ) : (
                    <>
                      <Copy className="h-3.5 w-3.5" />
                      <span>نسخ الرابط</span>
                    </>
                  )}
                </button>
              </div>
              <code
                dir="ltr"
                className="block overflow-x-auto rounded-lg bg-white px-3 py-2 text-xs font-medium text-[var(--ink)] border border-[var(--border)]"
              >
                {directApkFullUrl}
              </code>
            </div>

            {/* SHA-256 Checksum */}
            {release?.sha256 && (
              <div className="rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-3.5">
                <div className="mb-1.5 flex items-center justify-between gap-2">
                  <span className="text-xs font-semibold text-[var(--ink-muted)]">
                    بصمة التحقق SHA-256 (Commit {release.commit_short}):
                  </span>
                  <button
                    type="button"
                    onClick={() => copyText("sha", release.sha256)}
                    className="inline-flex items-center gap-1 rounded-lg border border-[var(--border)] bg-white px-2.5 py-1 text-xs font-semibold text-[var(--ink)] transition hover:bg-[var(--surface-muted)]"
                  >
                    {copiedField === "sha" ? (
                      <>
                        <Check className="h-3.5 w-3.5 text-[var(--emerald)]" />
                        <span>تم النسخ</span>
                      </>
                    ) : (
                      <>
                        <Copy className="h-3.5 w-3.5" />
                        <span>نسخ SHA-256</span>
                      </>
                    )}
                  </button>
                </div>
                <code
                  dir="ltr"
                  className="block break-all rounded-lg bg-white px-3 py-2 font-mono text-[11px] text-[var(--ink-muted)] border border-[var(--border)]"
                >
                  {release.sha256}
                </code>
              </div>
            )}

            {manifestMissing && !loading && (
              <p className="rounded-xl bg-[var(--gold-soft)] px-4 py-3 text-xs font-medium text-[var(--ink)]">
                جارٍ تجهيز بيانات الإصدار الأحدث من خادم البناء التلقائي. يمكنك استخدام زر التحميل المباشر أعلاه فور اكتمال النشر.
              </p>
            )}
          </div>
        </section>

        {/* 3-Step Install Guide */}
        <section className="space-y-4 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-6 shadow-sm">
          <h2 className="text-base font-bold text-[var(--ink)]">
            خطوات التثبيت السريع على أجهزة أندرويد وهواوي
          </h2>
          <ol className="grid gap-3 sm:grid-cols-3">
            <li className="rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-4">
              <div className="mb-2 flex h-7 w-7 items-center justify-center rounded-full bg-[var(--fajr-night)] text-xs font-bold text-[var(--gold)]">
                1
              </div>
              <div className="text-sm font-bold text-[var(--ink)]">
                تنزيل ملف APK
              </div>
              <p className="mt-1 text-xs leading-6 text-[var(--ink-muted)]">
                اضغط زر «تحميل التطبيق الآن» وانتظر اكتمال تحميل ملف{" "}
                <span dir="ltr" className="font-mono font-semibold">
                  fajr-latest.apk
                </span>{" "}
                في شريط الإشعارات.
              </p>
            </li>
            <li className="rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-4">
              <div className="mb-2 flex h-7 w-7 items-center justify-center rounded-full bg-[var(--fajr-night)] text-xs font-bold text-[var(--gold)]">
                2
              </div>
              <div className="text-sm font-bold text-[var(--ink)]">
                السماح بالتثبيت مرة واحدة
              </div>
              <p className="mt-1 text-xs leading-6 text-[var(--ink-muted)]">
                افتح الملف؛ إذا طلب الهاتف إذن «التثبيت من هذا المصدر» فعّله للمتصفح
                مرة واحدة ثم اضغط <strong>تثبيت</strong>.
              </p>
            </li>
            <li className="rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-4">
              <div className="mb-2 flex h-7 w-7 items-center justify-center rounded-full bg-[var(--fajr-night)] text-xs font-bold text-[var(--gold)]">
                3
              </div>
              <div className="text-sm font-bold text-[var(--ink)]">
                دخول واحد ثم عمل أوفلاين
              </div>
              <p className="mt-1 text-xs leading-6 text-[var(--ink-muted)]">
                سجّل الدخول في المنزل بكودك ورمز PIN، وبعدها يعمل التطبيق داخل
                المسجد 100% بدون إنترنت مع مزامنة فورية لاحقاً.
              </p>
            </li>
          </ol>
        </section>

        {/* Privacy & Architecture Trust Strip */}
        <section className="grid gap-3 sm:grid-cols-3">
          <div className="flex items-start gap-3 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-4">
            <WifiOff className="mt-0.5 h-5 w-5 shrink-0 text-[var(--emerald)]" />
            <div>
              <div className="text-xs font-bold text-[var(--ink)]">
                100% أوفلاين في المسجد
              </div>
              <p className="mt-0.5 text-[11px] leading-5 text-[var(--ink-muted)]">
                التحقق عبر البلوتوث وQR وساعة الهاتف المحمية مع طابور مزامنة تلقائي.
              </p>
            </div>
          </div>
          <div className="flex items-start gap-3 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-4">
            <Fingerprint className="mt-0.5 h-5 w-5 shrink-0 text-[var(--gold)]" />
            <div>
              <div className="text-xs font-bold text-[var(--ink)]">
                صفر تخزين لصور الوجوه
              </div>
              <p className="mt-0.5 text-[11px] leading-5 text-[var(--ink-muted)]">
                معالجة فورية في الذاكرة فقط ومسار شهود خاص لأطفال الابتدائي.
              </p>
            </div>
          </div>
          <div className="flex items-start gap-3 rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-4">
            <Lock className="mt-0.5 h-5 w-5 shrink-0 text-[var(--fajr-night)]" />
            <div>
              <div className="text-xs font-bold text-[var(--ink)]">
                تحديثات سلسة بدون حذف
              </div>
              <p className="mt-0.5 text-[11px] leading-5 text-[var(--ink-muted)]">
                موقّع بمفتاح Release ثابت لتثبيت التحديثات فوق النسخة السابقة مباشرة.
              </p>
            </div>
          </div>
        </section>

        {/* Footer Links */}
        <footer className="flex flex-wrap items-center justify-between gap-3 pt-2 text-xs text-[var(--ink-muted)]">
          <div className="flex items-center gap-4">
            <Link
              href="/"
              className="font-semibold text-[var(--fajr-night)] underline hover:opacity-80"
            >
              لوحة التحكم الإدارية
            </Link>
            <Link
              href="/privacy/"
              className="font-semibold text-[var(--fajr-night)] underline hover:opacity-80"
            >
              سياسة الخصوصية وحماية القُصَّر
            </Link>
          </div>
          <span>تطبيق رجال الفجر • Zero-Trust &amp; Offline-First</span>
        </footer>
      </div>
    </div>
  );
}
