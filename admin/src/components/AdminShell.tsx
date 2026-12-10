"use client";

import { useCallback, useEffect, useState } from "react";
import {
  Activity,
  Award,
  Building2,
  CalendarCog,
  CheckCircle2,
  Clock,
  Download,
  Eye,
  Flag,
  KeyRound,
  Lock,
  LogOut,
  Plus,
  RefreshCw,
  Search,
  Shield,
  ShieldAlert,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Users,
} from "lucide-react";
import Link from "next/link";
import {
  AuditChainItem,
  AuthUser,
  CampaignItem,
  CheckinExplorerItem,
  fajrApi,
  MosqueItem,
  OverviewResponse,
  StreakFreezeItem,
  StudentRankItem,
  UserItem,
} from "@/lib/api";
import TrustOverrideModal from "./TrustOverrideModal";

type TabId = "overview" | "checkins" | "users" | "campaigns" | "transparency" | "mosques" | "audit";

const TOKEN_STORAGE_KEY = "fajr_admin_token";
const USER_STORAGE_KEY = "fajr_admin_user";

function formatShortTime(iso?: string | null): string {
  if (!iso) return "—";
  try {
    return new Date(iso).toLocaleTimeString("ar-JO", {
      hour: "2-digit",
      minute: "2-digit",
    });
  } catch {
    return iso;
  }
}

function ageLabel(age: string): string {
  switch (age) {
    case "child":
      return "ابتدائي (أطفال)";
    case "middle":
      return "إعدادي";
    case "high":
      return "ثانوي";
    default:
      return "مشرف / بالغ";
  }
}

function roleLabel(role: string): string {
  switch (role) {
    case "super_admin":
      return "سوبر أدمن";
    case "coordinator":
      return "مشرف / منسّق";
    default:
      return "طالب";
  }
}

export default function AdminShell() {
  const [token, setToken] = useState<string | null>(null);
  const [authUser, setAuthUser] = useState<AuthUser | null>(null);
  const [activeTab, setActiveTab] = useState<TabId>("overview");

  // Login form state (never pre-fill credentials in public builds)
  const [identifier, setIdentifier] = useState("");
  const [password, setPassword] = useState("");
  const [loginLoading, setLoginLoading] = useState(false);
  const [loginError, setLoginError] = useState<string | null>(null);

  // Dashboard state
  const [overview, setOverview] = useState<OverviewResponse | null>(null);
  const [mosques, setMosques] = useState<MosqueItem[]>([]);
  const [users, setUsers] = useState<UserItem[]>([]);
  const [checkins, setCheckins] = useState<CheckinExplorerItem[]>([]);
  const [studentRankings, setStudentRankings] = useState<StudentRankItem[]>([]);
  const [campaigns, setCampaigns] = useState<CampaignItem[]>([]);
  const [freezes, setFreezes] = useState<StreakFreezeItem[]>([]);
  const [auditEntries, setAuditEntries] = useState<AuditChainItem[]>([]);
  const [editingMosqueId, setEditingMosqueId] = useState<number | null>(null);
  const [editAdhanOffset, setEditAdhanOffset] = useState("0");
  const [editIqamahOffset, setEditIqamahOffset] = useState("20");
  const [editRadius, setEditRadius] = useState("100");
  const [auditVerification, setAuditVerification] = useState<{
    valid: boolean;
    checked: number;
    reason: string | null;
  } | null>(null);

  const [loading, setLoading] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [searchTerm, setSearchTerm] = useState("");
  const [roleFilter, setRoleFilter] = useState("");

  // Modals
  const [trustTarget, setTrustTarget] = useState<UserItem | null>(null);
  const [showAddUser, setShowAddUser] = useState(false);
  const [showAddMosque, setShowAddMosque] = useState(false);
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  // New user form
  const [newUserName, setNewUserName] = useState("");
  const [newUserRole, setNewUserRole] = useState<"student" | "coordinator">("student");
  const [newUserMosqueId, setNewUserMosqueId] = useState<string>("");
  const [newUserAge, setNewUserAge] = useState<"child" | "middle" | "high" | "adult">("child");
  const [newUserHasPhone, setNewUserHasPhone] = useState(false);
  const [newUserPin, setNewUserPin] = useState("1234");

  // New mosque form
  const [newMosqueName, setNewMosqueName] = useState("");
  const [newMosqueCity, setNewMosqueCity] = useState("عمّان");
  const [newMosqueLat, setNewMosqueLat] = useState("31.9539");
  const [newMosqueLng, setNewMosqueLng] = useState("35.9106");
  const [newMosqueIqamah, setNewMosqueIqamah] = useState("20");

  useEffect(() => {
    const savedToken = sessionStorage.getItem(TOKEN_STORAGE_KEY);
    const savedUser = sessionStorage.getItem(USER_STORAGE_KEY);
    if (savedToken && savedUser) {
      setToken(savedToken);
      try {
        setAuthUser(JSON.parse(savedUser));
      } catch {
        sessionStorage.clear();
      }
    }
  }, []);

  const showNotice = useCallback((msg: string) => {
    setToast(msg);
    setTimeout(() => setToast(null), 5000);
  }, []);

  const loadAll = useCallback(
    async (tok: string) => {
      setLoading(true);
      try {
        const [ov, mq, us, au, ch, sr, cp, fr] = await Promise.all([
          fajrApi.getOverview(tok),
          fajrApi.getMosques(tok),
          fajrApi.getUsers(tok, {
            search: searchTerm || undefined,
            role: roleFilter || undefined,
          }),
          fajrApi.getAuditChain(tok),
          fajrApi.getCheckins(tok),
          fajrApi.getStudentLeaderboard(tok),
          fajrApi.getCampaigns(tok),
          fajrApi.getStreakFreezes(tok),
        ]);
        setOverview(ov);
        setMosques(mq.mosques);
        setUsers(us.users);
        setAuditEntries(au.entries);
        setAuditVerification(au.verification);
        setCheckins(ch.checkins);
        setStudentRankings(sr.entries);
        setCampaigns(cp.campaigns);
        setFreezes(fr.freezes);
        if (!newUserMosqueId && mq.mosques.length > 0) {
          setNewUserMosqueId(String(mq.mosques[0].id));
        }
      } catch (err) {
        showNotice(
          err instanceof Error ? err.message : "فشل تحميل البيانات من الخادم."
        );
      } finally {
        setLoading(false);
      }
    },
    [searchTerm, roleFilter, newUserMosqueId, showNotice]
  );

  useEffect(() => {
    if (token) {
      loadAll(token);
    }
  }, [token, loadAll]);

  async function handleLogin(e: React.FormEvent) {
    e.preventDefault();
    setLoginLoading(true);
    setLoginError(null);
    try {
      const res = await fajrApi.login(identifier, password);
      if (res.user.role !== "super_admin") {
        setLoginError("هذه اللوحة مخصصة للسوبر أدمن فقط.");
        return;
      }
      sessionStorage.setItem(TOKEN_STORAGE_KEY, res.token);
      sessionStorage.setItem(USER_STORAGE_KEY, JSON.stringify(res.user));
      setToken(res.token);
      setAuthUser(res.user);
    } catch (err) {
      setLoginError(err instanceof Error ? err.message : "تعذّر تسجيل الدخول.");
    } finally {
      setLoginLoading(false);
    }
  }

  function handleLogout() {
    sessionStorage.removeItem(TOKEN_STORAGE_KEY);
    sessionStorage.removeItem(USER_STORAGE_KEY);
    setToken(null);
    setAuthUser(null);
  }

  async function handleCreateUser(e: React.FormEvent) {
    e.preventDefault();
    if (!token || !newUserMosqueId) return;
    try {
      await fajrApi.createUser(token, {
        name: newUserName.trim(),
        role: newUserRole,
        mosque_id: Number(newUserMosqueId),
        pin: newUserPin,
        age_group: newUserAge,
        has_phone: newUserHasPhone,
      });
      setNewUserName("");
      setShowAddUser(false);
      showNotice("تم إضافة الحساب بدرجة ثقة أولية 10% (Zero-Trust) وتوثيقه كمّياً.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "فشل إضافة الحساب.");
    }
  }

  async function handleCreateMosque(e: React.FormEvent) {
    e.preventDefault();
    if (!token) return;
    try {
      await fajrApi.createMosque(token, {
        name: newMosqueName.trim(),
        city: newMosqueCity.trim(),
        latitude: Number(newMosqueLat),
        longitude: Number(newMosqueLng),
        geofence_radius_m: 100,
        iqamah_offset_min: Number(newMosqueIqamah),
        calc_method: "JORDAN",
      });
      setNewMosqueName("");
      setShowAddMosque(false);
      showNotice("تمت إضافة المسجد وحساب نافذة الفجر (30 دقيقة) محلياً بنجاح.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "فشل إضافة المسجد.");
    }
  }

  async function handleSaveMosqueEdit(mosqueId: number) {
    if (!token) return;
    try {
      await fajrApi.updateMosque(token, mosqueId, {
        adhan_offset_min: Number(editAdhanOffset),
        iqamah_offset_min: Number(editIqamahOffset),
        geofence_radius_m: Number(editRadius),
      });
      setEditingMosqueId(null);
      showNotice("تم تحديث إعدادات المسجد وإعادة حساب نافذة الفجر وتوثيق التعديل كمّياً.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "تعذر تحديث المسجد.");
    }
  }

  async function handleDecideFreeze(freezeId: number, decision: "approved" | "rejected") {
    if (!token) return;
    try {
      await fajrApi.decideStreakFreeze(token, freezeId, decision);
      showNotice(
        decision === "approved"
          ? "تم قبول عذر تجميد السلسلة وحماية سلسلة الطالب."
          : "تم رفض طلب تجميد السلسلة."
      );
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "تعذر البت في الطلب.");
    }
  }

  async function handleUpdateCampaignField(
    campaignId: number,
    patch: Partial<CampaignItem>
  ) {
    if (!token) return;
    try {
      await fajrApi.updateCampaign(token, campaignId, patch);
      showNotice("تم حفظ قواعد الحملة وتوثيق التعديل في السجل الكمّي.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "فشل تحديث الحملة.");
    }
  }

  async function handleResolveDispute(
    checkinId: number,
    decision: "approve" | "reject_and_slash"
  ) {
    if (!token) return;
    try {
      await fajrApi.resolveDispute(
        token,
        checkinId,
        decision,
        decision === "approve"
          ? "اعتماد السوبر أدمن بعد المراجعة"
          : "رفض الحضور وتطبيق Trust Slashing بعد ثبوت الغياب"
      );
      showNotice(
        decision === "approve"
          ? "تم اعتماد الحضور وإغلاق الاعتراض."
          : "تم رفض الحضور وتطبيق Slashing على الموثوقية فوراً."
      );
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "تعذر تنفيذ القرار.");
    }
  }

  // LOGIN SCREEN
  if (!token || !authUser) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-[var(--fajr-night)] p-6">
        <div className="w-full max-w-md rounded-3xl border border-white/10 bg-[var(--surface)] p-8 shadow-2xl">
          <div className="mb-7 flex items-center gap-3">
            <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-[var(--fajr-night)] text-[var(--gold)]">
              <Shield className="h-6 w-6" />
            </div>
            <div>
              <h1 className="text-xl font-bold text-[var(--ink)]">
                رجال الفجر
              </h1>
              <p className="text-xs text-[var(--ink-muted)]">
                مركز الإدارة اللامركزية • Zero-Trust &amp; Post-Quantum
              </p>
            </div>
          </div>

          <form onSubmit={handleLogin} className="space-y-4">
            <div className="space-y-1.5">
              <label className="block text-sm font-semibold text-[var(--ink)]">
                البريد الإلكتروني أو اسم المستخدم
              </label>
              <input
                type="text"
                required
                value={identifier}
                onChange={(e) => setIdentifier(e.target.value)}
                placeholder="admin@example.com"
                className="w-full rounded-xl border border-[var(--border)] bg-[var(--canvas)] px-4 py-2.5 text-sm outline-none focus:border-[var(--fajr-night)]"
                dir="ltr"
              />
            </div>

            <div className="space-y-1.5">
              <label className="block text-sm font-semibold text-[var(--ink)]">
                كلمة المرور
              </label>
              <input
                type="password"
                required
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                placeholder="••••••••••••"
                className="w-full rounded-xl border border-[var(--border)] bg-[var(--canvas)] px-4 py-2.5 text-sm outline-none focus:border-[var(--fajr-night)]"
                dir="ltr"
              />
            </div>

            {loginError && (
              <div className="rounded-xl bg-[var(--crimson-soft)] px-3.5 py-2.5 text-xs font-medium text-[var(--crimson)]">
                {loginError}
              </div>
            )}

            <button
              type="submit"
              disabled={loginLoading}
              className="flex w-full items-center justify-center gap-2 rounded-xl bg-[var(--fajr-night)] py-3 text-sm font-bold text-white transition hover:bg-[var(--fajr-night-elevated)] disabled:opacity-50"
            >
              <KeyRound className="h-4 w-4 text-[var(--gold)]" />
              {loginLoading ? "جاري التحقق..." : "دخول السوبر أدمن"}
            </button>
          </form>

          <div className="mt-6 flex items-center justify-between rounded-xl border border-[var(--border)] bg-[var(--canvas)] px-4 py-3 text-xs">
            <Link
              href="/download/"
              className="font-bold text-[var(--emerald)] underline hover:opacity-80"
            >
              تحميل تطبيق الأندرويد (APK)
            </Link>
            <Link
              href="/privacy/"
              className="text-[var(--ink-muted)] underline hover:text-[var(--ink)]"
            >
              سياسة الخصوصية
            </Link>
          </div>
        </div>
      </div>
    );
  }

  const pendingFreezesCount = freezes.filter((f) => f.status === "pending").length;

  const navItems: { id: TabId; label: string; icon: React.ReactNode; badge?: number }[] = [
    { id: "overview", label: "النظرة العامة والإجماع", icon: <Activity className="h-4 w-4" /> },
    { id: "checkins", label: "الحضور وصدارة الطلاب", icon: <Award className="h-4 w-4" /> },
    { id: "users", label: "الثقة المطلقة والطلاب", icon: <Users className="h-4 w-4" /> },
    {
      id: "campaigns",
      label: "الحملات والأعذار",
      icon: <CalendarCog className="h-4 w-4" />,
      badge: pendingFreezesCount || undefined,
    },
    {
      id: "transparency",
      label: "الشفافية الرقابية",
      icon: <Eye className="h-4 w-4" />,
      badge: overview?.metrics.disputed_count || overview?.metrics.awaiting_quorum || undefined,
    },
    { id: "mosques", label: "المساجد ومواقيت الفجر", icon: <Building2 className="h-4 w-4" /> },
    { id: "audit", label: "سجل التدقيق الكمّي", icon: <Lock className="h-4 w-4" /> },
  ];

  return (
    <div className="flex min-h-screen flex-col lg:flex-row">
      {/* Sidebar — Deep Fajr Night (Collapsible on mobile!) */}
      <aside className="flex w-full flex-col justify-between bg-[var(--fajr-night)] px-5 py-4 text-white lg:w-72 lg:shrink-0 lg:py-6">
        <div>
          <div className="flex items-center justify-between px-2 lg:mb-8">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-white/10 text-[var(--gold)]">
                <Shield className="h-5 w-5" />
              </div>
              <div>
                <div className="text-base font-bold tracking-tight">رجال الفجر</div>
                <div className="text-[11px] text-white/60">
                  إجماع لا مركزي • 0% Gemini
                </div>
              </div>
            </div>
            <button
              type="button"
              onClick={() => setMobileMenuOpen(!mobileMenuOpen)}
              className="rounded-lg border border-white/15 px-3 py-1.5 text-xs font-semibold text-white lg:hidden"
            >
              {mobileMenuOpen ? "إغلاق" : "القائمة"}
            </button>
          </div>

          <nav className={`mt-4 space-y-1.5 lg:mt-0 lg:block ${mobileMenuOpen ? "block" : "hidden"}`}>
            {navItems.map((item) => {
              const active = activeTab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => {
                    setActiveTab(item.id);
                    setMobileMenuOpen(false);
                  }}
                  className={`flex w-full items-center justify-between rounded-xl px-3.5 py-2.5 text-sm font-medium transition ${
                    active
                      ? "bg-white/12 text-white shadow-xs"
                      : "text-white/70 hover:bg-white/5 hover:text-white"
                  }`}
                >
                  <span className="flex items-center gap-2.5">
                    <span className={active ? "text-[var(--gold)]" : ""}>
                      {item.icon}
                    </span>
                    {item.label}
                  </span>
                  {item.badge ? (
                    <span className="tabular-nums rounded-full bg-[var(--gold)] px-2 py-0.5 text-[11px] font-bold text-[var(--fajr-night)]">
                      {item.badge}
                    </span>
                  ) : null}
                </button>
              );
            })}
          </nav>
        </div>

        <div className={`mt-6 space-y-3 border-t border-white/10 pt-5 lg:mt-8 lg:block ${mobileMenuOpen ? "block" : "hidden"}`}>
          <div className="rounded-xl bg-white/5 p-3">
            <div className="flex items-center gap-2 text-xs font-semibold text-emerald-300">
              <Lock className="h-3.5 w-3.5" />
              سلسلة ML-DSA-65 الكمّية
            </div>
            <p className="mt-1 text-[11px] text-white/60">
              {auditVerification?.valid
                ? `سليمة 100% (${auditVerification.checked} سجلات موقّعة)`
                : "جاري التحقق الكريبتوغرافي..."}
            </p>
          </div>

          <div className="flex items-center justify-between px-1">
            <div>
              <div className="text-xs font-bold">{authUser.name}</div>
              <div className="flex items-center gap-2.5">
                <Link
                  href="/download/"
                  className="text-[11px] text-[var(--gold)] underline hover:text-white"
                >
                  تحميل APK
                </Link>
                <span className="text-white/25">•</span>
                <Link
                  href="/privacy/"
                  className="text-[11px] text-white/55 underline hover:text-white"
                >
                  الخصوصية
                </Link>
              </div>
            </div>
            <button
              type="button"
              onClick={handleLogout}
              className="rounded-lg p-2 text-white/60 hover:bg-white/10 hover:text-white"
              title="تسجيل الخروج"
            >
              <LogOut className="h-4 w-4" />
            </button>
          </div>
        </div>
      </aside>

      {/* Main Content */}
      <main className="flex-1 px-5 py-6 lg:px-10 lg:py-8">
        {/* Top Command Header & Differentiation Anchor Ribbon */}
        <header className="mb-7 flex flex-wrap items-center justify-between gap-4 border-b border-[var(--border)] pb-5">
          <div>
            <h1 className="text-2xl font-bold text-[var(--ink)]">
              {navItems.find((n) => n.id === activeTab)?.label}
            </h1>
            <p className="mt-1 text-xs text-[var(--ink-muted)]">
              {overview?.campaign?.name || "حملة رجال الفجر"} • نافذة التحقق:{" "}
              <span className="font-semibold text-[var(--ink)]">
                {overview?.campaign?.checkin_window_minutes || 30} دقيقة بعد الأذان
              </span>{" "}
              • التاريخ: <span className="font-mono">{overview?.today || "—"}</span>
            </p>
          </div>

          <div className="flex items-center gap-2.5">
            {overview?.pqc_audit_integrity && (
              <div
                className={`flex items-center gap-1.5 rounded-full border px-3.5 py-1.5 text-xs font-semibold ${
                  overview.pqc_audit_integrity.valid
                    ? "border-[var(--emerald)]/30 bg-[var(--emerald-soft)] text-[var(--emerald)]"
                    : "border-[var(--crimson)]/30 bg-[var(--crimson-soft)] text-[var(--crimson)]"
                }`}
              >
                <ShieldCheck className="h-4 w-4" />
                {overview.pqc_audit_integrity.valid
                  ? "تشفير ما بعد كمّي موثّق (ML-DSA-65)"
                  : "تنبيه سلامة السلسلة!"}
              </div>
            )}
            <button
              type="button"
              onClick={() => token && loadAll(token)}
              disabled={loading}
              className="flex items-center gap-1.5 rounded-xl border border-[var(--border)] bg-[var(--surface)] px-3.5 py-2 text-xs font-semibold text-[var(--ink)] hover:bg-[var(--surface-muted)]"
            >
              <RefreshCw className={`h-3.5 w-3.5 ${loading ? "animate-spin" : ""}`} />
              تحديث
            </button>
          </div>
        </header>

        {toast && (
          <div className="mb-6 flex items-center justify-between rounded-2xl border border-[var(--emerald)]/30 bg-[var(--emerald-soft)] px-4 py-3 text-sm font-medium text-[var(--emerald)]">
            <span>{toast}</span>
            <button
              type="button"
              onClick={() => setToast(null)}
              className="text-xs underline"
            >
              إخفاء
            </button>
          </div>
        )}

        {/* TAB 1: OVERVIEW */}
        {activeTab === "overview" && overview && (
          <div className="space-y-7">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
              <StatCard
                label="الطلاب المسجّلون"
                value={overview.metrics.total_students}
                sub={`${overview.metrics.total_mosques} مساجد نشطة`}
                icon={<Users className="h-5 w-5 text-[var(--fajr-night)]" />}
              />
              <StatCard
                label="قائمة الثقة المطلقة"
                value={overview.metrics.absolute_trusted_count}
                sub={`من أصل ${overview.metrics.total_coordinators} مشرفين`}
                accent="gold"
                icon={<Sparkles className="h-5 w-5 text-[var(--gold)]" />}
              />
              <StatCard
                label="الحضور المعتمد اليوم"
                value={overview.metrics.today_approved}
                sub={`${overview.metrics.awaiting_quorum} بانتظار نصاب مشرفين`}
                accent="emerald"
                icon={<CheckCircle2 className="h-5 w-5 text-[var(--emerald)]" />}
              />
              <StatCard
                label="جزر تواطؤ (Sybil) مرفوضة"
                value={overview.metrics.sybil_islands_rejected}
                sub={`${overview.metrics.disputed_count} اعتراضات مفتوحة`}
                accent="crimson"
                icon={<ShieldAlert className="h-5 w-5 text-[var(--crimson)]" />}
              />
            </div>

            <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
              {/* Mosque Quorum Runs */}
              <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5 xl:col-span-2">
                <div className="mb-4 flex items-center justify-between">
                  <h2 className="text-base font-bold text-[var(--ink)]">
                    حالة الإجماع اللامركزي للمساجد (Mutual BLE Graph)
                  </h2>
                  <span className="text-xs text-[var(--ink-muted)]">
                    أحدث جولات الإجماع
                  </span>
                </div>
                <div className="overflow-x-auto">
                  <table className="w-full text-right text-sm">
                    <thead>
                      <tr className="border-b border-[var(--border)] text-xs text-[var(--ink-muted)]">
                        <th className="pb-3 font-semibold">المسجد</th>
                        <th className="pb-3 font-semibold">التاريخ</th>
                        <th className="pb-3 font-semibold">العنقود الرئيسي</th>
                        <th className="pb-3 font-semibold">مجموع الثقة</th>
                        <th className="pb-3 font-semibold">جزر Sybil</th>
                        <th className="pb-3 font-semibold">الحالة</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-[var(--border)]">
                      {overview.recent_quorums.map((q) => (
                        <tr key={q.id} className="hover:bg-[var(--canvas)]/60">
                          <td className="py-3 font-semibold">
                            {q.mosque?.name || `#${q.mosque_id}`}
                            {q.has_absolute_anchor && (
                              <span className="mr-2 rounded-md bg-[var(--gold-soft)] px-1.5 py-0.5 text-[10px] font-bold text-[var(--gold)]">
                                Root Anchor
                              </span>
                            )}
                          </td>
                          <td className="py-3 font-mono text-xs text-[var(--ink-muted)]">
                            {q.fajr_date}
                          </td>
                          <td className="tabular-nums py-3 font-semibold">
                            {q.main_cluster_size} أجهزة
                          </td>
                          <td className="tabular-nums py-3 font-mono text-xs">
                            {q.cumulative_trust.toFixed(2)}
                          </td>
                          <td className="tabular-nums py-3">
                            {q.sybil_islands_rejected > 0 ? (
                              <span className="rounded-md bg-[var(--crimson-soft)] px-2 py-0.5 text-xs font-bold text-[var(--crimson)]">
                                {q.sybil_islands_rejected} معزولة
                              </span>
                            ) : (
                              <span className="text-xs text-[var(--ink-muted)]">0</span>
                            )}
                          </td>
                          <td className="py-3">
                            <span className="rounded-full bg-[var(--emerald-soft)] px-2.5 py-0.5 text-xs font-bold text-[var(--emerald)]">
                              {q.status === "valid"
                                ? "إجماع مكتمل"
                                : q.status === "cold_start_valid"
                                ? "نصاب تأسيسي"
                                : q.status}
                            </span>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </section>

              {/* Fair Bayesian Mosque Leaderboard */}
              <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5">
                <div className="mb-4 flex items-center gap-2">
                  <Award className="h-4 w-4 text-[var(--gold)]" />
                  <h2 className="text-base font-bold text-[var(--ink)]">
                    صدارة المساجد (المتوسط المرجّح)
                  </h2>
                </div>
                <div className="space-y-3">
                  {overview.mosque_leaderboard.map((m) => (
                    <div
                      key={m.mosque_id}
                      className="flex items-center justify-between rounded-xl border border-[var(--border)] bg-[var(--canvas)] px-3.5 py-3"
                    >
                      <div className="flex items-center gap-3">
                        <span className="tabular-nums flex h-7 w-7 items-center justify-center rounded-lg bg-[var(--fajr-night)] text-xs font-bold text-[var(--gold)]">
                          {m.rank}
                        </span>
                        <div>
                          <div className="text-sm font-bold text-[var(--ink)]">
                            {m.mosque_name}
                          </div>
                          <div className="text-[11px] text-[var(--ink-muted)]">
                            {m.active_students} طلاب • متوسط خام {m.raw_avg_days} يوم
                          </div>
                        </div>
                      </div>
                      <div className="text-left">
                        <div className="tabular-nums font-mono text-sm font-bold text-[var(--emerald)]">
                          {m.bayesian_score.toFixed(2)}
                        </div>
                        <div className="text-[10px] text-[var(--ink-muted)]">
                          نقاط بايزية
                        </div>
                      </div>
                    </div>
                  ))}
                </div>
              </section>
            </div>
          </div>
        )}

        {/* TAB: CHECKINS EXPLORER & STUDENT LEADERBOARD */}
        {activeTab === "checkins" && (
          <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
            <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5 xl:col-span-2">
              <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
                <h2 className="text-base font-bold text-[var(--ink)]">
                  مستكشف سجلات الحضور الحية (BLE + الشهود + النصاب)
                </h2>
                <button
                  type="button"
                  onClick={() => token && fajrApi.downloadAttendanceCsv(token)}
                  className="flex items-center gap-1.5 rounded-lg border border-[var(--border)] bg-[var(--canvas)] px-3 py-1.5 text-xs font-semibold text-[var(--ink)] hover:bg-[var(--surface-muted)]"
                >
                  <Download className="h-3.5 w-3.5 text-[var(--emerald)]" />
                  تصدير Excel (CSV)
                </button>
              </div>
              <div className="overflow-x-auto">
                <table className="w-full text-right text-sm">
                  <thead>
                    <tr className="border-b border-[var(--border)] text-xs text-[var(--ink-muted)]">
                      <th className="pb-3 font-semibold">الطالب</th>
                      <th className="pb-3 font-semibold">المسجد والتاريخ</th>
                      <th className="pb-3 font-semibold">الطريقة</th>
                      <th className="pb-3 font-semibold">الثقة / النصاب</th>
                      <th className="pb-3 font-semibold">النقاط</th>
                      <th className="pb-3 font-semibold">الحالة</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[var(--border)]">
                    {checkins.map((c) => (
                      <tr key={c.id} className="hover:bg-[var(--canvas)]/60">
                        <td className="py-3 font-bold">
                          {c.student?.name || `#${c.id}`}
                          <div className="text-[11px] font-normal text-[var(--ink-muted)]">
                            {ageLabel(c.student?.age_group || "child")}
                          </div>
                        </td>
                        <td className="py-3 text-xs">
                          <div>{c.checked_in_mosque?.name || "—"}</div>
                          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
                            {c.fajr_date}
                          </div>
                        </td>
                        <td className="py-3 font-mono text-xs">{c.primary_method}</td>
                        <td className="tabular-nums py-3 font-mono text-xs font-bold">
                          {Math.round(c.confidence_score * 100)}%
                          {c.peer_edge_count > 0 && (
                            <span className="mr-1 text-[10px] font-normal text-[var(--ink-muted)]">
                              ({c.peer_edge_count} BLE)
                            </span>
                          )}
                        </td>
                        <td className="tabular-nums py-3 font-bold text-[var(--emerald)]">
                          +{c.points_awarded}
                        </td>
                        <td className="py-3">
                          <span
                            className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${
                              c.status === "approved"
                                ? "bg-[var(--emerald-soft)] text-[var(--emerald)]"
                                : c.status === "awaiting_quorum"
                                ? "bg-[var(--gold-soft)] text-[var(--gold)]"
                                : "bg-[var(--crimson-soft)] text-[var(--crimson)]"
                            }`}
                          >
                            {c.status === "approved"
                              ? "معتمد"
                              : c.status === "awaiting_quorum"
                              ? "بانتظار النصاب"
                              : c.status === "disputed"
                              ? "مُعترض عليه"
                              : c.status}
                          </span>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </section>

            <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5">
              <div className="mb-4 flex items-center gap-2">
                <Award className="h-4 w-4 text-[var(--gold)]" />
                <h2 className="text-base font-bold text-[var(--ink)]">
                  ترتيب الطلاب (الصدارة العامة)
                </h2>
              </div>
              <div className="space-y-2.5">
                {studentRankings.map((s) => (
                  <div
                    key={s.student_id}
                    className="flex items-center justify-between rounded-xl border border-[var(--border)] bg-[var(--canvas)] px-3.5 py-2.5"
                  >
                    <div className="flex items-center gap-3">
                      <span className="tabular-nums flex h-7 w-7 items-center justify-center rounded-lg bg-[var(--fajr-night)] text-xs font-bold text-[var(--gold)]">
                        {s.rank}
                      </span>
                      <div>
                        <div className="text-sm font-bold text-[var(--ink)]">
                          {s.student_name}
                        </div>
                        <div className="text-[11px] text-[var(--ink-muted)]">
                          🔥 {s.current_streak} أيام • تبكير {s.early_count} • ثقة{" "}
                          {Math.round(s.trust_score * 100)}%
                        </div>
                      </div>
                    </div>
                    <div className="tabular-nums font-mono text-sm font-bold text-[var(--emerald)]">
                      {s.total_points} ن
                    </div>
                  </div>
                ))}
              </div>
            </section>
          </div>
        )}

        {/* TAB 2: USERS & TRUST CONTROL */}
        {activeTab === "users" && (
          <div className="space-y-5">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div className="flex flex-wrap items-center gap-2.5">
                <div className="relative">
                  <Search className="pointer-events-none absolute right-3 top-2.5 h-4 w-4 text-[var(--ink-muted)]" />
                  <input
                    type="text"
                    value={searchTerm}
                    onChange={(e) => setSearchTerm(e.target.value)}
                    placeholder="بحث بالاسم أو الكود..."
                    className="rounded-xl border border-[var(--border)] bg-[var(--surface)] py-2 pr-9 pl-4 text-sm outline-none focus:border-[var(--fajr-night)]"
                  />
                </div>
                <select
                  value={roleFilter}
                  onChange={(e) => setRoleFilter(e.target.value)}
                  className="rounded-xl border border-[var(--border)] bg-[var(--surface)] px-3.5 py-2 text-sm outline-none"
                >
                  <option value="">كل الأدوار</option>
                  <option value="coordinator">المشرفون والمنسّقون</option>
                  <option value="student">الطلاب</option>
                </select>
              </div>

              <button
                type="button"
                onClick={() => setShowAddUser(!showAddUser)}
                className="flex items-center gap-1.5 rounded-xl bg-[var(--fajr-night)] px-4 py-2 text-sm font-semibold text-white hover:bg-[var(--fajr-night-elevated)]"
              >
                <Plus className="h-4 w-4 text-[var(--gold)]" />
                إضافة طالب / مشرف
              </button>
            </div>

            {showAddUser && (
              <form
                onSubmit={handleCreateUser}
                className="grid grid-cols-1 gap-4 rounded-2xl border border-[var(--gold)]/40 bg-[var(--surface)] p-5 md:grid-cols-3"
              >
                <input
                  required
                  value={newUserName}
                  onChange={(e) => setNewUserName(e.target.value)}
                  placeholder="الاسم الكامل للطالب أو المشرف"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                />
                <select
                  value={newUserRole}
                  onChange={(e) =>
                    setNewUserRole(e.target.value as "student" | "coordinator")
                  }
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                >
                  <option value="student">طالب</option>
                  <option value="coordinator">مشرف / منسّق (يبدأ بثقة 10%)</option>
                </select>
                <select
                  value={newUserMosqueId}
                  onChange={(e) => setNewUserMosqueId(e.target.value)}
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                >
                  {mosques.map((m) => (
                    <option key={m.id} value={m.id}>
                      {m.name}
                    </option>
                  ))}
                </select>
                <select
                  value={newUserAge}
                  onChange={(e) =>
                    setNewUserAge(
                      e.target.value as "child" | "middle" | "high" | "adult"
                    )
                  }
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                >
                  <option value="child">ابتدائي (أطفال)</option>
                  <option value="middle">إعدادي</option>
                  <option value="high">ثانوي</option>
                  <option value="adult">بالغ / مشرف</option>
                </select>
                <input
                  required
                  value={newUserPin}
                  onChange={(e) => setNewUserPin(e.target.value)}
                  placeholder="رمز PIN (4-6 أرقام)"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm font-mono"
                  dir="ltr"
                />
                <label className="flex items-center gap-2 text-sm">
                  <input
                    type="checkbox"
                    checked={newUserHasPhone}
                    onChange={(e) => setNewUserHasPhone(e.target.checked)}
                    className="h-4 w-4 accent-[var(--fajr-night)]"
                  />
                  يمتلك هاتفاً شخصياً
                </label>
                <div className="flex justify-end gap-2 md:col-span-3">
                  <button
                    type="button"
                    onClick={() => setShowAddUser(false)}
                    className="rounded-xl border border-[var(--border)] px-4 py-2 text-sm"
                  >
                    إلغاء
                  </button>
                  <button
                    type="submit"
                    className="rounded-xl bg-[var(--emerald)] px-5 py-2 text-sm font-semibold text-white"
                  >
                    حفظ الحساب
                  </button>
                </div>
              </form>
            )}

            <div className="overflow-x-auto rounded-2xl border border-[var(--border)] bg-[var(--surface)]">
              <table className="w-full text-right text-sm">
                <thead>
                  <tr className="border-b border-[var(--border)] bg-[var(--canvas)] text-xs text-[var(--ink-muted)]">
                    <th className="px-4 py-3.5 font-semibold">الاسم والكود</th>
                    <th className="px-4 py-3.5 font-semibold">الدور والفئة</th>
                    <th className="px-4 py-3.5 font-semibold">المسجد</th>
                    <th className="px-4 py-3.5 font-semibold">درجة الموثوقية</th>
                    <th className="px-4 py-3.5 font-semibold">الحالة الخاصة</th>
                    <th className="px-4 py-3.5 font-semibold">تحكم السوبر أدمن</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[var(--border)]">
                  {users.map((u) => {
                    const pct = Math.round(u.effective_trust_score * 100);
                    return (
                      <tr key={u.id} className="hover:bg-[var(--canvas)]/60">
                        <td className="px-4 py-3.5">
                          <div className="font-bold text-[var(--ink)]">
                            {u.name}
                          </div>
                          <div className="font-mono text-[11px] text-[var(--ink-muted)]">
                            كود: {u.short_code || "—"} •{" "}
                            {u.has_phone ? "معه هاتف" : "بلا هاتف (ابتدائي)"}
                          </div>
                        </td>
                        <td className="px-4 py-3.5">
                          <div className="text-xs font-semibold">
                            {roleLabel(u.role)}
                          </div>
                          <div className="text-[11px] text-[var(--ink-muted)]">
                            {ageLabel(u.age_group)}
                          </div>
                        </td>
                        <td className="px-4 py-3.5 text-xs">
                          {u.mosque?.name || "—"}
                        </td>
                        <td className="px-4 py-3.5">
                          <div className="flex items-center gap-2.5">
                            <div className="h-2 w-24 overflow-hidden rounded-full bg-[var(--surface-muted)]">
                              <div
                                className={`h-full rounded-full ${
                                  u.is_absolute_trusted
                                    ? "bg-[var(--gold)]"
                                    : pct >= 70
                                    ? "bg-[var(--emerald)]"
                                    : pct === 0
                                    ? "bg-[var(--crimson)]"
                                    : "bg-[var(--fajr-night)]"
                                }`}
                                style={{ width: `${pct}%` }}
                              />
                            </div>
                            <span className="tabular-nums font-mono text-xs font-bold">
                              {pct}%
                            </span>
                          </div>
                        </td>
                        <td className="px-4 py-3.5">
                          {u.is_absolute_trusted ? (
                            <span className="inline-flex items-center gap-1 rounded-full bg-[var(--gold-soft)] px-2.5 py-1 text-xs font-bold text-[var(--gold)]">
                              <Sparkles className="h-3.5 w-3.5" />
                              ثقة مطلقة (Root Anchor)
                            </span>
                          ) : u.slashed_until ? (
                            <span className="inline-flex items-center gap-1 rounded-full bg-[var(--crimson-soft)] px-2.5 py-1 text-xs font-bold text-[var(--crimson)]">
                              <ShieldAlert className="h-3.5 w-3.5" />
                              مقيّد (Slashed)
                            </span>
                          ) : (
                            <span className="text-xs text-[var(--ink-muted)]">
                              تدريجي (Zero-Trust)
                            </span>
                          )}
                        </td>
                        <td className="px-4 py-3.5">
                          {u.role !== "super_admin" && (
                            <button
                              type="button"
                              onClick={() => setTrustTarget(u)}
                              className="rounded-lg border border-[var(--border)] bg-[var(--canvas)] px-3 py-1.5 text-xs font-semibold text-[var(--ink)] transition hover:border-[var(--gold)] hover:bg-[var(--gold-soft)]"
                            >
                              تعديل الثقة / القائمة المطلقة
                            </button>
                          )}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        )}

        {/* TAB: CAMPAIGNS & STREAK FREEZES */}
        {activeTab === "campaigns" && (
          <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
            <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5">
              <h2 className="mb-4 text-base font-bold text-[var(--ink)]">
                إعدادات الحملة النشطة وقواعد النقاط
              </h2>
              <div className="space-y-4">
                {campaigns.map((c) => (
                  <div
                    key={c.id}
                    className="space-y-3 rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-4"
                  >
                    <div className="flex items-center justify-between">
                      <div>
                        <div className="text-sm font-bold text-[var(--ink)]">{c.name}</div>
                        <div className="font-mono text-xs text-[var(--ink-muted)]">
                          {c.starts_at} → {c.ends_at}
                        </div>
                      </div>
                      <span className="rounded-full bg-[var(--emerald-soft)] px-2.5 py-0.5 text-xs font-bold text-[var(--emerald)]">
                        {c.status === "active" ? "نشطة" : c.status}
                      </span>
                    </div>

                    <div className="grid grid-cols-2 gap-2.5 text-xs sm:grid-cols-4">
                      <div className="rounded-lg bg-[var(--surface)] p-2.5 text-center">
                        <div className="text-[var(--ink-muted)]">نقاط الحضور</div>
                        <div className="tabular-nums mt-1 text-base font-bold">+{c.points_base}</div>
                      </div>
                      <div className="rounded-lg bg-[var(--surface)] p-2.5 text-center">
                        <div className="text-[var(--ink-muted)]">مكافأة التبكير</div>
                        <div className="tabular-nums mt-1 text-base font-bold text-[var(--emerald)]">
                          +{c.points_early}
                        </div>
                      </div>
                      <div className="rounded-lg bg-[var(--surface)] p-2.5 text-center">
                        <div className="text-[var(--ink-muted)]">النافذة (د)</div>
                        <div className="tabular-nums mt-1 text-base font-bold text-[var(--gold)]">
                          {c.checkin_window_minutes} د
                        </div>
                      </div>
                      <div className="rounded-lg bg-[var(--surface)] p-2.5 text-center">
                        <div className="text-[var(--ink-muted)]">حد التجميد/شهر</div>
                        <div className="tabular-nums mt-1 text-base font-bold">
                          {c.max_freezes_per_month}
                        </div>
                      </div>
                    </div>

                    <div className="flex flex-wrap gap-2 pt-1">
                      <button
                        type="button"
                        onClick={() =>
                          handleUpdateCampaignField(c.id, {
                            points_early: c.points_early === 5 ? 7 : 5,
                          })
                        }
                        className="rounded-lg border border-[var(--border)] bg-[var(--surface)] px-3 py-1.5 text-xs font-semibold hover:bg-[var(--gold-soft)]"
                      >
                        تبديل مكافأة التبكير ({c.points_early === 5 ? "5 → 7" : "7 → 5"})
                      </button>
                      <button
                        type="button"
                        onClick={() =>
                          handleUpdateCampaignField(c.id, {
                            quorum_min_devices: c.quorum_min_devices === 3 ? 2 : 3,
                          })
                        }
                        className="rounded-lg border border-[var(--border)] bg-[var(--surface)] px-3 py-1.5 text-xs font-semibold hover:bg-[var(--emerald-soft)]"
                      >
                        النصاب التأسيسي: {c.quorum_min_devices} أجهزة (تبديل)
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            </section>

            <section className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5">
              <h2 className="mb-1 text-base font-bold text-[var(--ink)]">
                طلبات تجميد السلسلة (أعذار المرض والسفر)
              </h2>
              <p className="mb-4 text-xs text-[var(--ink-muted)]">
                قبول العذر يحافظ على سلسلة الطالب المتتالية دون كسرها.
              </p>
              <div className="space-y-3">
                {freezes.length === 0 ? (
                  <div className="rounded-xl bg-[var(--canvas)] p-4 text-xs text-[var(--ink-muted)]">
                    لا توجد طلبات تجميد سلسلة حالياً.
                  </div>
                ) : (
                  freezes.map((f) => (
                    <div
                      key={f.id}
                      className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-[var(--border)] bg-[var(--canvas)] p-3.5"
                    >
                      <div>
                        <div className="text-sm font-bold text-[var(--ink)]">
                          {f.student?.name || `#${f.student_id}`}{" "}
                          <span className="font-mono text-xs font-normal text-[var(--ink-muted)]">
                            ({f.fajr_date})
                          </span>
                        </div>
                        <div className="mt-0.5 text-xs text-[var(--ink-muted)]">
                          العذر: {f.reason}
                        </div>
                      </div>
                      {f.status === "pending" ? (
                        <div className="flex gap-2">
                          <button
                            type="button"
                            onClick={() => handleDecideFreeze(f.id, "approved")}
                            className="rounded-lg bg-[var(--emerald)] px-3 py-1.5 text-xs font-bold text-white"
                          >
                            قبول العذر
                          </button>
                          <button
                            type="button"
                            onClick={() => handleDecideFreeze(f.id, "rejected")}
                            className="rounded-lg bg-[var(--crimson)] px-3 py-1.5 text-xs font-bold text-white"
                          >
                            رفض
                          </button>
                        </div>
                      ) : (
                        <span
                          className={`rounded-full px-2.5 py-0.5 text-xs font-bold ${
                            f.status === "approved"
                              ? "bg-[var(--emerald-soft)] text-[var(--emerald)]"
                              : "bg-[var(--crimson-soft)] text-[var(--crimson)]"
                          }`}
                        >
                          {f.status === "approved" ? "مقبول ✓" : "مرفوض"}
                        </span>
                      )}
                    </div>
                  ))
                )}
              </div>
            </section>
          </div>
        )}

        {/* TAB 3: SUPERVISOR TRANSPARENCY & DISPUTES */}
        {activeTab === "transparency" && overview && (
          <div className="space-y-4">
            <div className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5">
              <h2 className="mb-1 text-base font-bold text-[var(--ink)]">
                سجل الشفافية الحي بين المشرفين
              </h2>
              <p className="mb-5 text-xs text-[var(--ink-muted)]">
                كل تسجيل إشرافي مباشر (للمشرف ذي الثقة العالية) أو طلب إكمال نصاب
                (للمشرف ذي الثقة الجزئية) يظهر فورياً لباقي مشرفي المسجد لمنع التزوير.
              </p>

              <div className="space-y-3">
                {overview.recent_transparency.map((ev) => (
                  <div
                    key={ev.id}
                    className={`rounded-xl border p-4 ${
                      ev.disputed_at
                        ? "border-[var(--crimson)]/40 bg-[var(--crimson-soft)]/50"
                        : "border-[var(--border)] bg-[var(--canvas)]"
                    }`}
                  >
                    <div className="flex flex-wrap items-start justify-between gap-3">
                      <div className="space-y-1">
                        <div className="flex flex-wrap items-center gap-2">
                          <span className="rounded-md bg-[var(--fajr-night)] px-2 py-0.5 text-[11px] font-semibold text-white">
                            {ev.mosque?.name || `#${ev.mosque_id}`}
                          </span>
                          <span className="font-mono text-xs text-[var(--ink-muted)]">
                            {ev.fajr_date}
                          </span>
                          <span className="rounded-md bg-[var(--emerald-soft)] px-2 py-0.5 text-[11px] font-bold text-[var(--emerald)]">
                            أُشعِر {ev.notified_supervisors_count} مشرفين
                          </span>
                        </div>
                        <p className="text-sm font-medium text-[var(--ink)]">
                          {ev.summary_ar}
                        </p>
                        {ev.disputed_at && (
                          <div className="flex items-center gap-1.5 text-xs font-bold text-[var(--crimson)]">
                            <Flag className="h-3.5 w-3.5" />
                            اعتراض من ({ev.disputer?.name}): {ev.dispute_reason}
                          </div>
                        )}
                      </div>

                      {ev.disputed_at && ev.checkin_id && (
                        <div className="flex gap-2">
                          <button
                            type="button"
                            onClick={() =>
                              handleResolveDispute(ev.checkin_id!, "approve")
                            }
                            className="rounded-lg bg-[var(--emerald)] px-3 py-1.5 text-xs font-bold text-white"
                          >
                            اعتماد الحضور
                          </button>
                          <button
                            type="button"
                            onClick={() =>
                              handleResolveDispute(
                                ev.checkin_id!,
                                "reject_and_slash"
                              )
                            }
                            className="rounded-lg bg-[var(--crimson)] px-3 py-1.5 text-xs font-bold text-white"
                          >
                            رفض + سحب الثقة
                          </button>
                        </div>
                      )}
                    </div>
                  </div>
                ))}
              </div>
            </div>
          </div>
        )}

        {/* TAB 4: MOSQUES & 30-MIN FAJR WINDOWS */}
        {activeTab === "mosques" && (
          <div className="space-y-5">
            <div className="flex justify-end">
              <button
                type="button"
                onClick={() => setShowAddMosque(!showAddMosque)}
                className="flex items-center gap-1.5 rounded-xl bg-[var(--fajr-night)] px-4 py-2 text-sm font-semibold text-white"
              >
                <Plus className="h-4 w-4 text-[var(--gold)]" />
                إضافة مسجد جديد
              </button>
            </div>

            {showAddMosque && (
              <form
                onSubmit={handleCreateMosque}
                className="grid grid-cols-1 gap-4 rounded-2xl border border-[var(--gold)]/40 bg-[var(--surface)] p-5 md:grid-cols-3"
              >
                <input
                  required
                  value={newMosqueName}
                  onChange={(e) => setNewMosqueName(e.target.value)}
                  placeholder="اسم المسجد"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                />
                <input
                  required
                  value={newMosqueCity}
                  onChange={(e) => setNewMosqueCity(e.target.value)}
                  placeholder="المدينة"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm"
                />
                <input
                  required
                  value={newMosqueIqamah}
                  onChange={(e) => setNewMosqueIqamah(e.target.value)}
                  placeholder="دقائق الإقامة بعد الأذان (مثلاً 20)"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm font-mono"
                  dir="ltr"
                />
                <input
                  required
                  value={newMosqueLat}
                  onChange={(e) => setNewMosqueLat(e.target.value)}
                  placeholder="Latitude"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm font-mono"
                  dir="ltr"
                />
                <input
                  required
                  value={newMosqueLng}
                  onChange={(e) => setNewMosqueLng(e.target.value)}
                  placeholder="Longitude"
                  className="rounded-xl border border-[var(--border)] px-3.5 py-2 text-sm font-mono"
                  dir="ltr"
                />
                <div className="flex items-center justify-end gap-2">
                  <button
                    type="button"
                    onClick={() => setShowAddMosque(false)}
                    className="rounded-xl border border-[var(--border)] px-4 py-2 text-sm"
                  >
                    إلغاء
                  </button>
                  <button
                    type="submit"
                    className="rounded-xl bg-[var(--emerald)] px-5 py-2 text-sm font-semibold text-white"
                  >
                    حفظ المسجد
                  </button>
                </div>
              </form>
            )}

            <div className="grid grid-cols-1 gap-5 md:grid-cols-2">
              {mosques.map((m) => (
                <div
                  key={m.id}
                  className="rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-5"
                >
                  <div className="flex items-start justify-between">
                    <div>
                      <h3 className="text-base font-bold text-[var(--ink)]">
                        {m.name}
                      </h3>
                      <p className="text-xs text-[var(--ink-muted)]">
                        {m.city} • النطاق: {m.geofence_radius_m}م • الحساب:{" "}
                        {m.calc_method}
                      </p>
                    </div>
                    <div className="flex items-center gap-2">
                      <span className="rounded-full bg-[var(--gold-soft)] px-2.5 py-1 text-xs font-bold text-[var(--gold)]">
                        {m.absolute_anchors_count || 0} مشرف ثقة مطلقة
                      </span>
                      <button
                        type="button"
                        onClick={() => {
                          setEditingMosqueId(editingMosqueId === m.id ? null : m.id);
                          setEditAdhanOffset(String(m.adhan_offset_min));
                          setEditIqamahOffset(String(m.iqamah_offset_min));
                          setEditRadius(String(m.geofence_radius_m));
                        }}
                        className="rounded-lg border border-[var(--border)] p-1.5 text-[var(--ink-muted)] hover:bg-[var(--canvas)]"
                        title="ضبط الإقامة والإزاحة والنطاق"
                      >
                        <SlidersHorizontal className="h-4 w-4" />
                      </button>
                    </div>
                  </div>

                  {editingMosqueId === m.id && (
                    <div className="mt-3 grid grid-cols-3 gap-2 rounded-xl border border-[var(--gold)]/40 bg-[var(--canvas)] p-3 text-xs">
                      <label className="space-y-1">
                        <span>إزاحة الأذان (د)</span>
                        <input
                          type="number"
                          value={editAdhanOffset}
                          onChange={(e) => setEditAdhanOffset(e.target.value)}
                          className="w-full rounded-lg border border-[var(--border)] bg-white px-2 py-1 font-mono"
                          dir="ltr"
                        />
                      </label>
                      <label className="space-y-1">
                        <span>الإقامة (د)</span>
                        <input
                          type="number"
                          value={editIqamahOffset}
                          onChange={(e) => setEditIqamahOffset(e.target.value)}
                          className="w-full rounded-lg border border-[var(--border)] bg-white px-2 py-1 font-mono"
                          dir="ltr"
                        />
                      </label>
                      <label className="space-y-1">
                        <span>النطاق (م)</span>
                        <input
                          type="number"
                          value={editRadius}
                          onChange={(e) => setEditRadius(e.target.value)}
                          className="w-full rounded-lg border border-[var(--border)] bg-white px-2 py-1 font-mono"
                          dir="ltr"
                        />
                      </label>
                      <div className="col-span-3 flex justify-end gap-2 pt-1">
                        <button
                          type="button"
                          onClick={() => setEditingMosqueId(null)}
                          className="rounded-lg border border-[var(--border)] px-3 py-1"
                        >
                          إلغاء
                        </button>
                        <button
                          type="button"
                          onClick={() => handleSaveMosqueEdit(m.id)}
                          className="rounded-lg bg-[var(--emerald)] px-3 py-1 font-bold text-white"
                        >
                          حفظ الضبط
                        </button>
                      </div>
                    </div>
                  )}

                  {m.today_fajr_window && (
                    <div className="mt-4 grid grid-cols-3 gap-2 rounded-xl bg-[var(--canvas)] p-3 text-center">
                      <div>
                        <div className="text-[11px] text-[var(--ink-muted)]">
                          أذان الفجر
                        </div>
                        <div className="tabular-nums mt-0.5 font-mono text-sm font-bold">
                          {formatShortTime(m.today_fajr_window.adhan_local)}
                        </div>
                      </div>
                      <div>
                        <div className="text-[11px] text-[var(--ink-muted)]">
                          الإقامة (+5 نقاط)
                        </div>
                        <div className="tabular-nums mt-0.5 font-mono text-sm font-bold text-[var(--emerald)]">
                          {formatShortTime(m.today_fajr_window.iqamah_local)}
                        </div>
                      </div>
                      <div>
                        <div className="flex items-center justify-center gap-1 text-[11px] text-[var(--ink-muted)]">
                          <Clock className="h-3 w-3" />
                          إغلاق النافذة
                        </div>
                        <div className="tabular-nums mt-0.5 font-mono text-sm font-bold text-[var(--crimson)]">
                          {formatShortTime(
                            m.today_fajr_window.window_closes_local
                          )}
                        </div>
                      </div>
                    </div>
                  )}
                </div>
              ))}
            </div>
          </div>
        )}

        {/* TAB 5: POST-QUANTUM AUDIT CHAIN */}
        {activeTab === "audit" && (
          <div className="space-y-4">
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-[var(--emerald)]/30 bg-[var(--emerald-soft)] p-5">
              <div className="flex items-center gap-3">
                <Lock className="h-6 w-6 text-[var(--emerald)]" />
                <div>
                  <h2 className="text-base font-bold text-[var(--emerald)]">
                    سجل التدقيق غير القابل للتلاعب — NIST FIPS 204 (ML-DSA-65 + SHA3-256)
                  </h2>
                  <p className="text-xs text-[var(--emerald)]/85">
                    {auditVerification?.valid
                      ? `تم التحقق رياضياً من جميع الروابط والتواقيع الكمّية بنجاح (${auditVerification.checked} سجلات).`
                      : auditVerification?.reason || "فشل التحقق"}
                  </p>
                </div>
              </div>
            </div>

            <div className="overflow-x-auto rounded-2xl border border-[var(--border)] bg-[var(--surface)]">
              <table className="w-full text-right text-xs">
                <thead>
                  <tr className="border-b border-[var(--border)] bg-[var(--canvas)] text-[var(--ink-muted)]">
                    <th className="px-4 py-3 font-semibold">#</th>
                    <th className="px-4 py-3 font-semibold">الإجراء</th>
                    <th className="px-4 py-3 font-semibold">المنفّذ</th>
                    <th className="px-4 py-3 font-semibold">هاش SHA3-256</th>
                    <th className="px-4 py-3 font-semibold">التوقيع الكمّي</th>
                    <th className="px-4 py-3 font-semibold">الوقت</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[var(--border)]">
                  {auditEntries.map((entry) => (
                    <tr key={entry.id} className="hover:bg-[var(--canvas)]/60">
                      <td className="px-4 py-3 font-mono">{entry.id}</td>
                      <td className="px-4 py-3 font-mono font-bold text-[var(--ink)]">
                        {entry.action}
                      </td>
                      <td className="px-4 py-3">
                        {entry.actor?.name || "النظام"}
                      </td>
                      <td className="px-4 py-3 font-mono text-[11px] text-[var(--ink-muted)]" dir="ltr">
                        {entry.entry_hash_sha3.slice(0, 18)}…
                      </td>
                      <td className="px-4 py-3">
                        <span className="rounded-md bg-[var(--emerald-soft)] px-2 py-0.5 font-mono text-[10px] font-bold text-[var(--emerald)]">
                          {entry.pqc_alg} ✓
                        </span>
                      </td>
                      <td className="px-4 py-3 font-mono text-[11px] text-[var(--ink-muted)]">
                        {new Date(entry.created_at).toLocaleString("ar-JO")}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        )}
      </main>

      {trustTarget && token && (
        <TrustOverrideModal
          token={token}
          user={trustTarget}
          onClose={() => setTrustTarget(null)}
          onUpdated={(hash) => {
            setTrustTarget(null);
            showNotice(
              `تم تحديث الموثوقية وتوقيعها ما بعد كمّياً (SHA3: ${hash.slice(0, 14)}…).`
            );
            loadAll(token);
          }}
        />
      )}
    </div>
  );
}

function StatCard({
  label,
  value,
  sub,
  icon,
  accent,
}: {
  label: string;
  value: number;
  sub: string;
  icon: React.ReactNode;
  accent?: "gold" | "emerald" | "crimson";
}) {
  const accentRing =
    accent === "gold"
      ? "border-[var(--gold)]/30"
      : accent === "emerald"
      ? "border-[var(--emerald)]/30"
      : accent === "crimson"
      ? "border-[var(--crimson)]/30"
      : "border-[var(--border)]";

  return (
    <div
      className={`rounded-2xl border ${accentRing} bg-[var(--surface)] p-5 shadow-2xs`}
    >
      <div className="flex items-center justify-between">
        <span className="text-xs font-semibold text-[var(--ink-muted)]">
          {label}
        </span>
        {icon}
      </div>
      <div className="tabular-nums mt-3 text-3xl font-bold text-[var(--ink)]">
        {value}
      </div>
      <div className="mt-1 text-xs text-[var(--ink-muted)]">{sub}</div>
    </div>
  );
}
