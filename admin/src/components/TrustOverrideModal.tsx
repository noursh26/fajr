"use client";

import { useState } from "react";
import { ShieldCheck, ShieldAlert, X, Sparkles, Lock } from "lucide-react";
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
      className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4 backdrop-blur-xs"
      role="dialog"
      aria-modal="true"
      aria-labelledby="trust-modal-title"
    >
      <div className="w-full max-w-lg rounded-2xl border border-[var(--border)] bg-[var(--surface)] shadow-2xl">
        <div className="flex items-center justify-between border-b border-[var(--border)] px-6 py-4">
          <div className="flex items-center gap-2.5">
            <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-[var(--gold-soft)] text-[var(--gold)]">
              <ShieldCheck className="h-5 w-5" />
            </div>
            <div>
              <h2
                id="trust-modal-title"
                className="text-base font-bold text-[var(--ink)]"
              >
                إدارة الموثوقية والقائمة المطلقة
              </h2>
              <p className="text-xs text-[var(--ink-muted)]">
                {user.name} — {user.mosque?.name || "غير محدد"}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-lg p-1.5 text-[var(--ink-muted)] hover:bg-[var(--surface-muted)]"
            aria-label="إغلاق"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <form onSubmit={handleSubmit} className="space-y-5 p-6">
          {/* Absolute Trust Root Anchor Switch */}
          <label className="flex cursor-pointer items-start gap-3.5 rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-4 transition hover:border-[var(--gold)]">
            <input
              type="checkbox"
              checked={isAbsolute}
              onChange={(e) => {
                setIsAbsolute(e.target.checked);
                if (e.target.checked) setTrustScore(100);
              }}
              className="mt-1 h-4 w-4 accent-[var(--gold)]"
            />
            <div className="space-y-1">
              <div className="flex items-center gap-1.5 text-sm font-bold text-[var(--ink)]">
                <Sparkles className="h-4 w-4 text-[var(--gold)]" />
                إدراج في قائمة الثقة المطلقة (Root Anchor — 100%)
              </div>
              <p className="text-xs leading-relaxed text-[var(--ink-muted)]">
                يُمنح للمشرف الموثوق حقاً أو إمام المسجد؛ يوثّق العنقود فوراً ويسجّل
                الأطفال بضغطة واحدة مع إشعار شفافية تلقائي لجميع مشرفي المسجد.
              </p>
            </div>
          </label>

          {/* Gradual Trust Boost Slider */}
          <div className="space-y-2">
            <div className="flex items-center justify-between text-sm">
              <span className="font-semibold text-[var(--ink)]">
                درجة الموثوقية اليدوية
              </span>
              <span className="tabular-nums rounded-md bg-[var(--emerald-soft)] px-2.5 py-0.5 font-mono text-sm font-bold text-[var(--emerald)]">
                {isAbsolute ? 100 : trustScore}%
              </span>
            </div>
            <input
              type="range"
              min={0}
              max={100}
              step={5}
              disabled={isAbsolute}
              value={isAbsolute ? 100 : trustScore}
              onChange={(e) => setTrustScore(Number(e.target.value))}
              className="w-full accent-[var(--emerald)] disabled:opacity-40"
            />
            <div className="flex justify-between text-[11px] text-[var(--ink-muted)]">
              <span>0% (مقيّد)</span>
              <span>50% (موثوق جزئياً)</span>
              <span>85%+ (ثقة عالية جداً)</span>
              <span>100%</span>
            </div>
          </div>

          {user.slashed_until && (
            <label className="flex items-center gap-2.5 rounded-xl border border-[var(--crimson)]/30 bg-[var(--crimson-soft)] p-3 text-xs font-medium text-[var(--crimson)]">
              <input
                type="checkbox"
                checked={clearSlash}
                onChange={(e) => setClearSlash(e.target.checked)}
                className="h-4 w-4 accent-[var(--crimson)]"
              />
              <ShieldAlert className="h-4 w-4 shrink-0" />
              رفع تقييد العقوبة (Trust Slashing) وإعادة تفعيل أهلية الشهادة
            </label>
          )}

          <div className="space-y-1.5">
            <label className="block text-sm font-semibold text-[var(--ink)]">
              سبب التعديل (إلزامي — يُوقَّع بـ ML-DSA-65 في سجل التدقيق)
            </label>
            <textarea
              rows={3}
              required
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              placeholder="مثال: تزكية إمام المسجد كمشرف موثوق مطلقاً للحملة التجريبية..."
              className="w-full rounded-xl border border-[var(--border)] bg-[var(--surface)] px-3.5 py-2.5 text-sm outline-none focus:border-[var(--fajr-night)]"
            />
          </div>

          {error && (
            <div className="rounded-xl border border-[var(--crimson)]/30 bg-[var(--crimson-soft)] px-3.5 py-2.5 text-xs font-medium text-[var(--crimson)]">
              {error}
            </div>
          )}

          <div className="flex items-center justify-between border-t border-[var(--border)] pt-4">
            <div className="flex items-center gap-1.5 text-[11px] text-[var(--ink-muted)]">
              <Lock className="h-3.5 w-3.5 text-[var(--emerald)]" />
              توقيع ما بعد كمّي فوري (ML-DSA-65)
            </div>
            <div className="flex gap-2">
              <button
                type="button"
                onClick={onClose}
                className="rounded-xl border border-[var(--border)] px-4 py-2 text-sm font-medium text-[var(--ink-muted)] hover:bg-[var(--surface-muted)]"
              >
                إلغاء
              </button>
              <button
                type="submit"
                disabled={saving}
                className="rounded-xl bg-[var(--fajr-night)] px-5 py-2 text-sm font-semibold text-white transition hover:bg-[var(--fajr-night-elevated)] disabled:opacity-50"
              >
                {saving ? "جاري التوقيع والحفظ..." : "اعتماد وتوقيع"}
              </button>
            </div>
          </div>
        </form>
      </div>
    </div>
  );
}
