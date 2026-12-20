"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { verifiedApk } from "@/lib/verifiedApk";
import Link from "next/link";
import {
  AlertTriangle,
  Award,
  Check,
  Copy,
  Download,
  ExternalLink,
  FileCheck2,
  Fingerprint,
  HeartHandshake,
  Lock,
  RefreshCw,
  Share2,
  Shield,
  ShieldCheck,
  UserCheck,
  WifiOff,
} from "lucide-react";
import { FAJR_TIERS } from "./ui/FajrMotivationWidgets";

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

// Only offer files produced by the same-origin Android release job.
function isRelease(input: unknown): input is ReleaseManifest {
  if (!input || typeof input !== "object") return false;
  const data = input as Record<string, unknown>;
  const apk = /^fajr-[a-zA-Z0-9._+-]+\.apk$/;
  return ["file_name", "latest_file_name", "version_name", "size_mb", "min_android", "commit_short",
    "built_at_utc", "sha256"].every((key) => typeof data[key] === "string")
    && typeof data.size_bytes === "number" && Number.isSafeInteger(data.size_bytes)
    && data.size_bytes > 0 && data.size_bytes <= 150 * 1024 * 1024
    && typeof data.build_number === "number"
    && apk.test(String(data.file_name)) && apk.test(String(data.latest_file_name))
    && data.versioned_url === `/downloads/${data.file_name}`
    && data.download_url === `/downloads/${data.latest_file_name}`
    && /^[a-f0-9]{64}$/i.test(String(data.sha256))
    && Number.isFinite(Date.parse(String(data.built_at_utc)));
}

export default function DownloadClient() {
  const [release, setRelease] = useState<ReleaseManifest | null>(null);
  const [loading, setLoading] = useState(true);
  const [manifestMissing, setManifestMissing] = useState(false);
  const [manifestTick, setManifestTick] = useState(0);
  const [origin, setOrigin] = useState("https://fajr.nourxtech.com");
  const [copiedField, setCopiedField] = useState<string | null>(null);
  const [percent, setPercent] = useState<number | null>(null);
  const [downloadError, setDownloadError] = useState(false);
  const [readyUrl, setReadyUrl] = useState("");
  const transfer = useRef<AbortController | null>(null);

  async function prepareDownload() {
    if (!release || transfer.current) return;
    const controller = new AbortController();
    transfer.current = controller;
    setDownloadError(false);
    setPercent(0);
    try {
      const file = await verifiedApk(release, controller.signal, setPercent);
      if (!controller.signal.aborted) setReadyUrl(URL.createObjectURL(file));
    } catch {
      if (!controller.signal.aborted) setDownloadError(true);
      controller.abort();
    } finally {
      transfer.current = null;
      setPercent(null);
    }
  }

  useEffect(() => () => {
    if (readyUrl) URL.revokeObjectURL(readyUrl);
  }, [readyUrl]);

  const [copyError, setCopyError] = useState(false);
  const copyTimer = useRef<number | undefined>(undefined);


  useEffect(() => () => {
    window.clearTimeout(copyTimer.current);
    transfer.current?.abort();
  }, []);

  const retryManifest = useCallback(() => {
    setLoading(true);
    setManifestTick((n) => n + 1);
  }, []);

  useEffect(() => {
    let active = true;
    const currentOrigin =
      typeof window !== "undefined" ? window.location.origin : "https://fajr.nourxtech.com";

    const controller = new AbortController();
    const timeout = window.setTimeout(() => controller.abort(), 12000);
    fetch("/downloads/release.json", { cache: "no-store", signal: controller.signal, redirect: "error" })
      .then(async (res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        const data: unknown = await res.json();
        if (!isRelease(data)) {
          throw new Error("Invalid release manifest");
        }
        return data;
      })
      .then((data) => {
        if (!active) return;
        setOrigin(currentOrigin);
        setRelease(data);
        setManifestMissing(false);
      })
      .catch(() => {
        if (!active) return;
        setOrigin(currentOrigin);
        setRelease(null);
        setManifestMissing(true);
      })
      .finally(() => {
        window.clearTimeout(timeout);
        if (active) setLoading(false);
      });

    return () => {
      active = false;
      controller.abort();
      window.clearTimeout(timeout);
    };
  }, [manifestTick]);

  const hasRelease = Boolean(release && (release.versioned_url || release.download_url));
  const primaryFileName = release?.file_name || release?.latest_file_name || "fajr-latest.apk";
  const directApkPath = release?.download_url || "/downloads/fajr-latest.apk";
  const directApkFullUrl = `${origin}${directApkPath}`;
  const downloadPageUrl = () => `${window.location.origin}/`;

  async function copyText(key: string, value: string) {
    window.clearTimeout(copyTimer.current);
    setCopyError(false);
    try {
      await navigator.clipboard.writeText(value);
      setCopiedField(key);
      copyTimer.current = window.setTimeout(() => setCopiedField(null), 2200);
    } catch {
      setCopiedField(null);
      setCopyError(true);
      copyTimer.current = window.setTimeout(() => setCopyError(false), 4500);
    }
  }

  async function shareDownloadPage() {
    if (typeof navigator !== "undefined" && navigator.share) {
      try {
        await navigator.share({
          title: "تطبيق رجال الفجر — على الفجر منلتقي",
          text: `حمّل أحدث إصدار من تطبيق رجال الفجر (${release ? `v${release.version_name}` : "APK"}):`,
          url: downloadPageUrl(),
        });
        return;
      } catch (error) {
        if (error instanceof DOMException && error.name === "AbortError") return;
      }
    }
    await copyText("page", downloadPageUrl());
  }

  const formattedDate = release?.built_at_utc
    ? new Date(release.built_at_utc).toLocaleString("ar-JO", {
        dateStyle: "medium",
        timeStyle: "short",
      })
    : null;

  return (
    <div className="min-h-dvh overflow-x-clip bg-[var(--paper)] px-4 py-6 text-[var(--night)] sm:px-6 sm:py-12">
      <div className="mx-auto w-full max-w-5xl space-y-6 sm:space-y-8">
        {/* Architectural Dawn Courtyard Hero + Mobile Preview */}
        <header className="fajr-courtyard-hero relative overflow-hidden rounded-[24px] p-5 text-[var(--ivory)] shadow-2xl sm:rounded-[28px] sm:p-10">
          <div className="grid grid-cols-1 items-center gap-7 lg:grid-cols-12 lg:gap-8">
            {/* Right Copy Column (RTL) */}
            <div className="min-w-0 space-y-4 sm:space-y-5 lg:col-span-7">
              <div className="flex flex-wrap items-center gap-2.5 sm:gap-3">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src="/brand/lockup-light.png"
                  alt="رجال الفجر"
                  className="h-10 w-auto object-contain sm:h-12"
                />
                {release && (
                  <span className="fajr-pill fajr-pill-present tabular-nums !px-3 !py-1 !text-[11px]">
                    v{release.version_name} · #{release.build_number}
                  </span>
                )}
              </div>

              <div className="inline-flex items-center gap-2 text-xs font-bold leading-5 text-[var(--amber)]">
                <ShieldCheck className="h-4 w-4 shrink-0" />
                <span>تطبيق رجال الفجر لأجهزة أندرويد وهواوي</span>
              </div>

              <h1 className="font-display text-3xl leading-[1.35] text-[var(--ivory)] sm:text-5xl">
                على الفجر <span className="text-[var(--amber)]">منلتقي.</span>
              </h1>
              <p className="max-w-lg text-sm leading-7 text-[var(--ivory)]/88 sm:text-base">
                جهّز حسابك وحمّل مواقيت مسجدك مرة واحدة وأنت متصل. عند الفجر، تحقّق من حضورك{" "}
                <strong className="text-[var(--amber)]">دون إنترنت</strong>{" "}
                واحفظه على هاتفك. تُحدَّث نقاطك بعد المزامنة واعتماد الحضور.
              </p>

              {/* Primary Amber CTA + Share */}
              <div className="flex flex-col gap-3 pt-1 sm:flex-row sm:items-center">
                {loading ? (
                  <button
                    type="button"
                    disabled
                    aria-busy="true"
                    className="inline-flex min-h-12 w-full flex-1 items-center justify-center gap-2.5 rounded-[14px] bg-[var(--amber)]/70 px-5 py-3.5 text-center text-sm font-bold text-[var(--night)] sm:px-6 sm:py-4 sm:text-base"
                  >
                    <RefreshCw className="h-5 w-5 shrink-0 animate-spin" />
                    <span>جارٍ التحقق من توفر الإصدار...</span>
                  </button>
                ) : hasRelease ? (
                  readyUrl ? (
                    <a href={readyUrl} download={primaryFileName} className="fajr-press inline-flex min-h-12 w-full flex-1 items-center justify-center gap-2.5 rounded-[14px] bg-[var(--amber)] px-5 py-3.5 text-center text-sm font-bold text-[var(--night)] shadow-lg hover:brightness-105 sm:px-6 sm:py-4 sm:text-base">
                      <Check className="h-5 w-5 shrink-0" />
                      حفظ الملف بعد التحقق (APK)
                    </a>
                  ) : (
                    <button type="button" onClick={prepareDownload} disabled={percent !== null}
                      className="fajr-press inline-flex min-h-12 w-full flex-1 items-center justify-center gap-2.5 rounded-[14px] bg-[var(--amber)] px-5 py-3.5 text-center text-sm font-bold text-[var(--night)] shadow-lg hover:brightness-105 sm:px-6 sm:py-4 sm:text-base">
                      <Download className="h-5 w-5 shrink-0" />
                      {percent === null ? `تحميل التطبيق الآن (APK) · ${release?.size_mb}`
                        : percent === 100 ? "جارٍ التحقق من الملف…" : `جارٍ التنزيل · ${percent}%`}
                    </button>
                  )
                ) : (
                  <div className="flex w-full flex-1 flex-col gap-2 sm:flex-row">
                    <button
                      type="button"
                      disabled
                      aria-disabled="true"
                      className="inline-flex min-h-12 flex-1 cursor-not-allowed items-center justify-center gap-2 rounded-[14px] border border-[var(--ivory)]/20 bg-[var(--slate)] px-5 py-3.5 text-center text-sm font-bold text-[var(--ivory)]/75 sm:px-6 sm:py-4 sm:text-base"
                    >
                      <AlertTriangle className="h-5 w-5 shrink-0 text-[var(--amber)]" />
                      <span>التنزيل غير متاح حالياً</span>
                    </button>
                    <button
                      type="button"
                      onClick={retryManifest}
                      className="fajr-press inline-flex min-h-12 items-center justify-center gap-2 rounded-[14px] bg-[var(--amber)] px-4 py-3 text-sm font-bold text-[var(--night)] hover:brightness-105"
                    >
                      <RefreshCw className="h-4 w-4 shrink-0" />
                      <span>إعادة التحقق</span>
                    </button>
                  </div>
                )}

                <button
                  type="button"
                  onClick={shareDownloadPage}
                  className="fajr-press inline-flex min-h-12 w-full items-center justify-center gap-2 rounded-[14px] border border-[var(--ivory)]/20 bg-[var(--slate)]/95 px-5 py-3.5 text-sm font-bold text-[var(--ivory)] hover:bg-[var(--slate)] sm:w-auto sm:py-4"
                >
                  {copiedField === "page" ? (
                    <>
                      <Check className="h-4 w-4 shrink-0 text-[var(--present)]" />
                      <span>تم نسخ الرابط</span>
                    </>
                  ) : (
                    <>
                      <Share2 className="h-4 w-4 shrink-0 text-[var(--amber)]" />
                      <span>مشاركة رابط التطبيق</span>
                    </>
                  )}
                </button>
              </div>

              <div role="status" aria-live="polite">
                {downloadError && (
                  <p className="text-sm text-[var(--ivory)]">تعذّر تنزيل الملف والتحقق منه. أعد المحاولة أو استخدم رابط التحميل المباشر أدناه.</p>
                )}
                {readyUrl && <p className="text-sm">تطابقت بصمة الملف. اضغط «حفظ الملف» ثم افتحه من التنزيلات.</p>}
                {copyError && (
                  <span className="fixed inset-x-4 bottom-5 z-50 mx-auto block max-w-sm rounded-2xl bg-[var(--night)] p-4 text-center text-sm text-[var(--ivory)] shadow-xl">
                    تعذّر النسخ التلقائي. يمكنك تحديد النص ونسخه يدويًا.
                  </span>
                )}
                {copiedField && <span className="sr-only">تم النسخ</span>}
              </div>

              {/* Release Metrics Strip */}
              <div className="grid grid-cols-2 gap-2.5 pt-1 sm:grid-cols-4 sm:gap-3">
                <div className="min-w-0 rounded-[16px] border border-[var(--ivory)]/12 bg-[var(--night)]/82 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">الإصدار</div>
                  <div className="tabular-nums font-display mt-0.5 truncate text-sm text-[var(--ivory)]">
                    {loading ? "—" : release ? `v${release.version_name}` : "غير متاح"}
                  </div>
                </div>
                <div className="min-w-0 rounded-[16px] border border-[var(--ivory)]/12 bg-[var(--night)]/82 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">حجم الملف</div>
                  <div className="tabular-nums font-display mt-0.5 truncate text-sm text-[var(--amber)]">
                    {loading ? "—" : release?.size_mb || "غير متاح"}
                  </div>
                </div>
                <div className="min-w-0 rounded-[16px] border border-[var(--ivory)]/12 bg-[var(--night)]/82 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">التوافق</div>
                  <div className="mt-0.5 text-xs font-bold text-[var(--ivory)]" dir="ltr">
                    {release?.min_android || "Android 7.0+"}
                  </div>
                </div>
                <div className="min-w-0 rounded-[16px] border border-[var(--ivory)]/12 bg-[var(--night)]/82 p-3">
                  <div className="text-[11px] text-[var(--muted-dark)]">آخر بناء</div>
                  <div className="mt-0.5 text-xs font-bold text-[var(--present)]">
                    {loading ? "—" : formattedDate || (manifestMissing ? "غير متاح" : "متاح الآن")}
                  </div>
                </div>
              </div>
            </div>

            <div className="flex justify-center lg:col-span-5" aria-hidden="true">
              <div className="fajr-phone-preview flex w-full max-w-[266px] flex-col items-center rounded-[34px] border-[5px] border-[var(--slate)] px-4 py-5 text-[var(--ivory)] shadow-2xl">
                <div className="flex w-full items-center justify-between text-[11px] font-bold">
                  <span className="rounded-full bg-[var(--night)]/90 px-3 py-1.5 text-[var(--amber)]">٩ أيام</span>
                  <span className="rounded-full bg-[var(--night)]/90 px-3 py-1.5">مسجد النور</span>
                </div>
                <div className="fajr-preview-dial my-9 aspect-square w-full rounded-full p-1.5">
                  <div className="flex h-full flex-col items-center justify-center rounded-full bg-[var(--night)]/95 text-[var(--amber)]">
                    <div className="text-2xl font-bold tabular-nums" dir="ltr">24:59</div>
                    <div className="text-[10px]">الوقت المتبقي للتسجيل</div>
                    <div className="my-2 flex size-[78px] flex-col items-center justify-center gap-1 rounded-full bg-[var(--amber)] text-[11px] font-bold text-[var(--night)]">
                      <UserCheck size={24} /> تحقّق الآن
                    </div>
                    <div className="text-[10px]">الإقامة 05:12</div>
                  </div>
                </div>
                <p className="text-xs">يعمل بدون إنترنت داخل المسجد</p>
                <div className="mt-4 flex w-full gap-2 text-center text-[11px] font-bold">
                  <span className="flex-1 rounded-full bg-[var(--slate)] py-2.5">رمز QR</span>
                  <span className="flex-1 rounded-full bg-[var(--slate)] py-2.5">سجّل لصديق</span>
                </div>
              </div>
            </div>
          </div>
        </header>

        {/* Direct Link & SHA-256 Verification (Zero-Overflow Responsive Grid) */}
        <section className="space-y-4 rounded-[24px] bg-[var(--ivory)] p-5 sm:p-6">
          <div className="flex flex-col items-start justify-between gap-2 sm:flex-row sm:flex-wrap sm:items-center">
            <h2 className="font-display flex items-center gap-2 text-base text-[var(--night)] sm:text-lg">
              <FileCheck2 className="h-5 w-5 shrink-0 text-[var(--accent-light)]" />
              <span>رابط التنزيل وبصمة الملف</span>
            </h2>
            {release?.versioned_url && (
              <a
                href={release.versioned_url}
                download={release.file_name}
                className="inline-flex min-h-11 max-w-full items-center gap-1.5 rounded-[12px] px-2 text-xs font-bold text-[var(--accent-light)] underline underline-offset-4 hover:opacity-80"
              >
                <span className="break-all">تحميل مباشر <bdi>{release.file_name}</bdi></span>
                <ExternalLink className="h-3.5 w-3.5 shrink-0" />
              </a>
            )}
          </div>

          <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
            <div className="min-w-0 rounded-[18px] bg-[var(--paper)] p-4">
              <div className="mb-2.5 flex flex-col items-start justify-between gap-2 sm:flex-row sm:items-center">
                <span className="text-xs font-bold text-[var(--dusk)]">
                  رابط أحدث إصدار
                </span>
                <button
                  type="button"
                  disabled={!hasRelease}
                  onClick={() => copyText("apk", directApkFullUrl)}
                  className="fajr-press inline-flex min-h-11 shrink-0 items-center justify-center gap-1.5 rounded-[12px] bg-[var(--night)] px-4 py-2 text-xs font-bold text-[var(--amber)]"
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
                className="block w-full break-all rounded-[12px] bg-[var(--ivory)] px-3 py-2.5 font-mono text-xs font-semibold text-[var(--night)]"
              >
                {hasRelease ? directApkFullUrl : "—"}
              </code>
            </div>

            {release?.sha256 ? (
              <div className="min-w-0 rounded-[18px] bg-[var(--paper)] p-4">
                <div className="mb-2.5 flex flex-col items-start justify-between gap-2 sm:flex-row sm:items-center">
                  <span className="text-xs font-bold text-[var(--dusk)]">
                    بصمة SHA-256 (Commit {release.commit_short}):
                  </span>
                  <button
                    type="button"
                    onClick={() => copyText("sha", release.sha256)}
                    className="fajr-press inline-flex min-h-11 shrink-0 items-center justify-center gap-1.5 rounded-[12px] bg-[var(--sand-panel)] px-4 py-2 text-xs font-bold text-[var(--night)]"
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
                  className="block w-full break-all rounded-[12px] bg-[var(--ivory)] px-3 py-2.5 font-mono text-[11px] leading-5 text-[var(--dusk)]"
                >
                  {release.sha256}
                </code>
              </div>
            ) : (
              manifestMissing &&
              !loading && (
                <div
                  role="alert"
                  className="flex min-w-0 items-center gap-2 rounded-[18px] bg-[var(--action-needed)] p-4 text-xs font-bold text-[var(--night)]"
                >
                  <AlertTriangle className="h-4 w-4 shrink-0" />
                  <span>
                    تعذّر التحقق من ملف التطبيق. أعد المحاولة بعد قليل.
                  </span>
                </div>
              )
            )}
          </div>
        </section>

        {/* Ethical Motivation System Showcase (5 Dawn Tiers) */}
        <section className="fajr-lantern-banner overflow-hidden rounded-[24px] p-5 text-[var(--ivory)] sm:p-8">
          <div className="mb-5 flex flex-col items-start justify-between gap-3 sm:flex-row sm:flex-wrap sm:items-end">
            <div className="min-w-0">
              <div className="text-xs font-bold text-[var(--amber)]">
                متابعة التقدّم
              </div>
              <h2 className="font-display mt-1 text-xl leading-snug text-[var(--ivory)] sm:text-2xl">
                مراتب الفجر الخمس — بدون إحراج أو كسر للعزيمة
              </h2>
            </div>
            <span className="fajr-pill fajr-pill-present !whitespace-normal !leading-5">
              <HeartHandshake className="h-3.5 w-3.5 shrink-0" />
              <span>+2 نقاط رفيق عند مساعدة صديق بلا هاتف</span>
            </span>
          </div>

          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-5">
            {FAJR_TIERS.map((tier, idx) => (
              <div
                key={tier.id}
                className="min-w-0 rounded-[18px] border border-[var(--ivory)]/14 bg-[var(--night)]/86 p-4 backdrop-blur-xs"
              >
                <div className="flex items-center justify-between gap-2">
                  <span className="tabular-nums rounded-full bg-[var(--slate)] px-2.5 py-0.5 text-[11px] font-bold text-[var(--amber)]">
                    {tier.maxDays ? `${tier.minDays}–${tier.maxDays} يوماً` : `${tier.minDays}+ يوماً`}
                  </span>
                  <Award
                    className={`h-4 w-4 shrink-0 ${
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

        {/* 3-Step Installation & Account Creation Guide */}
        <section className="space-y-4">
          <div className="text-xs font-bold text-[var(--accent-light)]">
            التثبيت وإنشاء الحساب خلال دقيقة واحدة
          </div>
          <h2 className="font-display text-xl text-[var(--night)] sm:text-2xl">
            خطوات البدء من هاتفك مباشرةً
          </h2>
          <ol className="grid grid-cols-1 gap-4 sm:grid-cols-3">
            <li className="fajr-card-lift min-w-0 rounded-[24px] bg-[var(--sand-panel)] p-5 sm:p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ١
              </div>
              <div className="font-display text-base text-[var(--night)]">
                تنزيل وتثبيت التطبيق
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                اضغط زر «تحميل التطبيق الآن» وثبّت ملف{" "}
                <span dir="ltr" className="font-mono font-bold text-[var(--night)]">
                  {primaryFileName}
                </span>{" "}
                بعد التحقق من الملف وحفظه. إذا ظهرت رسالة «التطبيق ليس مثبتًا»، تأكّد من المساحة المتاحة وافتح الملف الجديد من التنزيلات.
              </p>
            </li>
            <li className="fajr-card-lift min-w-0 rounded-[24px] bg-[var(--sand-panel)] p-5 sm:p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ٢
              </div>
              <div className="font-display text-base text-[var(--night)]">
                إنشاء حساب بوجه فريد موثّق
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                افتح «إنشاء حساب جديد» واختر مسجدك؛ يُوثَّق وجهك كبصمة رياضية
                مشفّرة فريدة، وللقُصَّر يُشترط حضور وجه ولي الأمر لمنع الحسابات العشوائية.
              </p>
            </li>
            <li className="fajr-card-lift min-w-0 rounded-[24px] bg-[var(--sand-panel)] p-5 sm:p-6">
              <div className="mb-3 flex h-9 w-9 items-center justify-center rounded-full bg-[var(--night)] font-display text-sm text-[var(--amber)]">
                ٣
              </div>
              <div className="font-display text-base text-[var(--night)]">
                احفظ حضورك في المسجد
              </div>
              <p className="mt-2 text-xs leading-6 text-[var(--dusk)]">
                اضغط «تحقّق الآن» واتبع تعليمات الوجه. عند ظهور «حُفظ حضورك على الهاتف» يمكنك إغلاق التطبيق. افتحه عند عودة الاتصال لمتابعة الاعتماد.
              </p>
            </li>
          </ol>
        </section>

        {/* Privacy, Guardian Verification & Trust Highlights */}
        <section className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
          <div className="flex min-w-0 items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <WifiOff className="mt-0.5 h-5 w-5 shrink-0 text-[var(--emerald)]" />
            <div className="min-w-0">
              <div className="font-display text-sm text-[var(--night)]">
                تسجيل دون إنترنت
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                يتحقق الهاتف من القرب بالبلوتوث أو رمز QR أو الموقع.
              </p>
            </div>
          </div>
          <div className="flex min-w-0 items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <Fingerprint className="mt-0.5 h-5 w-5 shrink-0 text-[var(--accent-light)]" />
            <div className="min-w-0">
              <div className="font-display text-sm text-[var(--night)]">
                بصمة وجه مشفّرة فريدة
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                متجه رياضي مشفّر بـ AES-256-GCM لكل حساب كمعرّف فريد دون حفظ أي صورة خام.
              </p>
            </div>
          </div>
          <div className="flex min-w-0 items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <UserCheck className="mt-0.5 h-5 w-5 shrink-0 text-[var(--night)]" />
            <div className="min-w-0">
              <div className="font-display text-sm text-[var(--night)]">
                توثيق ولي الأمر للقُصَّر
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                إنشاء حسابات الأطفال والناشئة يتطلب التحقق الحي من وجه ولي الأمر لمنع التلاعب.
              </p>
            </div>
          </div>
          <div className="flex min-w-0 items-start gap-3.5 rounded-[22px] bg-[var(--ivory)] p-5">
            <Shield className="mt-0.5 h-5 w-5 shrink-0 text-[var(--emerald)]" />
            <div className="min-w-0">
              <div className="font-display text-sm text-[var(--night)]">
                نسخة موقّعة رقمياً
              </div>
              <p className="mt-1 text-xs leading-5 text-[var(--dusk)]">
                نسخة Release موقّعة بمفتاح ثابت تتيح التحديث السلس فوق النسخة السابقة.
              </p>
            </div>
          </div>
        </section>

        {/* Public Footer — ZERO links or references to any internal admin interface */}
        <footer className="flex flex-col items-start justify-between gap-3 border-t border-[var(--border)] pt-5 text-xs text-[var(--dusk)] sm:flex-row sm:items-center">
          <div className="flex flex-wrap items-center gap-3">
            <Link
              href="/privacy/"
              className="inline-flex min-h-11 items-center rounded-[12px] px-2 font-bold text-[var(--night)] underline underline-offset-4 hover:opacity-80"
            >
              سياسة الخصوصية وحماية القُصَّر
            </Link>
            <a
              href="/brand/CREDITS.md"
              className="inline-flex min-h-11 items-center rounded-[12px] px-2 underline underline-offset-4 hover:opacity-80"
            >
              صور المساجد: ويكيميديا كومنز (CC BY / BY-SA)
            </a>
          </div>
          <span className="flex items-center gap-1.5 py-2">
            <Lock className="h-3.5 w-3.5 shrink-0 text-[var(--accent-light)]" />
            <span>رجال الفجر · على الفجر منلتقي</span>
          </span>
        </footer>
      </div>
    </div>
  );
}
