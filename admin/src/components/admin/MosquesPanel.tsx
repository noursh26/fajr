"use client";

import dynamic from "next/dynamic";
import { useEffect, useMemo, useState } from "react";
import {
  Building2,
  Clock,
  FlaskConical,
  MapPin,
  Pencil,
  Plus,
  Square,
  Trash2,
  Users,
} from "lucide-react";
import { fajrApi, MosqueImpact, MosqueItem, MosquePayload } from "@/lib/api";
import { ActionButton, ConfirmDialog, Drawer, EmptyState, Field, Segmented, Skeleton, Toggle, useToast } from "./ui";
import type { LatLng } from "./MapPicker";

// Leaflet touches `window` on import: load both maps on the client only.
const MapPicker = dynamic(() => import("./MapPicker"), { ssr: false, loading: () => <Skeleton className="h-[360px]" /> });
const MosquesOverviewMap = dynamic(() => import("./MapPicker").then((m) => m.MosquesOverviewMap), {
  ssr: false,
  loading: () => <Skeleton className="h-[300px]" />,
});

export const CALC_METHODS: { value: string; label: string }[] = [
  { value: "JORDAN", label: "وزارة الأوقاف الأردنية" },
  { value: "MWL", label: "رابطة العالم الإسلامي" },
  { value: "MAKKAH", label: "أم القرى (مكة)" },
  { value: "EGYPT", label: "الهيئة المصرية العامة للمساحة" },
  { value: "KARACHI", label: "جامعة العلوم الإسلامية (كراتشي)" },
  { value: "ISNA", label: "أمريكا الشمالية (ISNA)" },
  { value: "GULF", label: "منطقة الخليج" },
  { value: "KUWAIT", label: "الكويت" },
  { value: "QATAR", label: "قطر" },
  { value: "DUBAI", label: "دبي" },
  { value: "TURKEY", label: "رئاسة الشؤون الدينية التركية" },
  { value: "MOROCCO", label: "المغرب" },
  { value: "ALGERIA", label: "الجزائر" },
  { value: "TUNISIA", label: "تونس" },
  { value: "FRANCE", label: "فرنسا (UOIF)" },
  { value: "SINGAPORE", label: "سنغافورة" },
  { value: "MOONSIGHTING", label: "Moonsighting Committee" },
];

const TIMEZONES = [
  "Asia/Amman",
  "Asia/Damascus",
  "Asia/Beirut",
  "Asia/Jerusalem",
  "Asia/Riyadh",
  "Asia/Baghdad",
  "Asia/Kuwait",
  "Asia/Qatar",
  "Asia/Dubai",
  "Africa/Cairo",
  "Europe/Istanbul",
  "Europe/Berlin",
  "Europe/London",
];

function timeOf(iso?: string) {
  if (!iso) return "—";
  // Server returns the mosque's local wall-clock time with its offset: show it as-is.
  const m = iso.match(/T(\d{2}):(\d{2})/);
  return m ? `${m[1]}:${m[2]}` : iso;
}

function useNow(intervalMs = 1000) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), intervalMs);
    return () => clearInterval(t);
  }, [intervalMs]);
  return now;
}

/* ====================================================================== */

export default function MosquesPanel({
  creating, onCreate, onDismiss,
  token,
  mosques,
  loading,
  onChanged,
}: {
  creating: boolean;
  onCreate: () => void;
  onDismiss: () => void;
  token: string;
  mosques: MosqueItem[];
  loading: boolean;
  onChanged: () => void;
}) {
  const toast = useToast();
  const [selectedId, setSelectedId] = useState<number | null>(null);
  const [selectedEdit, setEditing] = useState<MosqueItem | null>(null);
  const editing = creating ? "new" : selectedEdit;
  const closeEditor = () => { setEditing(null); if (creating) onDismiss(); };
  const [deleting, setDeleting] = useState<MosqueItem | null>(null);
  const [testing, setTesting] = useState<MosqueItem | null>(null);
  const [filter, setFilter] = useState("");

  const visible = useMemo(() => {
    const f = filter.trim();
    return f ? mosques.filter((m) => m.name.includes(f) || m.city.includes(f)) : mosques;
  }, [mosques, filter]);

  const mapItems = useMemo(
    () =>
      mosques.map((m) => ({
        id: m.id,
        name: m.name,
        lat: m.latitude,
        lng: m.longitude,
        radius: m.geofence_radius_m,
        test: Boolean(m.test_mode_active),
      })),
    [mosques]
  );

  return (
    <div className="space-y-5">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
        <input
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
          placeholder="تصفية بالاسم أو المدينة…"
          className="fajr-input sm:max-w-xs"
          aria-label="تصفية المساجد"
        />
        <button type="button" onClick={onCreate} className="fajr-btn fajr-btn-primary">
          <Plus className="h-4 w-4" />
          إضافة مسجد من الخريطة
        </button>
      </div>

      {mosques.length > 0 && <MosquesOverviewMap mosques={mapItems} selectedId={selectedId} onSelect={setSelectedId} />}

      {loading && mosques.length === 0 ? (
        <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
          {[0, 1, 2].map((i) => (
            <Skeleton key={i} className="h-56" />
          ))}
        </div>
      ) : mosques.length === 0 ? (
        <EmptyState
          icon={<Building2 className="h-6 w-6" />}
          title="لا توجد مساجد بعد"
          body="أضف أول مسجد بتحديد موقعه على الخريطة — سيظهر للطلاب فوراً في التسجيل."
          action={
            <button type="button" onClick={onCreate} className="fajr-btn fajr-btn-primary">
              <Plus className="h-4 w-4" /> إضافة مسجد
            </button>
          }
        />
      ) : (
        <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
          {visible.map((m) => (
            <MosqueCard
              key={m.id}
              mosque={m}
              selected={m.id === selectedId}
              onSelect={() => setSelectedId(m.id)}
              onEdit={() => setEditing(m)}
              onDelete={() => setDeleting(m)}
              onTest={() => setTesting(m)}
            />
          ))}
        </div>
      )}

      {editing && (
        <MosqueEditor
          token={token}
          mosque={editing === "new" ? null : editing}
          others={mosques.filter((m) => editing === "new" || m.id !== editing.id)}
          onClose={closeEditor}
          onSaved={(msg) => {
            toast("success", msg);
            closeEditor();
            onChanged();
          }}
        />
      )}

      {deleting && (
        <DeleteMosqueDialog
          token={token}
          mosque={deleting}
          onClose={() => setDeleting(null)}
          onDeleted={(msg) => {
            toast("success", msg);
            setDeleting(null);
            onChanged();
          }}
        />
      )}

      {testing && (
        <TestModeDrawer
          token={token}
          mosque={mosques.find((m) => m.id === testing.id) ?? testing}
          onClose={() => setTesting(null)}
          onChanged={onChanged}
        />
      )}
    </div>
  );
}

/* ====================================================================== */

function MosqueCard({
  mosque: m,
  selected,
  onSelect,
  onEdit,
  onDelete,
  onTest,
}: {
  mosque: MosqueItem;
  selected: boolean;
  onSelect: () => void;
  onEdit: () => void;
  onDelete: () => void;
  onTest: () => void;
}) {
  const w = m.today_fajr_window;
  return (
    <article
      onClick={onSelect}
      className={`fajr-card-lift fajr-pop-in relative cursor-pointer overflow-hidden rounded-[22px] border bg-[var(--ivory)] p-5 ${
        selected ? "border-[var(--accent-light)] ring-2 ring-[var(--amber)]/50" : "border-[var(--border)]"
      }`}
    >
      {m.test_mode_active && (
        <div className="absolute inset-x-0 top-0 flex items-center gap-2 bg-[var(--amber)] px-4 py-1.5 text-[11px] font-bold text-[var(--night)]">
          <span className="fajr-live-dot !bg-[var(--night)]" />
          وضع تجريبي يعمل الآن
        </div>
      )}
      <div className={`flex items-start justify-between gap-3 ${m.test_mode_active ? "mt-6" : ""}`}>
        <div className="min-w-0">
          <h3 className="font-display truncate text-lg text-[var(--night)]">{m.name}</h3>
          <p className="mt-0.5 flex items-center gap-1 text-xs text-[var(--dusk)]">
            <MapPin className="h-3.5 w-3.5" /> {m.city} · نطاق {m.geofence_radius_m} م
          </p>
        </div>
        <span className={`fajr-pill shrink-0 ${m.status === "active" ? "fajr-pill-present" : "fajr-pill-unrecorded"}`}>
          {m.status === "active" ? "فعّال" : "متوقف"}
        </span>
      </div>

      <dl className="mt-4 grid grid-cols-3 gap-2 text-center">
        {[
          { k: w?.is_test ? "بدء التجربة" : "الأذان", v: timeOf(w?.adhan_local) },
          { k: w?.is_test ? "نهاية التبكير" : "الإقامة", v: timeOf(w?.iqamah_local) },
          { k: "إغلاق النافذة", v: timeOf(w?.window_closes_local) },
        ].map((x) => (
          <div key={x.k} className="rounded-[14px] bg-[var(--paper)] px-2 py-2.5">
            <dt className="text-[10px] font-bold text-[var(--dusk)]">{x.k}</dt>
            <dd dir="ltr" className="tabular-nums mt-0.5 text-sm font-bold text-[var(--night)]">
              {x.v}
            </dd>
          </div>
        ))}
      </dl>

      <div className="mt-3 flex items-center gap-3 text-xs text-[var(--dusk)]">
        <span className="inline-flex items-center gap-1">
          <Users className="h-3.5 w-3.5" /> {m.students_count ?? 0} طالب
        </span>
        <span className="inline-flex items-center gap-1">
          <Clock className="h-3.5 w-3.5" /> {CALC_METHODS.find((c) => c.value === m.calc_method)?.label ?? m.calc_method}
        </span>
      </div>

      <div className="mt-4 grid grid-cols-3 gap-2" onClick={(e) => e.stopPropagation()}>
        <button type="button" onClick={onEdit} className="fajr-btn fajr-btn-ghost !px-2">
          <Pencil className="h-4 w-4" /> تعديل
        </button>
        <button type="button" onClick={onTest} className={`fajr-btn !px-2 ${m.test_mode_active ? "fajr-btn-primary" : "fajr-btn-ghost"}`}>
          <FlaskConical className="h-4 w-4" /> تجربة
        </button>
        <button type="button" onClick={onDelete} className="fajr-btn fajr-btn-ghost !px-2 !text-[var(--crimson)]">
          <Trash2 className="h-4 w-4" /> حذف
        </button>
      </div>
    </article>
  );
}

/* ====================================================================== */

function MosqueEditor({
  token,
  mosque,
  others,
  onClose,
  onSaved,
}: {
  token: string;
  mosque: MosqueItem | null;
  others: MosqueItem[];
  onClose: () => void;
  onSaved: (msg: string) => void;
}) {
  const [name, setName] = useState(mosque?.name ?? "");
  const [city, setCity] = useState(mosque?.city ?? "");
  const [point, setPoint] = useState<LatLng | null>(mosque ? { lat: mosque.latitude, lng: mosque.longitude } : null);
  const [radius, setRadius] = useState(mosque?.geofence_radius_m ?? 100);
  const [method, setMethod] = useState(mosque?.calc_method ?? "JORDAN");
  const [timezone, setTimezone] = useState(mosque?.timezone ?? "Asia/Amman");
  const [adhanOffset, setAdhanOffset] = useState(mosque?.adhan_offset_min ?? 0);
  const [iqamahOffset, setIqamahOffset] = useState(mosque?.iqamah_offset_min ?? 20);
  const [active, setActive] = useState((mosque?.status ?? "active") === "active");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [placeLabel, setPlaceLabel] = useState<string | null>(null);

  const othersOnMap = useMemo(() => others.map((o) => ({ id: o.id, name: o.name, lat: o.latitude, lng: o.longitude })), [others]);

  async function save() {
    const e: Record<string, string> = {};
    if (name.trim().length < 2) e.name = "اكتب اسم المسجد.";
    if (city.trim().length < 2) e.city = "اكتب المدينة (تُملأ تلقائياً عند اختيار الموقع).";
    if (!point) e.point = "حدّد موقع المسجد على الخريطة.";
    setErrors(e);
    if (Object.keys(e).length) throw new Error("invalid");

    const payload: MosquePayload = {
      name: name.trim(),
      city: city.trim(),
      latitude: point!.lat,
      longitude: point!.lng,
      geofence_radius_m: radius,
      calc_method: method,
      timezone,
      adhan_offset_min: adhanOffset,
      iqamah_offset_min: iqamahOffset,
      status: active ? "active" : "inactive",
    };
    try {
      if (mosque) {
        await fajrApi.updateMosqueFull(token, mosque.id, payload);
        onSaved(`تم حفظ تعديلات «${payload.name}».`);
      } else {
        await fajrApi.createMosqueFull(token, payload);
        onSaved(`تمت إضافة «${payload.name}» — يظهر الآن للطلاب.`);
      }
    } catch (err) {
      setErrors({ form: err instanceof Error ? err.message : "تعذّر الحفظ." });
      throw err;
    }
  }

  return (
    <Drawer
      open
      wide
      title={mosque ? `تعديل ${mosque.name}` : "إضافة مسجد جديد"}
      subtitle="اختر الموقع وأدخل بيانات المسجد وراجع المواقيت"
      onClose={onClose}
      footer={
        <div className="flex items-center justify-between gap-3">
          <p className="text-[11px] text-[var(--dusk)]">{errors.form ? <span className="font-bold text-[var(--crimson)]">{errors.form}</span> : "كل تعديل يُسجَّل في سجل التدقيق."}</p>
          <div className="flex gap-2">
            <button type="button" onClick={onClose} className="fajr-btn fajr-btn-ghost">
              إلغاء
            </button>
            <ActionButton onClick={save}>{mosque ? "حفظ التعديلات" : "إضافة المسجد"}</ActionButton>
          </div>
        </div>
      }
    >
      <div className="mosque-editor">
        <section className="space-y-3">
          <h3 className="text-sm font-bold text-[var(--night)]">١. موقع المسجد</h3>
          <MapPicker
            value={point}
            radius={radius}
            onChange={(p) => {
              setPoint(p);
              setErrors((x) => ({ ...x, point: "" }));
            }}
            onPlace={({ city: c, label }) => {
              if (c && !city) setCity(c);
              if (label) setPlaceLabel(label);
            }}
            others={othersOnMap}
          />
          {errors.point && <p className="fajr-shake-x text-[11px] font-bold text-[var(--crimson)]">{errors.point}</p>}
          {placeLabel && <p className="text-[11px] leading-5 text-[var(--dusk)]">{placeLabel}</p>}
          <Field label={`نطاق التسجيل حول المسجد: ${radius} متر`} hint="يجب أن يكون الطالب داخل هذه الدائرة ليُقبل تسجيله. 80–150 م مناسب لمعظم المساجد.">
            <input type="range" min={30} max={500} step={10} value={radius} onChange={(e) => setRadius(+e.target.value)} className="w-full accent-[var(--accent-light)]" />
          </Field>
        </section>

        <section className="grid gap-4 sm:grid-cols-2">
          <h3 className="text-sm font-bold text-[var(--night)] sm:col-span-2">٢. البيانات</h3>
          <Field label="اسم المسجد" error={errors.name}>
            <input value={name} onChange={(e) => setName(e.target.value)} className="fajr-input" aria-invalid={Boolean(errors.name)} placeholder="مسجد أبي بكر الصديق" />
          </Field>
          <Field label="المدينة" error={errors.city}>
            <input value={city} onChange={(e) => setCity(e.target.value)} className="fajr-input" aria-invalid={Boolean(errors.city)} />
          </Field>
        </section>

        <section className="grid gap-4 sm:grid-cols-2">
          <h3 className="text-sm font-bold text-[var(--night)] sm:col-span-2">٣. المواقيت</h3>
          <Field label="طريقة حساب الفجر">
            <select value={method} onChange={(e) => setMethod(e.target.value)} className="fajr-input">
              {CALC_METHODS.map((c) => (
                <option key={c.value} value={c.value}>
                  {c.label}
                </option>
              ))}
            </select>
          </Field>
          <Field label="المنطقة الزمنية">
            <select value={timezone} onChange={(e) => setTimezone(e.target.value)} className="fajr-input" dir="ltr">
              {TIMEZONES.map((t) => (
                <option key={t}>{t}</option>
              ))}
            </select>
          </Field>
          <Stepper label="تعديل وقت الأذان (دقائق)" hint="إذا كان أذان المسجد يختلف عن الحساب" value={adhanOffset} min={-15} max={15} onChange={setAdhanOffset} />
          <Stepper label="الإقامة بعد الأذان (دقائق)" hint="من يحضر قبل الإقامة يحصل على نقاط التبكير" value={iqamahOffset} min={5} max={45} onChange={setIqamahOffset} />
          <div className="sm:col-span-2">
            <Toggle checked={active} onChange={setActive} label={active ? "المسجد فعّال ويظهر للطلاب" : "المسجد متوقف مؤقتاً"} />
          </div>
        </section>
      </div>
    </Drawer>
  );
}

function Stepper({ label, hint, value, min, max, onChange }: { label: string; hint?: string; value: number; min: number; max: number; onChange: (v: number) => void }) {
  return (
    <Field label={label} hint={hint}>
      <div className="flex items-center gap-2">
        <button type="button" onClick={() => onChange(Math.max(min, value - 1))} className="fajr-btn fajr-btn-ghost !w-11 !px-0" aria-label="إنقاص">
          −
        </button>
        <span key={value} className="fajr-pop-in tabular-nums flex-1 rounded-[14px] bg-[var(--ivory)] py-2.5 text-center text-base font-bold">
          {value > 0 ? `+${value}` : value}
        </span>
        <button type="button" onClick={() => onChange(Math.min(max, value + 1))} className="fajr-btn fajr-btn-ghost !w-11 !px-0" aria-label="زيادة">
          +
        </button>
      </div>
    </Field>
  );
}

/* ====================================================================== */

function DeleteMosqueDialog({
  token,
  mosque,
  onClose,
  onDeleted,
}: {
  token: string;
  mosque: MosqueItem;
  onClose: () => void;
  onDeleted: (msg: string) => void;
}) {
  const [impact, setImpact] = useState<MosqueImpact | null>(null);
  const [mode, setMode] = useState<"move" | "unassign" | "delete">("move");
  const [target, setTarget] = useState<string>("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    fajrApi
      .getMosqueImpact(token, mosque.id)
      .then((r) => {
        setImpact(r);
        if (r.students + r.coordinators === 0) setMode("unassign");
        if (r.other_mosques[0]) setTarget(String(r.other_mosques[0].id));
      })
      .catch((e) => setError(e instanceof Error ? e.message : "تعذّر تحميل التفاصيل."));
  }, [token, mosque.id]);

  const members = impact ? impact.students + impact.coordinators : 0;
  const canMove = (impact?.other_mosques.length ?? 0) > 0;

  async function confirm(typed: string) {
    setBusy(true);
    setError(null);
    try {
      const r = await fajrApi.deleteMosque(token, mosque.id, {
        members: mode,
        target_mosque_id: mode === "move" ? Number(target) : undefined,
        confirm_name: typed,
      });
      onDeleted(
        mode === "move"
          ? `حُذف المسجد ونُقل ${r.members} حساباً مع سجلاتهم.`
          : mode === "delete"
            ? `حُذف المسجد و${r.members} حساباً نهائياً.`
            : `حُذف المسجد، وبقيت ${r.members} حسابات بدون مسجد.`
      );
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذّر الحذف.");
      setBusy(false);
    }
  }

  return (
    <ConfirmDialog
      open
      title={`حذف ${mosque.name}`}
      body={
        impact ? (
          <>
            يضم المسجد <strong>{impact.students}</strong> طالباً و<strong>{impact.coordinators}</strong> مشرفاً و<strong>{impact.checkins}</strong> سجل حضور.
          </>
        ) : (
          "جارٍ حساب ما سيتأثر…"
        )
      }
      confirmLabel="حذف المسجد"
      confirmText={mosque.name}
      busy={busy}
      onConfirm={confirm}
      onClose={onClose}
    >
      {impact && members > 0 && (
        <div className="space-y-3">
          <Segmented
            ariaLabel="ماذا يحدث للطلاب والمشرفين"
            value={mode}
            onChange={setMode}
            options={[
              ...(canMove ? [{ value: "move" as const, label: "نقلهم" }] : []),
              { value: "unassign", label: "إبقاؤهم بلا مسجد" },
              { value: "delete", label: "حذفهم" },
            ]}
          />
          <p className="text-xs leading-6 text-[var(--dusk)]">
            {mode === "move"
              ? "ينتقل الطلاب والمشرفون إلى المسجد المختار مع كل سجلات حضورهم ونقاطهم."
              : mode === "unassign"
                ? "تبقى الحسابات لكن تُحذف سجلات الحضور في هذا المسجد، ويختار كل طالب مسجداً جديداً لاحقاً."
                : "تُحذف حسابات هذا المسجد وكل بياناتها نهائياً. لا يمكن التراجع."}
          </p>
          {mode === "move" && (
            <select value={target} onChange={(e) => setTarget(e.target.value)} className="fajr-input" aria-label="المسجد الذي ينتقلون إليه">
              {impact.other_mosques.map((o) => (
                <option key={o.id} value={o.id}>
                  {o.name} — {o.city}
                </option>
              ))}
            </select>
          )}
        </div>
      )}
      {error && <p className="fajr-shake-x mt-3 text-xs font-bold text-[var(--crimson)]">{error}</p>}
    </ConfirmDialog>
  );
}

/* ====================================================================== */

const DURATIONS = [10, 20, 30, 60];

function TestModeDrawer({
  token,
  mosque,
  onClose,
  onChanged,
}: {
  token: string;
  mosque: MosqueItem;
  onClose: () => void;
  onChanged: () => void;
}) {
  const toast = useToast();
  const now = useNow();
  const [minutes, setMinutes] = useState(20);
  // The API answer is shown immediately; once the parent reloads, its fresh object wins again.
  const [override, setOverride] = useState<{ src: MosqueItem; value: MosqueItem } | null>(null);
  const local = override && override.src === mosque ? override.value : mosque;
  const setLocal = (value: MosqueItem) => setOverride({ src: mosque, value });

  const start = local.test_mode_started_at ? Date.parse(local.test_mode_started_at) : 0;
  const end = local.test_mode_until ? Date.parse(local.test_mode_until) : 0;
  const active = Boolean(local.test_mode_active) && end > now;
  const total = Math.max(1, end - start);
  const left = Math.max(0, end - now);
  const progress = active ? left / total : 0;
  const earlyLeft = Math.max(0, start + total / 2 - now);
  const mm = String(Math.floor(left / 60000)).padStart(2, "0");
  const ss = String(Math.floor((left % 60000) / 1000)).padStart(2, "0");

  async function begin() {
    const r = await fajrApi.startTestMode(token, mosque.id, minutes);
    setLocal(r.mosque);
    toast("success", `بدأ الوضع التجريبي لـ ${minutes} دقيقة — افتح التطبيق واسحب للتحديث.`);
    onChanged();
  }
  async function stop(purge: boolean) {
    const r = await fajrApi.stopTestMode(token, mosque.id, purge);
    setLocal(r.mosque);
    toast("success", purge ? `انتهت التجربة وحُذف ${r.purged_checkins} تسجيلاً تجريبياً.` : "انتهت التجربة. سجلاتها محفوظة ومعلَّمة «تجريبي».");
    onChanged();
  }
  async function purge() {
    const r = await fajrApi.purgeTestCheckins(token, mosque.id);
    toast(r.purged_checkins ? "success" : "info", r.purged_checkins ? `حُذف ${r.purged_checkins} تسجيلاً تجريبياً وأعيد حساب النقاط.` : "لا توجد تسجيلات تجريبية.");
    onChanged();
  }

  const R = 70;
  const C = 2 * Math.PI * R;

  return (
    <Drawer open title={`الوضع التجريبي · ${mosque.name}`} subtitle="جرّب التسجيل الآن بدل انتظار الفجر" onClose={onClose}>
      <div className="space-y-6">
        <div className="relative overflow-hidden rounded-[22px] bg-[var(--night)] p-6 text-[var(--ivory)]">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src="/brand/dawn-milestone-lantern.jpg" alt="" className="absolute inset-0 h-full w-full object-cover opacity-25" />
          <div className="relative flex flex-col items-center gap-3 text-center">
            <svg width="168" height="168" viewBox="0 0 168 168" role="img" aria-label={active ? `متبقٍ ${mm}:${ss}` : "التجربة متوقفة"}>
              <circle cx="84" cy="84" r={R} fill="none" stroke="rgba(255,242,216,0.15)" strokeWidth="10" />
              <circle
                cx="84"
                cy="84"
                r={R}
                fill="none"
                stroke="var(--amber)"
                strokeWidth="10"
                strokeLinecap="round"
                strokeDasharray={C}
                strokeDashoffset={C * (1 - progress)}
                transform="rotate(-90 84 84)"
                style={{ transition: "stroke-dashoffset 1s linear" }}
              />
              <text x="84" y="80" textAnchor="middle" fill="var(--ivory)" fontSize="30" fontWeight="700" fontFamily="monospace">
                {active ? `${mm}:${ss}` : "--:--"}
              </text>
              <text x="84" y="106" textAnchor="middle" fill="var(--muted-dark)" fontSize="12">
                {active ? "متبقٍ" : "متوقف"}
              </text>
            </svg>
            {active ? (
              <div className="flex items-center gap-2 text-sm font-bold">
                <span className="fajr-live-dot" />
                {earlyLeft > 0 ? `نقاط التبكير متاحة لمدة ${Math.ceil(earlyLeft / 60000)} د` : "انتهى وقت التبكير — التسجيل ما زال مفتوحاً"}
              </div>
            ) : (
              <p className="max-w-xs text-sm leading-7 text-[var(--muted-dark)]">
                تفتح التجربة نافذة تسجيل حقيقية الآن لهذا المسجد فقط. كل تسجيل خلالها يُعلَّم «تجريبي» ويمكن حذفه بضغطة.
              </p>
            )}
          </div>
        </div>

        {!active ? (
          <div className="space-y-3">
            <div className="text-xs font-bold text-[var(--night)]">مدة التجربة</div>
            <div className="grid grid-cols-4 gap-2">
              {DURATIONS.map((d) => (
                <button
                  key={d}
                  type="button"
                  onClick={() => setMinutes(d)}
                  aria-pressed={minutes === d}
                  className={`fajr-btn !px-0 ${minutes === d ? "fajr-btn-dark" : "fajr-btn-ghost"}`}
                >
                  {d} د
                </button>
              ))}
            </div>
            <ActionButton onClick={begin} className="w-full" icon={<FlaskConical className="h-4 w-4" />}>
              ابدأ التجربة الآن
            </ActionButton>
          </div>
        ) : (
          <div className="grid gap-2">
            <ActionButton onClick={() => stop(true)} variant="dark" icon={<Square className="h-4 w-4" />}>
              إنهاء التجربة وحذف سجلاتها
            </ActionButton>
            <ActionButton onClick={() => stop(false)} variant="ghost">
              إنهاء التجربة مع إبقاء السجلات
            </ActionButton>
          </div>
        )}

        <ol className="space-y-2 rounded-[18px] bg-[var(--ivory)] p-4 text-xs leading-6 text-[var(--dusk)]">
          <li>١. اضغط «ابدأ التجربة».</li>
          <li>٢. في التطبيق: اسحب الشاشة للأسفل للتحديث — تظهر شارة «وضع تجريبي» وتفتح النافذة.</li>
          <li>٣. سجّل حضورك من داخل نطاق المسجد ({mosque.geofence_radius_m} م).</li>
          <li>٤. راقب النتيجة في «سجلات الحضور» — ثم احذف سجلات التجربة.</li>
        </ol>

        <ActionButton onClick={purge} variant="ghost" className="w-full" icon={<Trash2 className="h-4 w-4" />}>
          حذف كل السجلات التجريبية لهذا المسجد
        </ActionButton>
      </div>
    </Drawer>
  );
}
