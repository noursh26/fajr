"use client";

import { useState } from "react";
import { useDialog } from "./admin/ui";
import { ShieldAlert, X, Sparkles, Lock } from "lucide-react";
import { fajrApi, UserItem } from "@/lib/api";

interface Props {
  token: string;
  user: UserItem;
  onClose: () => void;
  onUpdated: (hash: string) => void;
}

export default function TrustOverrideModal({
  token,
  user,
  onClose,
  onUpdated,
}: Props) {
  const dialog = useDialog(onClose);
  const [trustScore, setTrustScore] = useState<number>(
    Math.round(user.effective_trust_score * 100)
  );
  const [isAbsolute, setIsAbsolute] = useState<boolean>(
    user.is_absolute_trusted
  );
  const [clearSlash, setClearSlash] = useState<boolean>(false);
  const [reason, setReason] = useState<string>(user.trust_override_reason || "");
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (reason.trim().length < 3) {
      setError("يرجى كتابة سبب واضح للتعديل ليُوثَّق في سلسلة التدقيق الكمّية.");
      return;
    }

    setSaving(true);
    setError(null);
    try {
      const res = await fajrApi.updateTrustOverride(token, user.id, {
        trust_score: isAbsolute ? 1.0 : Number((trustScore / 100).toFixed(2)),
        is_absolute_trusted: isAbsolute,
        clear_slash: clearSlash,
        reason: reason.trim(),
      });
      onUpdated(res.audit_entry_hash_sha3);
    } catch (err) {
      setError(err instanceof Error ? err.message : "تعذّر حفظ التعديل.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-[#15242F]/70 p-4 backdrop-blur-xs"
      ref={dialog}
      tabIndex={-1}
      role="dialog"
      aria-modal="true"
      aria-labelledby="trust-modal-title"
    >
      <div className="fajr-modal-enter flex max-h-[90dvh] w-full max-w-lg flex-col overflow-hidden rounded-[24px] bg-[var(--paper)] shadow-2xl">
        {/* Night Brand Header */}
        <div className="flex shrink-0 items-center justify-between bg-[var(--night)] px-5 py-4 text-[var(--ivory)] sm:px-6 sm:py-5">
          <div className="flex min-w-0 items-center gap-3">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img
              src="/brand/symbol-light.png"
              alt="رجال الفجر"
              className="h-9 w-9 shrink-0 object-contain"
            />
            <div className="min-w-0">
              <h2 id="trust-modal-title" className="truncate text-base font-bold text-[var(--ivory)]">
                إدارة الموثوقية والقائمة المطلقة
              </h2>
              <p className="mt-0.5 truncate text-xs text-[var(--muted-dark)]">
                {user.name} · {user.mosque?.name || "غير محدد"}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-[14px] text-[var(--muted-dark)] transition hover:bg-[var(--slate)] hover:text-[var(--ivory)]"
            aria-label="إغلاق"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="space-y-5 overflow-y-auto p-5 sm:p-6">
          {/* Absolute Trust Root Anchor Switch */}
          <label className="flex cursor-pointer items-start gap-3.5 rounded-[18px] bg-[var(--ivory)] p-4 transition hover:bg-[#fff8ea]">
            <input
              type="checkbox"
              checked={isAbsolute}
              onChange={(e) => {
                setIsAbsolute(e.target.checked);
                if (e.target.checked) setTrustScore(100);
              }}
              className="mt-1 h-4 w-4 accent-[var(--night)]"
            />
            <div className="space-y-1">
              <div className="flex items-center gap-1.5 text-sm font-bold text-[var(--night)]">
                <Sparkles className="h-4 w-4 text-[var(--accent-light)]" />
                إدراج في قائمة الثقة المطلقة (Root Anchor · 100%)
              </div>
              <p className="text-xs leading-relaxed text-[var(--dusk)]">
                يُمنح للمشرف الموثوق حقاً أو إمام المسجد؛ يوثّق العنقود فوراً ويسجّل
                الطلاب بضغطة واحدة مع إشعار شفافية تلقائي لباقي مشرفي المسجد.
              </p>
            </div>
          </label>

          {/* Gradual Trust Boost Slider */}
          <div className="space-y-2.5 rounded-[18px] bg-[var(--sand-panel)] p-4">
            <div className="flex items-center justify-between text-sm">
              <label htmlFor="trust-score-range" className="font-bold text-[var(--night)]">
                درجة الموثوقية اليدوية
              </label>
              <span className="fajr-pill fajr-pill-present tabular-nums font-mono">
                {isAbsolute ? 100 : trustScore}%
              </span>
            </div>
            <input
              id="trust-score-range"
              type="range"
              min={0}
              max={100}
              step={5}
              disabled={isAbsolute}
              value={isAbsolute ? 100 : trustScore}
              onChange={(e) => setTrustScore(Number(e.target.value))}
              className="w-full accent-[var(--night)] disabled:opacity-40"
            />
            <div className="flex justify-between text-[11px] font-medium text-[var(--dusk)]">
              <span>0% مقيّد</span>
              <span>50% جزئي</span>
              <span>85%+ ثقة عالية</span>
              <span>100%</span>
            </div>
          </div>

          {user.slashed_until && (
            <label className="flex cursor-pointer items-center gap-2.5 rounded-[14px] bg-[var(--action-needed)] p-3.5 text-xs font-bold text-[var(--night)]">
              <input
                type="checkbox"
                checked={clearSlash}
                onChange={(e) => setClearSlash(e.target.checked)}
                className="h-4 w-4 accent-[var(--night)]"
              />
              <ShieldAlert className="h-4 w-4 shrink-0" />
              رفع التقييد (Trust Slashing) وإعادة تفعيل أهلية الشهادة
            </label>
          )}

          <div className="space-y-1.5">
            <label htmlFor="trust-override-reason" className="block text-sm font-bold text-[var(--night)]">
              سبب التعديل (إلزامي — يُوقَّع كمّياً بـ ML-DSA-65)
            </label>
            <textarea
              id="trust-override-reason"
              rows={3}
              required
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              placeholder="مثال: تزكية إمام المسجد كمشرف موثوق مطلقاً للحملة..."
              className="w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-3 text-base text-[var(--night)] outline-none focus:border-[var(--night)] sm:text-sm"
            />
          </div>

          {error && (
            <div className="rounded-[14px] bg-[var(--action-needed)] px-4 py-3 text-xs font-bold text-[var(--night)]">
              {error}
            </div>
          )}

          <div className="flex flex-col items-stretch justify-between gap-3 pt-2 sm:flex-row sm:items-center">
            <div className="flex items-center gap-1.5 text-xs font-medium text-[var(--dusk)]">
              <Lock className="h-3.5 w-3.5 shrink-0 text-[var(--accent-light)]" />
              توقيع ما بعد كمّي فوري (ML-DSA-65)
            </div>
            <div className="flex gap-2.5">
              <button
                type="button"
                onClick={onClose}
                className="min-h-11 flex-1 rounded-[14px] bg-[var(--sand-panel)] px-4 py-2.5 text-sm font-bold text-[var(--night)] transition hover:brightness-95 sm:flex-none"
              >
                إلغاء
              </button>
              <button
                type="submit"
                disabled={saving}
                className="min-h-11 flex-1 rounded-[14px] bg-[var(--amber)] px-5 py-2.5 text-sm font-bold text-[var(--night)] transition hover:brightness-105 disabled:opacity-50 sm:flex-none"
              >
                {saving ? "جارٍ التوقيع والحفظ..." : "اعتماد وتوقيع"}
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
  );
}
