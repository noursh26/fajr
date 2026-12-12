"use client";

import { useEffect, useState } from "react";
import { KeyRound, LogOut, ScanFace, ShieldCheck, Trash2, UserRound } from "lucide-react";
import { fajrApi, MosqueItem, UserDetail, UserPatch } from "@/lib/api";
import { ActionButton, ConfirmDialog, Drawer, Field, Segmented, Skeleton, Toggle, useToast } from "./ui";

const AGE_OPTIONS = [
  { value: "child", label: "ابتدائي" },
  { value: "middle", label: "إعدادي" },
  { value: "high", label: "ثانوي" },
  { value: "adult", label: "بالغ" },
] as const;

const STATUS_LABEL: Record<string, { label: string; cls: string }> = {
  approved: { label: "حاضر", cls: "fajr-pill-present" },
  provisional_approved: { label: "حاضر", cls: "fajr-pill-present" },
  awaiting_quorum: { label: "بانتظار تأييد", cls: "fajr-pill-pending" },
  pending_review: { label: "قيد المراجعة", cls: "fajr-pill-pending" },
  disputed: { label: "معترض عليه", cls: "fajr-pill-action" },
  rejected: { label: "مرفوض", cls: "fajr-pill-action" },
};

/** One place to change anything about an account. */
export default function UserDrawer({
  token,
  userId,
  mosques,
  currentAdminId,
  onClose,
  onChanged,
  onOpenTrust,
}: {
  token: string;
  userId: number;
  mosques: MosqueItem[];
  currentAdminId: number;
  onClose: () => void;
  onChanged: () => void;
  onOpenTrust?: () => void;
}) {
  const toast = useToast();
  const [detail, setDetail] = useState<UserDetail | null>(null);
  const [form, setForm] = useState<UserPatch>({});
  const [pin, setPin] = useState("");
  const [password, setPassword] = useState("");
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [confirm, setConfirm] = useState<null | "delete" | "face" | "revoke">(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let alive = true;
    fajrApi
      .getUser(token, userId)
      .then((d) => {
        if (!alive) return;
        setDetail(d);
        setForm({
          name: d.user.name,
          username: d.user.username,
          email: d.user.email ?? null,
          short_code: d.user.short_code,
          role: d.user.role === "super_admin" ? undefined : d.user.role,
          mosque_id: d.user.mosque_id,
          age_group: d.user.age_group,
          has_phone: d.user.has_phone,
          guardian_phone: d.user.guardian_phone ?? null,
          status: d.user.status === "active" ? "active" : "suspended",
        });
      })
      .catch((e) => toast("error", e instanceof Error ? e.message : "تعذّر تحميل الحساب."));
    return () => {
      alive = false;
    };
  }, [token, userId, toast]);

  const u = detail?.user;
  const isSelf = u?.id === currentAdminId;
  const isAdmin = u?.role === "super_admin";
  const isStudentForm = !isAdmin && (form.role ?? u?.role) === "student";
  const set = <K extends keyof UserPatch>(k: K, v: UserPatch[K]) => setForm((f) => ({ ...f, [k]: v }));

  async function save() {
    const e: Record<string, string> = {};
    if (!form.name || form.name.trim().length < 2) e.name = "الاسم مطلوب.";
    if (pin && !/^\d{4,6}$/.test(pin)) e.pin = "الرمز السري 4–6 أرقام.";
    if (password && password.length < 10) e.password = "كلمة المرور 10 أحرف على الأقل.";
    setErrors(e);
    if (Object.keys(e).length) throw new Error("invalid");

    const patch: UserPatch = { ...form };
    if (isAdmin) delete patch.role;
    if (isSelf) {
      delete patch.status;
      delete patch.role;
    }
    if (pin) patch.pin = pin;
    if (password) patch.password = password;
    try {
      await fajrApi.updateUser(token, userId, patch);
      toast("success", pin || password ? "حُفظ الحساب وأُعيد ضبط بيانات الدخول — سيحتاج لتسجيل الدخول من جديد." : "حُفظت التعديلات.");
      setPin("");
      setPassword("");
      onChanged();
    } catch (err) {
      const msg = err instanceof Error ? err.message : "تعذّر الحفظ.";
      setErrors({ form: msg });
      throw err;
    }
  }

  async function runConfirm() {
    if (!confirm) return;
    setBusy(true);
    try {
      if (confirm === "delete") {
        await fajrApi.deleteUser(token, userId);
        toast("success", `حُذف حساب «${u?.name}» نهائياً.`);
        onChanged();
        onClose();
        return;
      }
      if (confirm === "face") {
        await fajrApi.clearBiometric(token, userId);
        toast("success", "حُذفت بصمة الوجه — يستطيع تسجيلها من جديد في التطبيق.");
      }
      if (confirm === "revoke") {
        const r = await fajrApi.revokeSessions(token, userId);
        toast("success", `سُجّل الخروج من ${r.tokens} جلسة، وفُصل ${r.devices} جهاز، وأُلغي ${r.passkeys} مفتاح مرور.`);
      }
      const d = await fajrApi.getUser(token, userId);
      setDetail(d);
      onChanged();
      setConfirm(null);
    } catch (e) {
      toast("error", e instanceof Error ? e.message : "تعذّر التنفيذ.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <Drawer
      open
      wide
      title={u ? u.name : "جارٍ التحميل…"}
      subtitle={u ? `${u.username ? "@" + u.username : "بلا اسم مستخدم"} · رمز ${u.short_code ?? "—"}` : undefined}
      onClose={onClose}
      footer={
        <div className="flex items-center justify-between gap-3">
          <p className="min-w-0 truncate text-[11px] text-[var(--dusk)]">
            {errors.form ? <span className="font-bold text-[var(--crimson)]">{errors.form}</span> : "كل تعديل موقّع في سجل التدقيق."}
          </p>
          <ActionButton onClick={save} disabled={!detail}>
            حفظ التعديلات
          </ActionButton>
        </div>
      }
    >
      {!detail || !u ? (
        <div className="space-y-3">
          <Skeleton className="h-24" />
          <Skeleton className="h-40" />
          <Skeleton className="h-40" />
        </div>
      ) : (
        <div className="space-y-7">
          {/* Summary strip */}
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
            {[
              { k: "النقاط", v: detail.points?.total_points ?? 0 },
              { k: "أيام الحضور", v: detail.points?.approved_days ?? 0 },
              { k: "التتابع", v: detail.points?.current_streak ?? 0 },
              { k: "الثقة", v: `${Math.round((u.effective_trust_score ?? 0) * 100)}%` },
            ].map((s) => (
              <div key={s.k} className="rounded-[16px] bg-[var(--ivory)] px-3 py-3 text-center">
                <div className="text-[10px] font-bold text-[var(--dusk)]">{s.k}</div>
                <div className="tabular-nums font-display mt-0.5 text-xl text-[var(--night)]">{s.v}</div>
              </div>
            ))}
          </div>

          {u.is_locked && (
            <div className="fajr-pop-in rounded-[16px] bg-[var(--crimson-soft)] px-4 py-3 text-xs font-bold text-[var(--crimson)]">
              الحساب مقفل مؤقتاً بعد محاولات دخول خاطئة. «تسجيل الخروج من كل الأجهزة» أو إعادة ضبط الرمز يفكّ القفل.
            </div>
          )}

          <section className="grid gap-4 sm:grid-cols-2">
            <h3 className="flex items-center gap-2 text-sm font-bold sm:col-span-2">
              <UserRound className="h-4 w-4 text-[var(--accent-light)]" /> البيانات الأساسية
            </h3>
            <Field label="الاسم" error={errors.name}>
              <input className="fajr-input" value={form.name ?? ""} onChange={(e) => set("name", e.target.value)} aria-invalid={Boolean(errors.name)} />
            </Field>
            <Field label="اسم المستخدم" hint="أحرف إنجليزية وأرقام ونقطة">
              <input className="fajr-input" dir="ltr" value={form.username ?? ""} onChange={(e) => set("username", e.target.value || null)} />
            </Field>
            <Field label="المسجد">
              <select className="fajr-input" value={form.mosque_id ?? ""} onChange={(e) => set("mosque_id", e.target.value ? Number(e.target.value) : null)}>
                <option value="">— بدون مسجد —</option>
                {mosques.map((m) => (
                  <option key={m.id} value={m.id}>
                    {m.name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="رمز المسجد المختصر">
              <input className="fajr-input" dir="ltr" value={form.short_code ?? ""} onChange={(e) => set("short_code", e.target.value || null)} />
            </Field>
            {!isAdmin && (
              <div className="sm:col-span-2">
                <Field label="الدور">
                  <Segmented
                    ariaLabel="الدور"
                    value={form.role ?? "student"}
                    onChange={(v) => set("role", v)}
                    options={[
                      { value: "student", label: "طالب" },
                      { value: "coordinator", label: "مشرف / منسّق" },
                    ]}
                  />
                </Field>
              </div>
            )}
            {isStudentForm && (
              <>
            <div className="sm:col-span-2">
              <Field label="الفئة العمرية">
                <Segmented ariaLabel="الفئة العمرية" value={form.age_group ?? "middle"} onChange={(v) => set("age_group", v)} options={[...AGE_OPTIONS]} />
              </Field>
            </div>
            <Field label="هاتف ولي الأمر">
              <input className="fajr-input" dir="ltr" value={form.guardian_phone ?? ""} onChange={(e) => set("guardian_phone", e.target.value || null)} />
            </Field>
              </>
            )}
            <Field label="البريد الإلكتروني" hint="اختياري — للمشرفين">
              <input className="fajr-input" dir="ltr" type="email" value={form.email ?? ""} onChange={(e) => set("email", e.target.value || null)} />
            </Field>
            <div className="space-y-2 sm:col-span-2">
              {isStudentForm && <Toggle checked={Boolean(form.has_phone)} onChange={(v) => set("has_phone", v)} label="يملك هاتفاً خاصاً" />}
              {!isSelf && (
                <Toggle checked={form.status === "active"} onChange={(v) => set("status", v ? "active" : "suspended")} label={form.status === "active" ? "الحساب فعّال" : "الحساب موقوف (لا يستطيع الدخول)"} />
              )}
            </div>
          </section>

          <section className="grid gap-4 sm:grid-cols-2">
            <h3 className="flex items-center gap-2 text-sm font-bold sm:col-span-2">
              <KeyRound className="h-4 w-4 text-[var(--accent-light)]" /> بيانات الدخول
            </h3>
            {!isAdmin && (
              <Field label="رمز سري جديد (PIN)" hint={u.has_pin ? "اتركه فارغاً لإبقاء الرمز الحالي" : "لا يوجد رمز حالياً"} error={errors.pin}>
                <input className="fajr-input tracking-[0.4em]" dir="ltr" inputMode="numeric" maxLength={6} value={pin} onChange={(e) => setPin(e.target.value.replace(/\D/g, ""))} aria-invalid={Boolean(errors.pin)} />
              </Field>
            )}
            {(isAdmin || form.role === "coordinator") && (
              <Field label="كلمة مرور جديدة" hint="10 أحرف على الأقل" error={errors.password}>
                <input className="fajr-input" dir="ltr" type="password" autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} aria-invalid={Boolean(errors.password)} />
              </Field>
            )}
          </section>

          <section className="space-y-2">
            <h3 className="flex items-center gap-2 text-sm font-bold">
              <ShieldCheck className="h-4 w-4 text-[var(--accent-light)]" /> الأمان والأجهزة
            </h3>
            <div className="grid gap-2 rounded-[18px] bg-[var(--ivory)] p-4 text-xs text-[var(--dusk)] sm:grid-cols-3">
              <div>
                بصمة الوجه: <strong className="text-[var(--night)]">{u.biometric ? "مسجّلة" : "غير مسجّلة"}</strong>
              </div>
              <div>
                الأجهزة: <strong className="text-[var(--night)]">{detail.devices.filter((d) => d.is_active).length}</strong>
              </div>
              <div>
                الجلسات: <strong className="text-[var(--night)]">{detail.sessions}</strong> · مفاتيح مرور: <strong className="text-[var(--night)]">{detail.passkeys.length}</strong>
              </div>
            </div>
            <div className="grid gap-2 sm:grid-cols-2">
              {onOpenTrust && (
                <button type="button" onClick={onOpenTrust} className="fajr-btn fajr-btn-ghost">
                  <ShieldCheck className="h-4 w-4" /> ضبط الثقة والقائمة المطلقة
                </button>
              )}
              <button type="button" onClick={() => setConfirm("revoke")} className="fajr-btn fajr-btn-ghost" disabled={isSelf}>
                <LogOut className="h-4 w-4" /> تسجيل الخروج من كل الأجهزة
              </button>
              <button type="button" onClick={() => setConfirm("face")} className="fajr-btn fajr-btn-ghost" disabled={!u.biometric}>
                <ScanFace className="h-4 w-4" /> حذف بصمة الوجه لإعادة التسجيل
              </button>
              <button type="button" onClick={() => setConfirm("delete")} className="fajr-btn fajr-btn-ghost !text-[var(--crimson)]" disabled={isSelf}>
                <Trash2 className="h-4 w-4" /> حذف الحساب نهائياً
              </button>
            </div>
          </section>

          <section className="space-y-2">
            <h3 className="text-sm font-bold">آخر سجلات الحضور</h3>
            {detail.checkins.length === 0 ? (
              <p className="rounded-[16px] bg-[var(--ivory)] px-4 py-6 text-center text-xs text-[var(--dusk)]">لا توجد سجلات بعد.</p>
            ) : (
              <ul className="divide-y divide-[var(--border)] overflow-hidden rounded-[18px] bg-[var(--ivory)]">
                {detail.checkins.slice(0, 20).map((c) => {
                  const st = STATUS_LABEL[c.status] ?? { label: c.status, cls: "fajr-pill-unrecorded" };
                  return (
                    <li key={c.id} className="flex items-center justify-between gap-3 px-4 py-2.5 text-xs">
                      <span dir="ltr" className="tabular-nums font-mono">
                        {String(c.fajr_date).slice(0, 10)}
                      </span>
                      <span className="truncate text-[var(--dusk)]">{c.checked_in_mosque?.name}</span>
                      <span className="flex items-center gap-1.5">
                        {c.is_test ? <span className="fajr-pill fajr-pill-pending !py-0.5">تجريبي</span> : null}
                        <span className={`fajr-pill !py-0.5 ${st.cls}`}>{st.label}</span>
                        <span className="tabular-nums w-8 text-end font-bold">+{c.points_awarded}</span>
                      </span>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>
        </div>
      )}

      <ConfirmDialog
        open={confirm !== null}
        title={confirm === "delete" ? `حذف حساب ${u?.name ?? ""}` : confirm === "face" ? "حذف بصمة الوجه" : "تسجيل الخروج من كل الأجهزة"}
        body={
          confirm === "delete"
            ? "تُحذف كل سجلات الحضور والنقاط والأجهزة والبصمة لهذا الحساب نهائياً، ويُعاد حساب الترتيب."
            : confirm === "face"
              ? "ستُحذف البصمة المشفّرة، وسيُطلب من الطالب تسجيل وجهه من جديد."
              : "تُلغى كل الجلسات والأجهزة المرتبطة ومفاتيح المرور، ويُفكّ قفل الحساب إن كان مقفلاً."
        }
        confirmLabel={confirm === "delete" ? "حذف نهائي" : "تأكيد"}
        tone={confirm === "delete" || confirm === "face" ? "danger" : "primary"}
        confirmText={confirm === "delete" ? u?.name : undefined}
        busy={busy}
        onConfirm={runConfirm}
        onClose={() => setConfirm(null)}
      />
    </Drawer>
  );
}
