"use client";

import { useMemo, useState } from "react";
import { CalendarPlus, Search, Trash2 } from "lucide-react";
import { CampaignItem, CheckinExplorerItem, fajrApi, UserItem } from "@/lib/api";
import { ActionButton, ConfirmDialog, Drawer, Field, Segmented, Toggle, useToast } from "./ui";

function todayLocal(): string {
  const d = new Date();
  const tz = d.getTimezoneOffset() * 60000;
  return new Date(d.getTime() - tz).toISOString().slice(0, 10);
}

/** Record attendance by hand (dead phone, forgot to scan...) — approved immediately. */
export function AddCheckinDrawer({
  token,
  users,
  onClose,
  onSaved,
}: {
  token: string;
  users: UserItem[];
  onClose: () => void;
  onSaved: () => void;
}) {
  const toast = useToast();
  const [query, setQuery] = useState("");
  const [student, setStudent] = useState<UserItem | null>(null);
  const [date, setDate] = useState(todayLocal());
  const [early, setEarly] = useState(false);
  const [reason, setReason] = useState("");
  const [error, setError] = useState<string | null>(null);

  const matches = useMemo(() => {
    const q = query.trim();
    const pool = users.filter((u) => u.role !== "super_admin");
    return (q ? pool.filter((u) => u.name.includes(q) || u.username?.includes(q) || u.short_code === q) : pool).slice(0, 8);
  }, [users, query]);

  async function save() {
    setError(null);
    if (!student) {
      setError("اختر الطالب أولاً.");
      throw new Error("invalid");
    }
    if (reason.trim().length < 3) {
      setError("اكتب سبب الإضافة اليدوية (يظهر في سجل التدقيق).");
      throw new Error("invalid");
    }
    try {
      await fajrApi.createCheckin(token, { student_id: student.id, fajr_date: date, is_early: early, reason: reason.trim() });
      toast("success", `سُجّل حضور ${student.name} ليوم ${date} وأعيد حساب نقاطه.`);
      onSaved();
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذّر الحفظ.");
      throw e;
    }
  }

  return (
    <Drawer
      open
      title="إضافة حضور يدوياً"
      subtitle="يُعتمد فوراً كقرار إداري ويُحسب في النقاط"
      onClose={onClose}
      footer={
        <div className="flex items-center justify-between gap-3">
          <span className="text-[11px] font-bold text-[var(--crimson)]">{error}</span>
          <ActionButton onClick={save} icon={<CalendarPlus className="h-4 w-4" />}>
            تسجيل الحضور
          </ActionButton>
        </div>
      }
    >
      <div className="space-y-5">
        <Field label="الطالب">
          {student ? (
            <div className="fajr-pop-in flex items-center justify-between rounded-[14px] bg-[var(--night)] px-4 py-3 text-[var(--ivory)]">
              <span className="font-bold">{student.name}</span>
              <button type="button" onClick={() => setStudent(null)} className="text-xs text-[var(--amber)] underline underline-offset-4">
                تغيير
              </button>
            </div>
          ) : (
            <div className="space-y-2">
              <div className="relative">
                <Search className="pointer-events-none absolute inset-y-0 my-auto h-4 w-4 text-[var(--dusk)]" style={{ insetInlineStart: 14 }} />
                <input autoFocus className="fajr-input" style={{ paddingInlineStart: 38 }} value={query} onChange={(e) => setQuery(e.target.value)} placeholder="اسم الطالب أو رمزه" />
              </div>
              <ul className="max-h-64 overflow-y-auto rounded-[14px] bg-[var(--ivory)] p-1">
                {matches.map((u) => (
                  <li key={u.id}>
                    <button type="button" onClick={() => setStudent(u)} className="flex w-full items-center justify-between rounded-[10px] px-3 py-2 text-start text-sm hover:bg-[var(--sand-panel)]">
                      <span className="font-bold">{u.name}</span>
                      <span className="text-[11px] text-[var(--dusk)]">{u.mosque?.name}</span>
                    </button>
                  </li>
                ))}
                {matches.length === 0 && <li className="px-3 py-4 text-center text-xs text-[var(--dusk)]">لا نتائج</li>}
              </ul>
            </div>
          )}
        </Field>
        <Field label="التاريخ">
          <input type="date" className="fajr-input" dir="ltr" max={todayLocal()} value={date} onChange={(e) => setDate(e.target.value)} />
        </Field>
        <Toggle checked={early} onChange={setEarly} label="حضر قبل الإقامة (نقاط التبكير)" />
        <Field label="السبب" hint="مثال: هاتفه كان مطفأ وشهد المشرف حضوره">
          <textarea rows={3} className="fajr-input" value={reason} onChange={(e) => setReason(e.target.value)} />
        </Field>
      </div>
    </Drawer>
  );
}

const STATUS_OPTIONS = [
  { value: "approved", label: "حاضر" },
  { value: "pending_review", label: "مراجعة" },
  { value: "rejected", label: "مرفوض" },
] as const;

/** Change the decision on one check-in, or delete it. */
export function EditCheckinDrawer({
  token,
  checkin,
  onClose,
  onSaved,
}: {
  token: string;
  checkin: CheckinExplorerItem;
  onClose: () => void;
  onSaved: () => void;
}) {
  const toast = useToast();
  const initial = (["approved", "pending_review", "rejected"] as const).find((s) => s === checkin.status) ?? (checkin.status === "provisional_approved" ? "approved" : "pending_review");
  const [status, setStatus] = useState<(typeof STATUS_OPTIONS)[number]["value"]>(initial);
  const [early, setEarly] = useState(checkin.is_early);
  const [reason, setReason] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [busy, setBusy] = useState(false);

  async function save() {
    if (reason.trim().length < 3) {
      setError("اكتب سبب التعديل.");
      throw new Error("invalid");
    }
    try {
      await fajrApi.updateCheckin(token, checkin.id, { status, is_early: early, reason: reason.trim() });
      toast("success", "حُفظ القرار وأعيد حساب النقاط.");
      onSaved();
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذّر الحفظ.");
      throw e;
    }
  }

  async function remove() {
    setBusy(true);
    try {
      await fajrApi.deleteCheckin(token, checkin.id);
      toast("success", "حُذف سجل الحضور وأعيد حساب النقاط.");
      onSaved();
      onClose();
    } catch (e) {
      toast("error", e instanceof Error ? e.message : "تعذّر الحذف.");
      setBusy(false);
    }
  }

  return (
    <Drawer
      open
      title={`سجل ${checkin.student?.name ?? ""}`}
      subtitle={`${String(checkin.fajr_date).slice(0, 10)} · ${checkin.checked_in_mosque?.name ?? ""}${checkin.is_test ? " · تجريبي" : ""}`}
      onClose={onClose}
      footer={
        <div className="flex items-center justify-between gap-3">
          <button type="button" onClick={() => setConfirmDelete(true)} className="fajr-btn fajr-btn-ghost !text-[var(--crimson)]">
            <Trash2 className="h-4 w-4" /> حذف السجل
          </button>
          <ActionButton onClick={save}>حفظ القرار</ActionButton>
        </div>
      }
    >
      <div className="space-y-5">
        <Field label="الحالة">
          <Segmented ariaLabel="حالة الحضور" value={status} onChange={setStatus} options={[...STATUS_OPTIONS]} />
        </Field>
        <Toggle checked={early} onChange={setEarly} label="مبكر (قبل الإقامة)" />
        <Field label="سبب التعديل" error={error ?? undefined}>
          <textarea rows={3} className="fajr-input" value={reason} onChange={(e) => setReason(e.target.value)} aria-invalid={Boolean(error)} />
        </Field>
        <dl className="grid grid-cols-2 gap-2 rounded-[18px] bg-[var(--ivory)] p-4 text-xs text-[var(--dusk)]">
          <dt>الثقة</dt>
          <dd className="tabular-nums text-end font-bold text-[var(--night)]">{Math.round(checkin.confidence_score * 100)}%</dd>
          <dt>الشهود</dt>
          <dd className="text-end font-bold text-[var(--night)]">{checkin.witnesses?.length ?? 0}</dd>
          <dt>النقاط الحالية</dt>
          <dd className="tabular-nums text-end font-bold text-[var(--night)]">{checkin.points_awarded}</dd>
        </dl>
      </div>
      <ConfirmDialog
        open={confirmDelete}
        title="حذف سجل الحضور"
        body="يُحذف السجل وشهاداته نهائياً، وتُعاد حسبة نقاط الطالب وتتابعه."
        confirmLabel="حذف"
        busy={busy}
        onConfirm={remove}
        onClose={() => setConfirmDelete(false)}
      />
    </Drawer>
  );
}

/** Start a new season / campaign. */
export function CreateCampaignDrawer({ token, onClose, onSaved }: { token: string; onClose: () => void; onSaved: () => void }) {
  const toast = useToast();
  const [name, setName] = useState("");
  const [starts, setStarts] = useState(todayLocal());
  const [ends, setEnds] = useState(() => {
    const d = new Date();
    d.setDate(d.getDate() + 40);
    return d.toISOString().slice(0, 10);
  });
  const [minutes,setMinutes] = useState("45");
  const [activate, setActivate] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function save() {
    setError(null);
    try {
      await fajrApi.createCampaign(token, { checkin_window_minutes:Number(minutes), name: name.trim(), starts_at: starts, ends_at: ends, status: activate ? "active" : "draft" });
      toast("success", activate ? `بدأت حملة «${name}» وأُرشفت الحملة السابقة.` : `أُنشئت حملة «${name}» كمسودة.`);
      onSaved();
      onClose();
    } catch (e) {
      setError(e instanceof Error ? e.message : "تعذّر الإنشاء.");
      throw e;
    }
  }

  return (
    <Drawer
      open
      title="حملة جديدة"
      onClose={onClose}
      footer={
        <div className="flex items-center justify-between gap-3">
          <span className="text-[11px] font-bold text-[var(--crimson)]">{error}</span>
          <ActionButton onClick={save} disabled={name.trim().length < 2 || !Number.isInteger(Number(minutes)) || +minutes<15 || +minutes>60}>
            إنشاء الحملة
          </ActionButton>
        </div>
      }
    >
      <div className="space-y-5">
        <Field label="مدة التسجيل بعد أذان الفجر (15 إلى 60 دقيقة)">
          <input type="number" dir="ltr" min={15} max={60} required className="fajr-input" value={minutes} onChange={(e)=>setMinutes(e.target.value)}/>
        </Field>
        <Field label="اسم الحملة">
          <input autoFocus className="fajr-input" value={name} onChange={(e) => setName(e.target.value)} placeholder="فجر الشتاء ١٤٤٨" />
        </Field>
        <div className="grid grid-cols-2 gap-3">
          <Field label="تبدأ">
            <input type="date" dir="ltr" className="fajr-input" value={starts} onChange={(e) => setStarts(e.target.value)} />
          </Field>
          <Field label="تنتهي">
            <input type="date" dir="ltr" className="fajr-input" value={ends} min={starts} onChange={(e) => setEnds(e.target.value)} />
          </Field>
        </div>
        <Toggle checked={activate} onChange={setActivate} label="تفعيلها الآن (تُؤرشف الحملة الحالية)" />
      </div>
    </Drawer>
  );
}

export function DeleteCampaignDialog({
  token,
  campaign,
  onClose,
  onDeleted,
}: {
  token: string;
  campaign: CampaignItem;
  onClose: () => void;
  onDeleted: () => void;
}) {
  const toast = useToast();
  const [busy, setBusy] = useState(false);
  return (
    <ConfirmDialog
      open
      title={`حذف حملة ${campaign.name}`}
      body="تُحذف الحملة مع كل سجلات حضورها ونقاطها وقواعدها وطلبات الأعذار. لا يمكن التراجع — للإيقاف المؤقت استخدم «أرشفة» بدلاً من الحذف."
      confirmLabel="حذف الحملة"
      confirmText={campaign.name}
      busy={busy}
      onClose={onClose}
      onConfirm={async (typed) => {
        setBusy(true);
        try {
          await fajrApi.deleteCampaign(token, campaign.id, typed);
          toast("success", `حُذفت حملة «${campaign.name}».`);
          onDeleted();
          onClose();
        } catch (e) {
          toast("error", e instanceof Error ? e.message : "تعذّر الحذف.");
          setBusy(false);
        }
      }}
    />
  );
}
