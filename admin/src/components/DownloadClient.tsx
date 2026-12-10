"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import {
  Award,
  Check,
  Copy,
  Download,
  ExternalLink,
  FileCheck2,
  Fingerprint,
  HeartHandshake,
  Lock,
  Share2,
  Shield,
  ShieldCheck,
  WifiOff,
} from "lucide-react";
import { DawnProgressRing, FAJR_TIERS } from "./ui/FajrMotivationWidgets";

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
  const [downloadTapped, setDownloadTapped] = useState(false);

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
      // Clipboard blocked on restricted context
    }
  }

  async function shareDownloadPage() {
    if (typeof navigator !== "undefined" && navigator.share) {
      try {
        await navigator.share({
          title: "تحميل تطبيق رجال الفجر — على الفجر منلتقي",
          text: `حمّل أحدث نسخة Release من تطبيق رجال الفجر (${release ? `v${release.version_name}` : "APK"}):`,
          url: downloadPageUrl,
        });
        return;
      } catch {
        // Fall through to copy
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
    <div className="min-h-screen bg-[var(--paper)] px-4 py-8 text-[var(--night)] sm:px-6 sm:py-12">
      <div className="mx-auto max-w-5xl space-y-8">
        {/* Architectural Dawn Courtyard Hero + Mobile Preview */}
        <header className="fajr-courtyard-hero relative overflow-hidden rounded-[28px] p-7 text-[var(--ivory)] shadow-2xl sm:p-10">
          <div className="grid grid-cols-1 items-center gap-8 lg:grid-cols-12">
            {/* Right Copy Column (RTL) */}
            <div className="space-y-5 lg:col-span-7">
              <div className="flex flex-wrap items-center gap-3">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src="/brand/lockup-light.png"
                  alt="رجال الفجر"
                  className="h-11 w-auto object-contain sm:h-12"
                />
                {release && (
                  <span className="fajr-pill fajr-pill-present tabular-nums">
                    v{release.version_name} · Build #{release.build_number}
                  </span>
                )}
              </div>

              <div className="inline-flex items-center gap-2 text-xs font-bold text-[var(--amber)]">
                <ShieldCheck className="h-4 w-4" />
                نسخة Release موقّعة رقمياً · أندرويد وهواوي · 100% أوفلاين
              </div>

              <h1 className="font-display text-3xl leading-[1.35] text-[var(--ivory)] sm:text-5xl">
                على الفجر <span className="text-[var(--amber)]">منلتقي.</span>
              </h1>
              <p className="max-w-lg text-sm leading-7 text-[var(--muted-dark)] sm:text-base">
                تطبيق حضور الفجر اللامركزي للمساجد والطلاب — مصمّم ليجعل المواظبة
                رفقة وعادة محبّبة، يعمل داخل المسجد{" "}
                <strong className="text-[var(--ivory)]">بدون إنترنت نهائياً</strong>{" "}
                ويحترم خصوصية الأبناء دون حفظ أي صور للوجوه.
              </p>

              {/* Primary Amber CTA + Share */}
              <div className="flex flex-col gap-3 pt-2 sm:flex-row sm:items-center">
                <a
                  href={directApkPath}
                  download={release?.latest_file_name || "fajr-latest.apk"}
                  onClick={() => {
                    setDownloadTapped(true);
                    setTimeout(() => setDownloadTapped(false), 3500);
                  }}
                  className="fajr-press inline-flex min-h-12 flex-1 items-center justify-center gap-2.5 rounded-[14px] bg-[var(--amber)] px-6 py-4 text-base font-bold text-[var(--night)] shadow-lg hover:brightness-105"
                >
                  {downloadTapped ? (
                    <>
                      <Check className="h-5 w-5" />
                      <span>بدأ التحميل الآن...</span>
                    </>
                  ) : (
                    <>
                      <Download className="h-5 w-5" />
                      <span>
                        تحميل التطبيق الآن (APK)
                        {release?.size_mb ? ` · ${release.size_mb}` : ""}
                      </span>
                    </>
                  )}
                </a>

                <button
                  type="button"
                  onClick={shareDownloadPage}
                  className="fajr-press inline-flex min-h-12 items-center justify-center gap-2 rounded-[14px] border border-[var(--ivory)]/20 bg-[var(--slate)]/90 px-5 py-4 text-sm font-bold text-[var(--ivory)] hover:bg-[var(--slate)]"
                >
                  {copiedField === "page" ? (
                    <>
                      <Check className="h-4 w-4 text-[var(--present)]" />
                      <span>تم نسخ رابط الصفحة</span>
                    </>
                  ) : (
                    <>
                      <Share2 className="h-4 w-4 text-[var(--amber)]" />
                      <span>مشاركة لمجموعة المسجد</span>
                    </>
                  )}
                </button>
              </div>

              {/* Release Metrics Strip */}
              <div className="grid grid-cols-2 gap-3 pt-2 sm:grid-cols-4">
                <div className="rounded-[16px] border border-[var(--ivory)]/10 bg-[var(--night)]/75 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">الإصدار</div>
                  <div className="tabular-nums font-display mt-0.5 text-sm text-[var(--ivory)]">
                    {loading ? "—" : release ? `v${release.version_name}` : "Release"}
                  </div>
                </div>
                <div className="rounded-[16px] border border-[var(--ivory)]/10 bg-[var(--night)]/75 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">حجم الملف</div>
                  <div className="tabular-nums font-display mt-0.5 text-sm text-[var(--amber)]">
                    {loading ? "—" : release?.size_mb || "APK"}
                  </div>
                </div>
                <div className="rounded-[16px] border border-[var(--ivory)]/10 bg-[var(--night)]/75 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">التوافق</div>
                  <div className="mt-0.5 text-xs font-bold text-[var(--ivory)]">
                    {release?.min_android || "Android 7.0+"}
                  </div>
                </div>
                <div className="rounded-[16px] border border-[var(--ivory)]/10 bg-[var(--night)]/75 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">آخر بناء</div>
                  <div className="mt-0.5 text-xs font-bold text-[var(--present)]">
                    {loading ? "—" : formattedDate || "متاح الآن"}
                  </div>
                </div>
              </div>
            </div>

            {/* Live Branded Phone Preview Showcase (Left Column in RTL) */}
            <div className="flex justify-center lg:col-span-5">
              <div className="relative w-[276px] overflow-hidden rounded-[36px] border-[5px] border-[var(--slate)] bg-[var(--night)] shadow-2xl">
                <div
                  className="relative p-5 text-[var(--ivory)]"
                  style={{
                    backgroundImage:
                      "linear-gradient(to bottom, rgba(21,36,47,0.92) 0%, rgba(21,36,47,0.75) 55%, rgba(21,36,47,0.95) 100%), url('/brand/mobile-fajr-sanctuary.jpg')",
                    backgroundSize: "cover",
                    backgroundPosition: "center",
                  }}
                >
                  <div className="mb-4 flex items-center justify-between">
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    <img
                      src="/brand/lockup-light.png"
                      alt="رجال الفجر"
                      className="h-6 w-auto object-contain"
                    />
                    <span className="fajr-pill fajr-pill-present !px-2.5 !py-0.5 !text-[10px]">
                      تم التسجيل
                    </span>
                  </div>

                  <div className="font-display text-xl text-[var(--ivory)]">
                    صباح الخير
                  </div>
                  <p className="mt-0.5 text-[11px] text-[var(--muted-dark)]">
                    أكمل حلقة الفجر اليوم وارتقِ لمرتبة نجم الفجر
                  </p>

                  {/* Dawn Commitment Ring Preview */}
                  <div className="my-4 flex items-center justify-between rounded-[20px] bg-[var(--slate)]/90 p-3.5">
                    <div>
                      <div className="text-[10px] font-bold text-[var(--amber)]">
                        مرتبة رفيق الفجر
                      </div>
                      <div className="font-display mt-0.5 text-base text-[var(--ivory)]">
                        11 يوماً متواصلاً
                      </div>
                      <div className="mt-1 flex gap-1">
                        {[true, true, true, true, true, false, false].map((done, idx) => (
                          <span
                            key={idx}
                            className={`h-2 w-4 rounded-full ${
                              done ? "bg-[var(--present)]" : "bg-[var(--ivory)]/20"
                            }`}
                          />
                        ))}
                      </div>
                    </div>
                    <DawnProgressRing
                      progress={0.78}
                      size={64}
                      strokeWidth={6}
                      label="78%"
                    />
                  </div>

                  <div className="rounded-[18px] bg-[var(--slate)]/90 p-3.5 text-center">
                    <div className="text-xs font-bold text-[var(--ivory)]">
                      جاهز لتسجيل حضورك؟
                    </div>
                    <div className="mt-2.5 rounded-[12px] bg-[var(--amber)] py-2.5 text-xs font-bold text-[var(--night)]">
                      سجّل حضور الفجر
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </header>

        {/* Direct Link & SHA-256 Verification */}
        <section className="space-y-4 rounded-[24px] bg-[var(--ivory)] p-6">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="font-display flex items-center gap-2 text-lg text-[var(--night)]">
              <FileCheck2 className="h-5 w-5 text-[var(--accent-light)]" />
              الرابط المباشر والتحقق التشفيري من الملف
            </h2>
            {release?.versioned_url && (
              <a
                href={release.versioned_url}
                download={release.file_name}
                className="inline-flex items-center gap-1 text-xs font-bold text-[var(--accent-light)] underline underline-offset-4 hover:opacity-80"
              >
                <span>تحميل النسخة المرقّمة ({release.file_name})</span>
                <ExternalLink className="h-3.5 w-3.5" />
              </a>
            )}
          </div>

          <div className="grid gap-3 md:grid-cols-2">
            <div className="rounded-[18px] bg-[var(--paper)] p-4">
              <div className="mb-2 flex items-center justify-between gap-2">
                <span className="text-xs font-bold text-[var(--dusk)]">
                  الرابط المباشر الدائم (يتحدث تلقائياً مع كل إصدار):
                </span>
                <button
                  type="button"
                  onClick={() => copyText("apk", directApkFullUrl)}
                  className="fajr-press inline-flex items-center gap-1 rounded-[10px] bg-[var(--night)] px-3 py-1.5 text-xs font-bold text-[var(--amber)]"
                >
                  {copiedField === "apk" ? (
                    <>
                      <Check className="h-3.5 w-3.5 text-[var(--present)]" />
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
                className="block overflow-x-auto rounded-[12px] bg-[var(--ivory)] px-3 py-2.5 text-xs font-semibold text-[var(--night)]"
              >
                {directApkFullUrl}
              </code>
            </div>

            {release?.sha256 ? (
              <div className="rounded-[18px] bg-[var(--paper)] p-4">
                <div className="mb-2 flex items-center justify-between gap-2">
                  <span className="text-xs font-bold text-[var(--dusk)]">
                    بصمة SHA-256 (Commit {release.commit_short}):
                  </span>
                  <button
                    type="button"
                    onClick={() => copyText("sha", release.sha256)}
                    className="fajr-press inline-flex items-center gap-1 rounded-[10px] bg-[var(--sand-panel)] px-3 py-1.5 text-xs font-bold text-[var(--night)]"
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
                  className="block break-all rounded-[12px] bg-[var(--ivory)] px-3 py-2.5 font-mono text-[11px] text-[var(--dusk)]"
                >
                  {release.sha256}
                </code>
              </div>
            ) : (
              manifestMissing &&
              !loading && (
                <div className="flex items-center rounded-[18px] bg-[var(--amber)]/35 p-4 text-xs font-bold text-[var(--night)]">
                  جارٍ تحديث بيانات الإصدار من خادم البناء التلقائي؛ زر التحميل المباشر متاح أعلاه.
                </div>
              )
            )}
          </div>
        </section>

        {/* Ethical Motivation System Showcase (5 Dawn Tiers) */}
        <section className="fajr-lantern-banner overflow-hidden rounded-[24px] p-6 text-[var(--ivory)] sm:p-8">
          <div className="mb-5 flex flex-wrap items-end justify-between gap-3">
            <div>
              <div className="text-xs font-bold text-[var(--amber)]">
                بنيان التحفيز الأخلاقي للنشء (7–18 سنة)
              </div>
              <h2 className="font-display mt-1 text-2xl text-[var(--ivory)]">
                مراتب الفجر الخمس — بدون إحراج أو كسر للعزيمة
              </h2>
            </div>
            <span className="fajr-pill fajr-pill-present">
              <HeartHandshake className="h-3.5 w-3.5" />
              +2 نقاط رفيق عند مساعدة صديق بلا هاتف
            </span>
          </div>

          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
            {FAJR_TIERS.map((tier, idx) => (
              <div
                key={tier.id}
                className="rounded-[18px] border border-[var(--ivory)]/12 bg-[var(--night)]/82 p-4 backdrop-blur-xs"
              >
                <div className="flex items-center justify-between">
                  <span className="tabular-nums rounded-full bg-[var(--slate)] px-2.5 py-0.5 text-[11px] font-bold text-[var(--amber)]">
                    {tier.maxDays ? `${tier.minDays}–${tier.maxDays} يوماً` : `${tier.minDays}+ يوماً`}
                  </span>
                  <Award
                    className={`h-4 w-4 ${
                      idx >= 3 ? "text-[var(--amber)]" : "text-[var(--present)]"
                    }`}
                  />
                </div>
                <div className="font-display mt-2.5 text-base text-[var(--ivory)]">
                  {tier.titleAr}
                </div>
                <p className="mt-1 text-xs leading-5 text-[var(--muted-dark)]">
                  {tier.tagline}
                </p>
              </div>
            ))}
          </div>
        </section>

        {/* 3-Step Installation Guide */}
        <section className="space-y-4">
          <div className="text-xs font-bold text-[var(--accent-light)]">
            التثبيت خلال دقيقة واحدة
          </div>
          <h2 className="font-display text-2xl text-[var(--night)]">
            خطوات التثبيت على أندرويد وهواوي
          </h2>
          <ol className="grid gap-4 sm:grid-cols-3">
            <li className="fajr-card-lift rounded-[24px] bg-[var(--sand-panel)] p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ١
              </div>
              <div className="font-display text-base text-[var(--night)]">
                تنزيل ملف APK
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                اضغط زر «تحميل التطبيق الآن» وانتظر اكتمال ملف{" "}
                <span dir="ltr" className="font-mono font-bold text-[var(--night)]">
                  fajr-latest.apk
                </span>{" "}
                في إشعارات الهاتف.
              </p>
            </li>
            <li className="fajr-card-lift rounded-[24px] bg-[var(--sand-panel)] p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ٢
              </div>
              <div className="font-display text-base text-[var(--night)]">
                السماح بالتثبيت مرة واحدة
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                افتح الملف؛ إن ظهر تنبيه «التثبيت من هذا المصدر» فعّله للمتصفح مرة
                واحدة ثم اضغط <strong className="text-[var(--night)]">تثبيت</strong>.
              </p>
            </li>
            <li className="fajr-card-lift rounded-[24px] bg-[var(--sand-panel)] p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ٣
              </div>
              <div className="font-display text-base text-[var(--night)]">
                دخول بالمنزل ثم أوفلاين بالمسجد
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                سجّل الدخول مرة واحدة بكودك ورمز PIN، وبعدها يعمل التطبيق داخل
                المسجد 100% بدون إنترنت مع مزامنة تلقائية لاحقاً.
              </p>
            </li>
          </ol>
        </section>

        {/* Privacy & Trust Highlights */}
        <section className="grid gap-4 sm:grid-cols-3">
          <div className="flex items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <WifiOff className="mt-0.5 h-5 w-5 shrink-0 text-[var(--emerald)]" />
            <div>
              <div className="font-display text-sm text-[var(--night)]">
                100% أوفلاين في المسجد
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                تحقق متبادل عبر البلوتوث وQR وساعة الهاتف المحمية مع طابور مزامنة فوري.
              </p>
            </div>
          </div>
          <div className="flex items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <Fingerprint className="mt-0.5 h-5 w-5 shrink-0 text-[var(--accent-light)]" />
            <div>
              <div className="font-display text-sm text-[var(--night)]">
                صفر تخزين لصور الوجوه
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                معالجة لحظية في الذاكرة فقط، ومسار شهود خاص لأطفال الابتدائي بلا بصمة سحابية.
              </p>
            </div>
          </div>
          <div className="flex items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <Shield className="mt-0.5 h-5 w-5 shrink-0 text-[var(--night)]" />
            <div>
              <div className="font-display text-sm text-[var(--night)]">
                تحديثات سلسة بدرع حماية
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                نسخة Release موقّعة بمفتاح ثابت تتيح التحديث فوق النسخة السابقة دون فقدان البيانات.
              </p>
            </div>
          </div>
        </section>

        {/* Footer */}
        <footer className="flex flex-wrap items-center justify-between gap-4 border-t border-[var(--border)] pt-5 text-xs text-[var(--dusk)]">
          <div className="flex flex-wrap items-center gap-4">
            <Link
              href="/"
              className="font-bold text-[var(--night)] underline underline-offset-4 hover:opacity-80"
            >
              لوحة التحكم الإدارية
            </Link>
            <Link
              href="/privacy/"
              className="font-bold text-[var(--night)] underline underline-offset-4 hover:opacity-80"
            >
              سياسة الخصوصية وحماية القُصَّر
            </Link>
          </div>
          <span className="flex items-center gap-1.5">
            <Lock className="h-3.5 w-3.5 text-[var(--accent-light)]" />
            رجال الفجر · على الفجر منلتقي
          </span>
        </footer>
      </div>
    </div>
  );
}
