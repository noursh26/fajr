"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import {
  AlarmClock,
  Check,
  Flame,
  Gift,
  Loader2,
  Minus,
  Plus,
  RotateCcw,
  Save,
  Search,
  Trash2,
  TrendingUp,
  Trophy,
  Undo2,
} from "lucide-react";
import {
  CampaignItem,
  PointAdjustmentItem,
  PointRuleItem,
  PointRuleKind,
  PointsPreview,
  UserItem,
  fajrApi,
} from "@/lib/api";

// ------------------------------------------------------------------ helpers

const KIND_META: Record<PointRuleKind, { label: string; hint: string; icon: React.ReactNode; tint: string }> = {
  completion: {
    label: "نقاط ثابتة لكل حضور",
    hint: "الأساس: كل فجر في المسجد له نفس القيمة.",
    icon: <Check className="h-5 w-5" />,
    tint: "bg-[var(--present)]",
  },
  early_bonus: {
    label: "مكافأة التبكير",
    hint: "تُضاف عند الحضور قبل الإقامة.",
    icon: <AlarmClock className="h-5 w-5" />,
    tint: "bg-[#d6e6f5]",
  },
  streak_bonus: {
    label: "مكافأة التتابع",
    hint: "دفعة نقاط عند إكمال عدد من الأيام المتتالية.",
    icon: <Trophy className="h-5 w-5" />,
    tint: "bg-[var(--unrecorded)]",
  },
  escalating: {
    label: "نقاط متزايدة مع الاستمرار",
    hint: "كل يوم متتالٍ يساوي أكثر من الذي قبله.",
    icon: <TrendingUp className="h-5 w-5" />,
    tint: "bg-[var(--pending)]",
  },
};

const CATEGORIES = [
  { key: "encouragement", label: "تشجيع" },
  { key: "helper", label: "مساعدة / أحضر صديقاً" },
  { key: "competition", label: "مسابقة" },
  { key: "behavior", label: "سلوك" },
  { key: "correction", label: "تصحيح" },
];

function blankRule(kind: PointRuleKind): PointRuleItem {
  const config =
    kind === "completion"
      ? { points: 10 }
      : kind === "early_bonus"
        ? { points: 5 }
        : kind === "streak_bonus"
          ? { length: 7, points: 30, repeat: true }
          : { base: 0, step: 1, max: 10, on_break: "reset" as const, break_value: 0 };
  return { id: null, name: KIND_META[kind].label, kind, config, is_active: true, effective_from: null, effective_until: null };
}

/** Ready-made systems the admin can start from, then tune. */
const TEMPLATES: { key: string; label: string; detail: string; rules: () => PointRuleItem[] }[] = [
  {
    key: "growing",
    label: "متزايد مع الاستمرار",
    detail: "10 لكل فجر + نقطة إضافية عن كل يوم متتالٍ حتى 10، ومكافأة كل أسبوع",
    rules: () => [
      { ...blankRule("completion"), name: "حضور الفجر" },
      { ...blankRule("early_bonus"), name: "التبكير" },
      { ...blankRule("escalating"), name: "الاستمرار", config: { base: 0, step: 1, max: 10, on_break: "percent", break_value: 50 } },
      { ...blankRule("streak_bonus"), name: "أسبوع كامل", config: { length: 7, points: 30, repeat: true } },
    ],
  },
  {
    key: "simple",
    label: "بسيط",
    detail: "10 نقاط لكل فجر و5 للتبكير، بلا مكافآت تتابع",
    rules: () => [
      { ...blankRule("completion"), name: "حضور الفجر" },
      { ...blankRule("early_bonus"), name: "التبكير" },
    ],
  },
  {
    key: "milestones",
    label: "محطات كبرى",
    detail: "10 لكل فجر + مكافآت عند 7 و30 و40 يوماً",
    rules: () => [
      { ...blankRule("completion"), name: "حضور الفجر" },
      { ...blankRule("streak_bonus"), name: "أسبوع", config: { length: 7, points: 25, repeat: false } },
      { ...blankRule("streak_bonus"), name: "شهر", config: { length: 30, points: 150, repeat: false } },
      { ...blankRule("streak_bonus"), name: "أربعون يوماً", config: { length: 40, points: 300, repeat: false } },
    ],
  },
];

function describe(r: PointRuleItem): string {
  const c = r.config;
  switch (r.kind) {
    case "completion":
      return `${c.points ?? 0} نقطة عن كل فجر تحضره`;
    case "early_bonus":
      return `${c.points ?? 0} نقطة إضافية عند التبكير`;
    case "streak_bonus":
      return c.repeat
        ? `${c.points ?? 0} نقطة مكافأة كل ${c.length ?? 1} أيام متتالية`
        : `${c.points ?? 0} نقطة مكافأة عند إكمال ${c.length ?? 1} أيام متتالية`;
    case "escalating": {
      const brk =
        c.on_break === "keep"
          ? "ولا تنقص إذا غاب"
          : c.on_break === "percent"
            ? `وتنقص ${c.break_value ?? 0}% إذا غاب`
            : c.on_break === "fixed"
              ? `وتنقص ${c.break_value ?? 0} نقطة إذا غاب`
              : "وتعود للبداية إذا غاب";
      return `تبدأ بـ ${c.base ?? 0} وتزيد ${c.step ?? 0} كل يوم متتالٍ${c.max != null ? ` حتى ${c.max}` : ""} — ${brk}`;
    }
  }
}

// ------------------------------------------------------------------ small controls

function Stepper({
  value,
  onChange,
  min = 0,
  max = 10000,
  label,
  suffix,
}: {
  value: number;
  onChange: (v: number) => void;
  min?: number;
  max?: number;
  label: string;
  suffix?: string;
}) {
  const clamp = (v: number) => Math.min(max, Math.max(min, Number.isFinite(v) ? Math.round(v) : min));
  return (
    <label className="flex flex-col gap-1.5">
      <span className="text-[13px] font-bold text-[var(--dusk)]">{label}</span>
      <span className="flex h-12 items-center gap-1 rounded-full bg-[var(--paper)] p-1">
        <button
          type="button"
          aria-label={`إنقاص ${label}`}
          onClick={() => onChange(clamp(value - 1))}
          disabled={value <= min}
          className="fajr-press grid h-10 w-10 shrink-0 place-items-center rounded-full bg-[var(--ivory)] text-[var(--night)] disabled:opacity-40"
        >
          <Minus className="h-4 w-4" />
        </button>
        <input
          inputMode="numeric"
          value={value}
          onChange={(e) => onChange(clamp(parseInt(e.target.value.replace(/\D/g, "") || "0", 10)))}
          className="tabular-nums w-full min-w-0 bg-transparent text-center text-lg font-bold outline-none"
          aria-label={label}
        />
        {suffix ? <span className="shrink-0 text-xs text-[var(--dusk)]">{suffix}</span> : null}
        <button
          type="button"
          aria-label={`زيادة ${label}`}
          onClick={() => onChange(clamp(value + 1))}
          disabled={value >= max}
          className="fajr-press grid h-10 w-10 shrink-0 place-items-center rounded-full bg-[var(--ivory)] text-[var(--night)] disabled:opacity-40"
        >
          <Plus className="h-4 w-4" />
        </button>
      </span>
    </label>
  );
}

function Toggle({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      onClick={() => onChange(!checked)}
      className={`fajr-press relative h-8 w-[52px] shrink-0 rounded-full transition-colors duration-200 ${
        checked ? "bg-[#1d8a5e]" : "bg-[var(--sand-panel)]"
      }`}
    >
      <span
        className={`absolute top-1 h-6 w-6 rounded-full bg-white shadow transition-transform duration-200 [transition-timing-function:var(--ease-enter)] ${
          checked ? "right-1 -translate-x-5" : "right-1 translate-x-0"
        }`}
      />
    </button>
  );
}

function Segmented<T extends string>({
  value,
  onChange,
  options,
}: {
  value: T;
  onChange: (v: T) => void;
  options: { value: T; label: string }[];
}) {
  return (
    <div className="flex flex-wrap gap-1 rounded-full bg-[var(--paper)] p-1" role="radiogroup">
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="radio"
          aria-checked={value === o.value}
          onClick={() => onChange(o.value)}
          className={`fajr-press min-h-10 flex-1 rounded-full px-3 text-[13px] font-bold transition-colors duration-200 ${
            value === o.value ? "bg-[var(--ivory)] text-[var(--night)] shadow-sm" : "text-[var(--dusk)]"
          }`}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

// ------------------------------------------------------------------ preview chart

function PreviewChart({ days }: { days: { points: number; attended: boolean; frozen: boolean }[] }) {
  const max = Math.max(1, ...days.map((d) => d.points));
  return (
    <div className="flex h-36 items-end gap-[3px]" dir="ltr" aria-hidden>
      {days.map((d, i) => (
        <div key={i} className="flex h-full flex-1 flex-col justify-end">
          <div
            className={`origin-bottom rounded-t-[6px] rounded-b-[3px] transition-[height] duration-500 [transition-timing-function:var(--ease-enter)] ${
              d.frozen ? "bg-[#9fc3e6]" : d.attended ? "bg-[var(--amber)]" : "bg-[var(--action-needed)]"
            }`}
            style={{ height: `${Math.max(d.attended || d.frozen ? 4 : 3, (d.points / max) * 100)}%` }}
            title={`اليوم ${i + 1}: ${d.points} نقطة`}
          />
        </div>
      ))}
    </div>
  );
}

const PATTERN_CYCLE: Record<string, string> = { x: "e", e: "-", "-": "f", f: "x" };
const PATTERN_META: Record<string, { label: string; cls: string }> = {
  x: { label: "حضر", cls: "bg-[var(--amber)] text-[var(--night)]" },
  e: { label: "مبكر", cls: "bg-[#1d8a5e] text-white" },
  "-": { label: "غاب", cls: "bg-[var(--action-needed)] text-[var(--night)]" },
  f: { label: "عذر", cls: "bg-[#9fc3e6] text-[var(--night)]" },
};

// ------------------------------------------------------------------ panel

export default function PointsPanel({
  token,
  campaigns,
  users,
  notify,
}: {
  token: string;
  campaigns: CampaignItem[];
  users: UserItem[];
  notify: (msg: string, tone?: "ok" | "error") => void;
}) {
  const active = campaigns.find((c) => c.status === "active") ?? campaigns[0];
  const [picked, setPicked] = useState<number | null>(null);
  const campaignId = picked ?? active?.id ?? null;
  const [rules, setRules] = useState<PointRuleItem[]>([]);
  const [saved, setSaved] = useState<string>("[]");
  const [cap, setCap] = useState<number | null>(null);
  const [savedCap, setSavedCap] = useState<number | null>(null);
  const [isDefault, setIsDefault] = useState(false);
  const [loadedFor, setLoadedFor] = useState<number | null>(null);
  const loading = loadedFor !== campaignId;
  const [saving, setSaving] = useState(false);
  const [preview, setPreview] = useState<PointsPreview | null>(null);
  const [previewKey, setPreviewKey] = useState("perfect");
  const [pattern, setPattern] = useState("xxxxxxxxxxxxxx-xxxxxxxxxxxxxxx");
  const [previewError, setPreviewError] = useState<string | null>(null);

  useEffect(() => {
    if (!campaignId) return;
    let cancelled = false;
    fajrApi
      .getPointRules(token, campaignId)
      .then((r) => {
        if (cancelled) return;
        setRules(r.rules);
        setSaved(JSON.stringify(r.rules));
        setCap(r.daily_points_cap);
        setSavedCap(r.daily_points_cap);
        setIsDefault(r.is_default);
        setPreview(r.preview);
        setLoadedFor(campaignId);
      })
      .catch((e: Error) => {
        if (!cancelled) notify(e.message, "error");
      });
    return () => {
      cancelled = true;
    };
  }, [campaignId, token, notify]);

  const dirty = JSON.stringify(rules) !== saved || cap !== savedCap;

  // Live preview: re-simulate shortly after every edit and cancel stale in-flight requests.
  const seq = useRef(0);
  useEffect(() => {
    if (!campaignId || loading) return;
    const id = ++seq.current;
    const controller = new AbortController();
    const t = setTimeout(async () => {
      try {
        const p = await fajrApi.previewPointRules(token, campaignId, rules, cap, pattern, controller.signal);
        if (id === seq.current) {
          setPreview(p);
          setPreviewError(null);
        }
      } catch (e) {
        if ((e as Error)?.name === "AbortError") return;
        if (id === seq.current) setPreviewError((e as Error).message);
      }
    }, 350);
    return () => {
      clearTimeout(t);
      controller.abort();
    };
  }, [rules, cap, pattern, campaignId, token, loading]);

  const update = (i: number, patch: Partial<PointRuleItem>) =>
    setRules((rs) => rs.map((r, j) => (j === i ? { ...r, ...patch } : r)));
  const updateConfig = (i: number, patch: Partial<PointRuleItem["config"]>) =>
    setRules((rs) => rs.map((r, j) => (j === i ? { ...r, config: { ...r.config, ...patch } } : r)));

  const save = async () => {
    if (!campaignId) return;
    setSaving(true);
    try {
      const r = await fajrApi.savePointRules(token, campaignId, rules, cap, true);
      setRules(r.rules);
      setSaved(JSON.stringify(r.rules));
      setSavedCap(cap);
      setIsDefault(false);
      notify(`تم حفظ القواعد وإعادة احتساب نقاط ${r.recalculated_students ?? 0} طالب`);
    } catch (e) {
      notify((e as Error).message, "error");
    } finally {
      setSaving(false);
    }
  };

  const current = preview?.[previewKey] ?? (preview ? Object.values(preview)[0] : null);

  if (!campaignId) {
    return <EmptyCard text="لا توجد حملة بعد. أنشئ حملة أولاً من تبويب الحملة." />;
  }

  return (
    <div className="space-y-6 pb-28">
      {/* Header */}
      <section className="fajr-pop-in flex flex-col gap-4 rounded-[28px] bg-[var(--night)] p-6 text-[var(--ivory)] lg:flex-row lg:items-center lg:justify-between">
        <div>
          <p className="text-xs font-bold text-[var(--amber)]">نظام النقاط</p>
          <h2 className="mt-1 text-2xl">تحكّم بكيف يكسب الطلاب نقاطهم</h2>
          <p className="mt-1 max-w-xl text-sm text-[var(--muted-dark)]">
            كل تعديل يُعاد احتسابه على كامل الموسم، ويظهر للطالب في تطبيقه مع شرح واضح لكل نقطة.
          </p>
        </div>
        {campaigns.length > 1 ? (
          <select
            value={campaignId}
            onChange={(e) => setPicked(Number(e.target.value))}
            className="min-h-11 rounded-full bg-[var(--slate)] px-4 text-sm font-bold text-[var(--ivory)]"
            aria-label="الحملة"
          >
            {campaigns.map((c) => (
              <option key={c.id} value={c.id}>
                {c.name}
              </option>
            ))}
          </select>
        ) : null}
      </section>

      <div className="grid gap-6 xl:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
        {/* Rules editor */}
        <section className="space-y-4">
          <div className="flex items-end justify-between">
            <h3 className="text-lg">القواعد</h3>
            {isDefault ? <span className="fajr-pill fajr-pill-unrecorded">القواعد الافتراضية</span> : null}
          </div>

          {loading ? (
            <div className="space-y-3">
              {[0, 1, 2].map((i) => (
                <div key={i} className="h-28 animate-pulse rounded-[24px] bg-[var(--ivory)]" />
              ))}
            </div>
          ) : (
            <>
              {rules.length === 0 ? <EmptyCard text="لا توجد قواعد. ابدأ من قالب أو أضف قاعدة." /> : null}
              {rules.map((r, i) => (
                <article
                  key={`${r.id ?? "new"}-${i}`}
                  className={`fajr-pop-in rounded-[24px] bg-[var(--ivory)] p-5 transition-opacity duration-200 ${r.is_active ? "" : "opacity-60"}`}
                  style={{ animationDelay: `${Math.min(i, 6) * 40}ms` }}
                >
                  <div className="flex items-start gap-3">
                    <span className={`grid h-11 w-11 shrink-0 place-items-center rounded-[14px] ${KIND_META[r.kind].tint}`}>
                      {KIND_META[r.kind].icon}
                    </span>
                    <div className="min-w-0 flex-1">
                      <input
                        value={r.name}
                        onChange={(e) => update(i, { name: e.target.value })}
                        className="w-full rounded-[10px] bg-transparent text-base font-bold outline-none focus:bg-[var(--paper)] focus:px-2"
                        aria-label="اسم القاعدة"
                        maxLength={80}
                      />
                      <p className="text-[13px] text-[var(--dusk)]">{describe(r)}</p>
                    </div>
                    <Toggle checked={r.is_active} onChange={(v) => update(i, { is_active: v })} label="تفعيل القاعدة" />
                    <button
                      type="button"
                      onClick={() => setRules((rs) => rs.filter((_, j) => j !== i))}
                      aria-label="حذف القاعدة"
                      className="fajr-press grid h-11 w-11 shrink-0 place-items-center rounded-full text-[var(--crimson)] hover:bg-[var(--action-needed)]"
                    >
                      <Trash2 className="h-4 w-4" />
                    </button>
                  </div>

                  <div className="mt-4 grid gap-3 sm:grid-cols-2">
                    {(r.kind === "completion" || r.kind === "early_bonus") && (
                      <Stepper label="النقاط" value={r.config.points ?? 0} max={1000} onChange={(v) => updateConfig(i, { points: v })} />
                    )}
                    {r.kind === "streak_bonus" && (
                      <>
                        <Stepper label="عدد الأيام المتتالية" value={r.config.length ?? 7} min={1} max={365} onChange={(v) => updateConfig(i, { length: v })} />
                        <Stepper label="نقاط المكافأة" value={r.config.points ?? 0} max={5000} onChange={(v) => updateConfig(i, { points: v })} />
                        <div className="flex items-center justify-between rounded-[18px] bg-[var(--paper)] px-4 py-3 sm:col-span-2">
                          <span className="text-sm font-bold">تتكرر كل {r.config.length ?? 7} أيام</span>
                          <Toggle checked={!!r.config.repeat} onChange={(v) => updateConfig(i, { repeat: v })} label="تكرار المكافأة" />
                        </div>
                      </>
                    )}
                    {r.kind === "escalating" && (
                      <>
                        <Stepper label="نقاط اليوم الأول" value={r.config.base ?? 0} max={1000} onChange={(v) => updateConfig(i, { base: v })} />
                        <Stepper label="الزيادة كل يوم" value={r.config.step ?? 1} max={1000} onChange={(v) => updateConfig(i, { step: v })} />
                        <div className="space-y-1.5">
                          <div className="flex items-center justify-between">
                            <span className="text-[13px] font-bold text-[var(--dusk)]">حد أعلى لليوم</span>
                            <Toggle
                              checked={r.config.max != null}
                              onChange={(v) => updateConfig(i, { max: v ? Math.max(r.config.base ?? 0, 10) : null })}
                              label="تفعيل الحد الأعلى"
                            />
                          </div>
                          {r.config.max != null ? (
                            <Stepper label="الحد الأعلى" value={r.config.max} min={r.config.base ?? 0} max={10000} onChange={(v) => updateConfig(i, { max: v })} />
                          ) : (
                            <p className="rounded-[18px] bg-[var(--paper)] px-4 py-3 text-[13px] text-[var(--dusk)]">بلا حد — تكبر النقاط ما دام مستمراً.</p>
                          )}
                        </div>
                        <div className="space-y-1.5">
                          <span className="text-[13px] font-bold text-[var(--dusk)]">إذا غاب الطالب</span>
                          <Segmented
                            value={r.config.on_break ?? "reset"}
                            onChange={(v) => updateConfig(i, { on_break: v })}
                            options={[
                              { value: "reset", label: "من البداية" },
                              { value: "percent", label: "نسبة" },
                              { value: "fixed", label: "عدد" },
                              { value: "keep", label: "لا تنقص" },
                            ]}
                          />
                          {r.config.on_break === "percent" || r.config.on_break === "fixed" ? (
                            <Stepper
                              label={r.config.on_break === "percent" ? "النسبة المخصومة" : "النقاط المخصومة"}
                              suffix={r.config.on_break === "percent" ? "%" : undefined}
                              value={r.config.break_value ?? 0}
                              max={r.config.on_break === "percent" ? 100 : 1000}
                              onChange={(v) => updateConfig(i, { break_value: v })}
                            />
                          ) : null}
                        </div>
                      </>
                    )}
                  </div>
                </article>
              ))}

              {/* Add */}
              <div className="rounded-[24px] border-2 border-dashed border-[var(--border)] p-4">
                <p className="mb-3 text-sm font-bold">إضافة قاعدة</p>
                <div className="grid gap-2 sm:grid-cols-2">
                  {(Object.keys(KIND_META) as PointRuleKind[]).map((k) => (
                    <button
                      key={k}
                      type="button"
                      onClick={() => setRules((rs) => [...rs, blankRule(k)])}
                      className="fajr-press fajr-card-lift flex min-h-14 items-center gap-3 rounded-[18px] bg-[var(--ivory)] px-4 py-3 text-start"
                    >
                      <span className={`grid h-9 w-9 shrink-0 place-items-center rounded-[12px] ${KIND_META[k].tint}`}>{KIND_META[k].icon}</span>
                      <span>
                        <span className="block text-sm font-bold">{KIND_META[k].label}</span>
                        <span className="block text-xs text-[var(--dusk)]">{KIND_META[k].hint}</span>
                      </span>
                    </button>
                  ))}
                </div>
                <p className="mb-2 mt-4 text-sm font-bold">أو ابدأ من قالب</p>
                <div className="flex flex-wrap gap-2">
                  {TEMPLATES.map((t) => (
                    <button
                      key={t.key}
                      type="button"
                      title={t.detail}
                      onClick={() => setRules(t.rules())}
                      className="fajr-press min-h-11 rounded-full bg-[var(--night)] px-4 text-sm font-bold text-[var(--ivory)]"
                    >
                      {t.label}
                    </button>
                  ))}
                </div>
              </div>

              {/* Daily cap */}
              <div className="flex flex-col gap-3 rounded-[24px] bg-[var(--ivory)] p-5 sm:flex-row sm:items-center sm:justify-between">
                <div>
                  <p className="font-bold">سقف النقاط اليومي</p>
                  <p className="text-[13px] text-[var(--dusk)]">يمنع أن يتجاوز يوم واحد قيمة معيّنة مهما اجتمعت المكافآت.</p>
                </div>
                <div className="flex items-center gap-3">
                  {cap != null ? <div className="w-44"><Stepper label="السقف" value={cap} min={1} onChange={setCap} /></div> : null}
                  <Toggle checked={cap != null} onChange={(v) => setCap(v ? 50 : null)} label="تفعيل السقف اليومي" />
                </div>
              </div>
            </>
          )}
        </section>

        {/* Preview */}
        <section className="space-y-4 xl:sticky xl:top-6 xl:self-start">
          <h3 className="text-lg">معاينة فورية</h3>
          <div className="rounded-[24px] bg-[var(--ivory)] p-5">
            <div className="flex flex-wrap gap-2">
              {preview &&
                Object.entries(preview).map(([k, sc]) => (
                  <button
                    key={k}
                    type="button"
                    onClick={() => setPreviewKey(k)}
                    className={`fajr-press min-h-11 rounded-full px-4 text-[13px] font-bold transition-colors duration-200 ${
                      previewKey === k ? "bg-[var(--night)] text-[var(--ivory)]" : "bg-[var(--paper)] text-[var(--dusk)]"
                    }`}
                  >
                    {sc.label}
                  </button>
                ))}
            </div>

            {current ? (
              <div key={previewKey} className="fajr-pop-in mt-5">
                <div className="flex items-end justify-between">
                  <div>
                    <p className="text-[13px] font-bold text-[var(--dusk)]">مجموع 30 يوماً</p>
                    <p className="tabular-nums font-display text-5xl text-[var(--accent-light)]">{current.total}</p>
                  </div>
                  <div className="text-start">
                    <p className="flex items-center gap-1 text-sm font-bold">
                      <Flame className="h-4 w-4 text-[var(--accent-light)]" /> أطول سلسلة {current.best_streak}
                    </p>
                    <p className="text-[13px] text-[var(--dusk)]">
                      اليوم الأخير: {current.days.at(-1)?.points ?? 0} نقطة
                    </p>
                  </div>
                </div>
                <div className="mt-4">
                  <PreviewChart days={current.days} />
                  <div className="mt-1 flex justify-between text-[11px] text-[var(--dusk)]" dir="ltr">
                    <span>يوم 1</span>
                    <span>يوم {current.days.length}</span>
                  </div>
                </div>
              </div>
            ) : (
              <div className="mt-5 h-48 animate-pulse rounded-[18px] bg-[var(--paper)]" />
            )}
            {previewError ? <p className="mt-3 text-sm font-bold text-[var(--crimson)]">{previewError}</p> : null}
          </div>

          <div className="rounded-[24px] bg-[var(--ivory)] p-5">
              <p className="font-bold">جرّب سيناريو بنفسك</p>
              <p className="mb-3 text-[13px] text-[var(--dusk)]">اضغط على أي يوم لتغيير حالته، ثم اختر «سيناريو مخصص» أعلاه.</p>
              <div className="grid grid-cols-5 gap-2 sm:grid-cols-6" dir="ltr">
                {pattern.split("").map((ch, i) => (
                  <button
                    key={i}
                    type="button"
                    onClick={() => {
                      setPattern((p) => p.slice(0, i) + PATTERN_CYCLE[ch] + p.slice(i + 1));
                      setPreviewKey("custom");
                    }}
                    className={`fajr-press flex min-h-10 min-w-10 items-center justify-center rounded-[12px] text-xs font-bold ${PATTERN_META[ch].cls}`}
                    title={`اليوم ${i + 1}: ${PATTERN_META[ch].label}`}
                    aria-label={`اليوم ${i + 1}: ${PATTERN_META[ch].label}`}
                  >
                    {i + 1}
                  </button>
                ))}
              </div>
              <div className="mt-3 flex flex-wrap gap-3 text-xs">
                {Object.values(PATTERN_META).map((m) => (
                  <span key={m.label} className="flex items-center gap-1.5">
                    <span className={`h-3 w-3 rounded-full ${m.cls}`} /> {m.label}
                  </span>
                ))}
              </div>
          </div>
        </section>
      </div>

      <AdjustmentsSection token={token} users={users} campaignId={campaignId} notify={notify} />

      {/* Floating save bar */}
      <div
        className={`fixed inset-x-4 bottom-4 z-40 mx-auto max-w-xl transition-all duration-300 [transition-timing-function:var(--ease-enter)] lg:right-[calc(18rem+1rem)] ${
          dirty ? "translate-y-0 opacity-100" : "pointer-events-none translate-y-24 opacity-0"
        }`}
      >
        <div className="flex items-center gap-2 rounded-full bg-[var(--night)] p-2 text-[var(--ivory)] shadow-[0_18px_40px_rgba(21,36,47,0.28)]">
          <span className="flex-1 px-3 text-sm font-bold">تعديلات غير محفوظة</span>
          <button
            type="button"
            onClick={() => {
              setRules(JSON.parse(saved));
              setCap(savedCap);
            }}
            className="fajr-press inline-flex min-h-11 items-center gap-1.5 rounded-full px-4 text-sm font-bold text-[var(--muted-dark)]"
          >
            <RotateCcw className="h-4 w-4" /> تراجع
          </button>
          <button
            type="button"
            onClick={save}
            disabled={saving}
            className="fajr-press inline-flex min-h-11 items-center gap-1.5 rounded-full bg-[var(--amber)] px-5 text-sm font-bold text-[var(--night)] disabled:opacity-60"
          >
            {saving ? <Loader2 className="h-4 w-4 animate-spin" /> : <Save className="h-4 w-4" />} حفظ وإعادة الاحتساب
          </button>
        </div>
      </div>
    </div>
  );
}

function EmptyCard({ text }: { text: string }) {
  return <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-center text-sm text-[var(--dusk)]">{text}</div>;
}

// ------------------------------------------------------------------ manual adjustments

function AdjustmentsSection({
  token,
  users,
  campaignId,
  notify,
}: {
  token: string;
  users: UserItem[];
  campaignId: number;
  notify: (msg: string, tone?: "ok" | "error") => void;
}) {
  const students = useMemo(() => users.filter((u) => u.role === "student"), [users]);
  const [query, setQuery] = useState("");
  const [selected, setSelected] = useState<Set<number>>(new Set());
  const [points, setPoints] = useState(10);
  const [deduct, setDeduct] = useState(false);
  const [category, setCategory] = useState("encouragement");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [list, setList] = useState<PointAdjustmentItem[]>([]);
  const [reverting, setReverting] = useState<number | null>(null);

  const [listVersion, setListVersion] = useState(0);
  const loadList = () => setListVersion((v) => v + 1);

  useEffect(() => {
    let cancelled = false;
    fajrApi
      .getPointAdjustments(token, { campaign_id: campaignId })
      .then((r) => {
        if (!cancelled) setList(r.adjustments);
      })
      .catch((e: Error) => {
        if (!cancelled) notify(e.message, "error");
      });
    return () => {
      cancelled = true;
    };
  }, [token, campaignId, notify, listVersion]);

  const filtered = students.filter(
    (s) => !query.trim() || s.name.includes(query.trim()) || (s.short_code ?? "").includes(query.trim()) || (s.username ?? "").includes(query.trim())
  );

  const pendingAdjustment=useRef<{body:string; key:string}|null>(null);
  const submit = async () => {
    if (busy) return;
    if (selected.size === 0) return notify("اختر طالباً واحداً على الأقل", "error");
    if (reason.trim().length < 3) return notify("اكتب سبباً واضحاً — يظهر للطالب في سجله", "error");
    setBusy(true);
    try {
      const payload = {
        student_ids: [...selected].sort((a,b)=>a-b),
        points: deduct ? -points : points,
        category,
        reason: reason.trim(),
        campaign_id: campaignId,
      };
      const body=JSON.stringify(payload);
      if (pendingAdjustment.current?.body!==body) pendingAdjustment.current={body,key:crypto.randomUUID()};
      await fajrApi.createPointAdjustment(token,payload,pendingAdjustment.current.key);
      pendingAdjustment.current=null;
      notify(`${deduct ? "خُصمت" : "مُنحت"} ${points} نقطة لـ ${selected.size} طالب`);
      setSelected(new Set());
      setReason("");
      loadList();
    } catch (e) {
      notify((e as Error).message, "error");
    } finally {
      setBusy(false);
    }
  };

  const revert = async (id: number) => {
    setReverting(id);
    try {
      await fajrApi.revertPointAdjustment(token, id);
      setList((l) => l.filter((a) => a.id !== id));
      notify("تم التراجع عن التعديل وإعادة احتساب المجموع");
    } catch (e) {
      notify((e as Error).message, "error");
    } finally {
      setReverting(null);
    }
  };

  return (
    <section className="grid gap-6 xl:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
      <div className="space-y-4">
        <h3 className="text-lg">منح أو خصم نقاط يدوياً</h3>
        <div className="rounded-[24px] bg-[var(--ivory)] p-5">
          <div className="flex h-12 items-center gap-2 rounded-full bg-[var(--paper)] px-4">
            <Search className="h-4 w-4 text-[var(--dusk)]" aria-hidden="true" />
            <label htmlFor="points-student-search" className="sr-only">
              بحث عن طالب بالاسم أو الرمز
            </label>
            <input
              id="points-student-search"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="ابحث بالاسم أو الرمز"
              className="w-full bg-transparent text-sm outline-none placeholder:text-[var(--dusk)]"
            />
            <button
              type="button"
              onClick={() =>
                setSelected((s) => (filtered.every((u) => s.has(u.id)) ? new Set() : new Set(filtered.map((u) => u.id))))
              }
              className="fajr-press min-h-10 shrink-0 rounded-full px-3 py-1.5 text-xs font-bold text-[var(--accent-light)]"
            >
              {filtered.length > 0 && filtered.every((u) => selected.has(u.id)) ? "إلغاء التحديد" : "تحديد الكل"}
            </button>
          </div>
          <div className="mt-3 max-h-72 space-y-1.5 overflow-y-auto pe-1">
            {filtered.length === 0 ? <p className="py-6 text-center text-sm text-[var(--dusk)]">لا يوجد طلاب مطابقون.</p> : null}
            {filtered.map((s) => {
              const on = selected.has(s.id);
              return (
                <button
                  key={s.id}
                  type="button"
                  aria-pressed={on}
                  onClick={() =>
                    setSelected((prev) => {
                      const n = new Set(prev);
                      if (n.has(s.id)) n.delete(s.id);
                      else n.add(s.id);
                      return n;
                    })
                  }
                  className={`fajr-press flex min-h-12 w-full items-center gap-3 rounded-[16px] px-3 py-2 text-start transition-colors duration-150 ${
                    on ? "bg-[var(--pending)]/45 ring-2 ring-[var(--amber)]" : "hover:bg-[var(--paper)]"
                  }`}
                >
                  <span
                    className={`grid h-6 w-6 shrink-0 place-items-center rounded-full border-2 transition-colors duration-150 ${
                      on ? "border-[var(--night)] bg-[var(--night)] text-[var(--amber)]" : "border-[var(--border)]"
                    }`}
                  >
                    {on ? <Check className="h-3.5 w-3.5" /> : null}
                  </span>
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-sm font-bold">{s.name}</span>
                    <span className="block text-xs text-[var(--dusk)]">
                      {s.mosque?.name ?? "—"} {s.short_code ? `· ${s.short_code}` : ""}
                    </span>
                  </span>
                </button>
              );
            })}
          </div>

          <div className="mt-5 grid gap-4 sm:grid-cols-2">
            <div className="space-y-1.5">
              <span className="text-[13px] font-bold text-[var(--dusk)]">النوع</span>
              <Segmented
                value={deduct ? "minus" : "plus"}
                onChange={(v) => setDeduct(v === "minus")}
                options={[
                  { value: "plus", label: "منح" },
                  { value: "minus", label: "خصم" },
                ]}
              />
            </div>
            <Stepper label="عدد النقاط" value={points} min={1} max={1000} onChange={setPoints} />
          </div>
          <div className="mt-4 flex flex-wrap gap-2">
            {CATEGORIES.map((c) => (
              <button
                key={c.key}
                type="button"
                onClick={() => setCategory(c.key)}
                aria-pressed={category === c.key}
                className={`fajr-press min-h-10 rounded-full px-4 text-[13px] font-bold transition-colors duration-150 ${
                  category === c.key ? "bg-[var(--night)] text-[var(--ivory)]" : "bg-[var(--paper)] text-[var(--dusk)]"
                }`}
              >
                {c.label}
              </button>
            ))}
          </div>
          <label htmlFor="points-reason-input" className="sr-only">
            سبب التعديل اليدوي للنقاط
          </label>
          <input
            id="points-reason-input"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            placeholder="السبب كما سيراه الطالب، مثلاً: فاز بمسابقة الحفظ"
            maxLength={255}
            className="mt-4 h-12 w-full rounded-full bg-[var(--paper)] px-4 text-sm outline-none placeholder:text-[var(--dusk)] focus:ring-2 focus:ring-[var(--amber)]"
          />
          <button
            type="button"
            onClick={submit}
            disabled={busy}
            className={`fajr-press mt-4 inline-flex min-h-12 w-full items-center justify-center gap-2 rounded-full text-sm font-bold disabled:opacity-60 ${
              deduct ? "bg-[var(--crimson)] text-white" : "bg-[var(--amber)] text-[var(--night)]"
            }`}
          >
            {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : deduct ? <Minus className="h-4 w-4" /> : <Gift className="h-4 w-4" />}
            {deduct ? "خصم" : "منح"} {points} نقطة {selected.size ? `لـ ${selected.size} طالب` : ""}
          </button>
        </div>
      </div>

      <div className="space-y-4">
        <h3 className="text-lg">آخر التعديلات</h3>
        <div className="space-y-2">
          {list.length === 0 ? <EmptyCard text="لا توجد تعديلات يدوية بعد." /> : null}
          {list.slice(0, 40).map((a, i) => (
            <div
              key={a.id}
              className="fajr-pop-in flex items-center gap-3 rounded-[20px] bg-[var(--ivory)] p-3"
              style={{ animationDelay: `${Math.min(i, 8) * 35}ms` }}
            >
              <span
                className={`tabular-nums grid h-11 min-w-11 shrink-0 place-items-center rounded-full px-2 text-sm font-bold ${
                  a.points > 0 ? "bg-[var(--present)]" : "bg-[var(--action-needed)]"
                }`}
              >
                {a.points > 0 ? `+${a.points}` : `−${Math.abs(a.points)}`}
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-sm font-bold">{a.student?.name ?? `#${a.student_id}`}</span>
                <span className="block truncate text-xs text-[var(--dusk)]">
                  {a.reason} · {a.actor?.name ?? "—"}
                </span>
              </span>
              <button
                type="button"
                onClick={() => revert(a.id)}
                disabled={reverting === a.id}
                aria-label="تراجع عن هذا التعديل"
                className="fajr-press grid h-11 w-11 shrink-0 place-items-center rounded-full text-[var(--dusk)] hover:bg-[var(--paper)]"
              >
                {reverting === a.id ? <Loader2 className="h-4 w-4 animate-spin" /> : <Undo2 className="h-4 w-4" />}
              </button>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}
