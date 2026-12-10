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
  ShieldAlert,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Users,
} from "lucide-react";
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
import PointsPanel from "./PointsPanel";
import TrustOverrideModal from "./TrustOverrideModal";
import { DawnMotivationBanner, resolveFajrTier } from "./ui/FajrMotivationWidgets";

type TabId =
  | "overview"
  | "checkins"
  | "users"
  | "campaigns"
  | "points"
  | "transparency"
  | "mosques"
  | "audit";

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

function methodLabel(method: string): string {
  switch (method) {
    case "ble_mesh":
      return "تسجيل ذاتي (BLE)";
    case "peer_qr":
      return "تسجيل ذاتي (QR)";
    case "supervisor_direct":
      return "عبر المشرف";
    case "peer_assist":
      return "بمساعدة صديق";
    case "manual_override":
      return "اعتماد إداري";
    default:
      return method;
  }
}

function checkinStatusMeta(status: string): { label: string; pillClass: string } {
  switch (status) {
    case "approved":
    case "provisional_approved":
      return { label: "تم التسجيل", pillClass: "fajr-pill-present" };
    case "awaiting_quorum":
    case "pending_review":
      return { label: "قيد المراجعة", pillClass: "fajr-pill-pending" };
    case "disputed":
    case "rejected":
      return { label: "بحاجة لإجراء", pillClass: "fajr-pill-action" };
    default:
      return { label: "لم يُسجَّل بعد", pillClass: "fajr-pill-unrecorded" };
  }
}

export default function AdminShell() {
  const [token, setToken] = useState<string | null>(null);
  const [authUser, setAuthUser] = useState<AuthUser | null>(null);
  const [activeTab, setActiveTab] = useState<TabId>("overview");

  // Login form state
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
  const [loadedUsersKey, setLoadedUsersKey] = useState<string | null>(null);
  const [usersRefreshTick, setUsersRefreshTick] = useState(0);
  const [toast, setToast] = useState<string | null>(null);
  const [searchTerm, setSearchTerm] = useState("");
  const [debouncedSearch, setDebouncedSearch] = useState("");
  const [roleFilter, setRoleFilter] = useState("");

  // Modals & UI drawers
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
    let active = true;
    const savedToken = sessionStorage.getItem(TOKEN_STORAGE_KEY);
    const savedUser = sessionStorage.getItem(USER_STORAGE_KEY);
    if (savedToken && savedUser) {
      Promise.resolve().then(() => {
        if (!active) return;
        try {
          const parsed = JSON.parse(savedUser) as AuthUser;
          setToken(savedToken);
          setAuthUser(parsed);
        } catch {
          sessionStorage.clear();
        }
      });
    }
    return () => {
      active = false;
    };
  }, []);

  const showNotice = useCallback((msg: string) => {
    setToast(msg);
    setTimeout(() => setToast(null), 5000);
  }, []);

  // Debounce user search input so typing batches keystrokes instead of firing on every character.
  useEffect(() => {
    const trimmed = searchTerm.trim();
    const timer = setTimeout(
      () => setDebouncedSearch(trimmed),
      trimmed === "" ? 0 : 300
    );
    return () => clearTimeout(timer);
  }, [searchTerm]);

  const loadAll = useCallback(
    async (tok: string) => {
      setLoading(true);
      try {
        const [ov, mq, au, ch, sr, cp, fr] = await Promise.all([
          fajrApi.getOverview(tok),
          fajrApi.getMosques(tok),
          fajrApi.getAuditChain(tok),
          fajrApi.getCheckins(tok),
          fajrApi.getStudentLeaderboard(tok),
          fajrApi.getCampaigns(tok),
          fajrApi.getStreakFreezes(tok),
        ]);
        setOverview(ov);
        setMosques(mq.mosques);
        setAuditEntries(au.entries);
        setAuditVerification(au.verification);
        setCheckins(ch.checkins);
        setStudentRankings(sr.entries);
        setCampaigns(cp.campaigns);
        setFreezes(fr.freezes);
        setNewUserMosqueId((prev) =>
          prev || (mq.mosques.length > 0 ? String(mq.mosques[0].id) : "")
        );
      } catch (err) {
        showNotice(
          err instanceof Error ? err.message : "فشل تحميل البيانات من الخادم."
        );
      } finally {
        setLoading(false);
      }
    },
    [showNotice]
  );

  const usersQueryKey = token
    ? `${token}|${debouncedSearch}|${roleFilter}|${usersRefreshTick}`
    : null;
  const usersLoading = Boolean(usersQueryKey && loadedUsersKey !== usersQueryKey);

  // Independent, cancellable users query so searching/filtering NEVER reloads the rest of the dashboard.
  useEffect(() => {
    if (!token || !usersQueryKey) return;
    const controller = new AbortController();
    fajrApi
      .getUsers(
        token,
        {
          search: debouncedSearch || undefined,
          role: roleFilter || undefined,
        },
        controller.signal
      )
      .then((res) => {
        if (!controller.signal.aborted) {
          setUsers(res.users);
          setLoadedUsersKey(usersQueryKey);
        }
      })
      .catch((err) => {
        if (controller.signal.aborted || (err instanceof Error && err.name === "AbortError")) {
          return;
        }
        setLoadedUsersKey(usersQueryKey);
        showNotice(
          err instanceof Error ? err.message : "فشل تحميل قائمة المستخدمين."
        );
      });
    return () => controller.abort();
  }, [token, usersQueryKey, debouncedSearch, roleFilter, showNotice]);

  useEffect(() => {
    if (!token) return;
    let active = true;
    Promise.resolve().then(() => {
      if (active) loadAll(token);
    });
    return () => {
      active = false;
    };
  }, [token, loadAll]);

  const refreshAll = useCallback(() => {
    if (!token) return;
    loadAll(token);
    setUsersRefreshTick((t) => t + 1);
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
      showNotice("تم إضافة الحساب بدرجة ثقة أولية 10% وتوثيقه كمّياً.");
      refreshAll();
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
      showNotice("تمت إضافة المسجد وحساب نافذة صلاة الفجر بنجاح.");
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
      showNotice("تم حفظ ضبط المسجد وتحديث نافذة الفجر بنجاح.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "فشل تحديث إعدادات المسجد.");
    }
  }

  async function handleDecideFreeze(freezeId: number, decision: "approved" | "rejected") {
    if (!token) return;
    try {
      await fajrApi.decideStreakFreeze(token, freezeId, decision);
      showNotice(decision === "approved" ? "تم قبول عذر تجميد السلسلة." : "تم رفض طلب التجميد.");
      loadAll(token);
    } catch (err) {
      showNotice(err instanceof Error ? err.message : "فشل تحديث الطلب.");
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

  // ===========================================================================
  // HIDDEN CONSOLE LOGIN SCREEN (Compact above-the-fold on mobile 390x844)
  // ===========================================================================
  if (!token || !authUser) {
    return (
      <div className="fajr-cover-hero flex min-h-dvh items-center justify-center px-4 py-6 text-[var(--ivory)] sm:px-5 sm:py-10">
        <div className="mx-auto grid w-full max-w-5xl grid-cols-1 items-center gap-6 lg:grid-cols-12 lg:gap-10">
          {/* Editorial Dawn Copy (Compact on mobile so login card sits above the fold) */}
          <div className="min-w-0 space-y-3 sm:space-y-5 lg:col-span-7">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img
              src="/brand/lockup-light.png"
              alt="رجال الفجر"
              className="h-10 w-auto object-contain sm:h-14 lg:h-16"
            />
            <div className="text-xs font-bold text-[var(--amber)] sm:text-sm">
              بوابة الإدارة الخاصّة · وصول مقيّد
            </div>
            <h1 className="font-display text-3xl leading-[1.3] text-[var(--ivory)] sm:text-5xl">
              على الفجر <span className="text-[var(--amber)]">منلتقي.</span>
            </h1>
            <p className="hidden max-w-md text-base leading-8 text-[var(--ivory)]/88 lg:block">
              إدارة المساجد والمواقيت، ضبط الثقة المطلقة، مراجعة الشفافية
              الرقابية، وسجل التدقيق الكمّي الموقّع بـ ML-DSA-65.
            </p>
          </div>

          {/* Login Card (Elevated Fajr Night Panel) */}
          <div className="min-w-0 lg:col-span-5">
            <div className="rounded-[24px] border border-[var(--ivory)]/14 bg-[var(--night)]/94 p-5 shadow-2xl backdrop-blur-md sm:p-8">
              <div className="mb-5 space-y-1 sm:mb-6">
                <div className="text-xs font-bold text-[var(--amber)]">
                  بوابة الإدارة الآمنة
                </div>
                <h2 className="font-display text-xl text-[var(--ivory)] sm:text-2xl">
                  تسجيل الدخول
                </h2>
              </div>

              <form onSubmit={handleLogin} className="space-y-4">
                <div className="space-y-1.5">
                  <label
                    htmlFor="admin-login-identifier"
                    className="block text-sm font-bold text-[var(--ivory)]"
                  >
                    البريد الإلكتروني أو اسم المستخدم
                  </label>
                  <input
                    id="admin-login-identifier"
                    name="identifier"
                    type="text"
                    autoComplete="username"
                    required
                    value={identifier}
                    onChange={(e) => setIdentifier(e.target.value)}
                    placeholder="admin@fajr.nourxtech.com"
                    className="min-h-12 w-full rounded-[14px] border border-[var(--ivory)]/15 bg-[var(--slate)] px-4 py-3 text-base text-[var(--ivory)] placeholder:text-[var(--muted-dark)]/60 outline-none transition focus:border-[var(--amber)] sm:text-sm"
                    dir="ltr"
                  />
                </div>

                <div className="space-y-1.5">
                  <label
                    htmlFor="admin-login-password"
                    className="block text-sm font-bold text-[var(--ivory)]"
                  >
                    كلمة المرور
                  </label>
                  <input
                    id="admin-login-password"
                    name="password"
                    type="password"
                    autoComplete="current-password"
                    required
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    placeholder="••••••••••••"
                    className="min-h-12 w-full rounded-[14px] border border-[var(--ivory)]/15 bg-[var(--slate)] px-4 py-3 text-base text-[var(--ivory)] placeholder:text-[var(--muted-dark)]/60 outline-none transition focus:border-[var(--amber)] sm:text-sm"
                    dir="ltr"
                  />
                </div>

                {loginError && (
                  <div
                    role="alert"
                    className="rounded-[14px] bg-[var(--action-needed)] px-4 py-3 text-xs font-bold text-[var(--night)]"
                  >
                    {loginError}
                  </div>
                )}

                <button
                  type="submit"
                  disabled={loginLoading}
                  className="fajr-press mt-2 flex min-h-12 w-full items-center justify-center gap-2 rounded-[14px] bg-[var(--amber)] py-3.5 text-sm font-bold text-[var(--night)] transition hover:brightness-105 disabled:opacity-50"
                >
                  <KeyRound className="h-4 w-4 shrink-0" />
                  {loginLoading ? "جارٍ التحقق..." : "دخول لوحة الإدارة"}
                </button>
              </form>

              <div className="mt-5 flex items-center justify-between border-t border-[var(--ivory)]/10 pt-4 text-xs text-[var(--muted-dark)] sm:mt-6">
                <span className="flex items-center gap-1.5">
                  <Lock className="h-3.5 w-3.5 shrink-0 text-[var(--amber)]" />
                  توثيق ML-DSA-65 + SHA3-256
                </span>
                <span>Zero-Trust</span>
              </div>
            </div>
          </div>
        </div>
      </div>
    );
  }

  // ===========================================================================
  // AUTHENTICATED ADMIN DASHBOARD (Matches Fajr-Brand-Kit/examples/admin.png)
  // ===========================================================================
  const pendingFreezesCount = freezes.filter((f) => f.status === "pending").length;

  const navItems: {
    id: TabId;
    label: string;
    eyebrow: string;
    icon: React.ReactNode;
    badge?: number;
  }[] = [
    {
      id: "overview",
      label: "حضور اليوم والإجماع",
      eyebrow: "النظرة العامة · الإجماع اللامركزي",
      icon: <Activity className="h-4 w-4" />,
    },
    {
      id: "checkins",
      label: "سجلات الحضور والالتزام",
      eyebrow: "المراجعة · سجلات الحضور الموثّقة",
      icon: <Award className="h-4 w-4" />,
    },
    {
      id: "users",
      label: "المشرفون والطلاب",
      eyebrow: "الثقة التدريجية · القائمة المطلقة",
      icon: <Users className="h-4 w-4" />,
    },
    {
      id: "campaigns",
      label: "الحملة والأعذار",
      eyebrow: "إدارة الحملة · طلبات التجميد",
      icon: <CalendarCog className="h-4 w-4" />,
      badge: pendingFreezesCount || undefined,
    },
    {
      id: "points",
      label: "نظام النقاط",
      eyebrow: "القواعد · النقاط المتزايدة · التعديل اليدوي",
      icon: <Sparkles className="h-4 w-4" />,
    },
    {
      id: "transparency",
      label: "الشفافية الرقابية",
      eyebrow: "متابعة المشرفين · نصاب التأييد",
      icon: <Eye className="h-4 w-4" />,
      badge:
        overview?.metrics.disputed_count ||
        overview?.metrics.awaiting_quorum ||
        undefined,
    },
    {
      id: "mosques",
      label: "المساجد والمواقيت",
      eyebrow: "المساجد المشاركة · نافذة 30 دقيقة",
      icon: <Building2 className="h-4 w-4" />,
    },
    {
      id: "audit",
      label: "سجل التدقيق الكمّي",
      eyebrow: "NIST FIPS 204 · ML-DSA-65 + SHA3-256",
      icon: <Lock className="h-4 w-4" />,
    },
  ];

  const activeNav = navItems.find((n) => n.id === activeTab) || navItems[0];

  return (
    <div className="flex min-h-dvh flex-col overflow-x-clip bg-[var(--paper)] text-[var(--night)] lg:flex-row">
      {/* Sidebar — Deep Fajr Night (#15242F), sticky compact header on mobile */}
      <aside className="sticky top-0 z-30 flex w-full flex-col justify-between bg-[var(--night)] px-4 py-2.5 text-[var(--ivory)] shadow-md lg:static lg:w-72 lg:shrink-0 lg:px-6 lg:py-8 lg:shadow-none">
        <div>
          {/* Official Lockup (clear space, zero distortion/shadow) */}
          <div className="flex items-center justify-between lg:mb-10">
            <a href="./" className="block py-0.5">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img
                src="/brand/lockup-light.png"
                alt="رجال الفجر"
                className="h-8 w-auto object-contain lg:h-11"
              />
            </a>
            <button
              type="button"
              onClick={() => setMobileMenuOpen(!mobileMenuOpen)}
              aria-expanded={mobileMenuOpen}
              aria-controls="admin-sidebar-nav"
              className="fajr-press inline-flex min-h-11 items-center justify-center rounded-[14px] bg-[var(--slate)] px-4 py-2 text-xs font-bold text-[var(--amber)] lg:hidden"
            >
              {mobileMenuOpen ? "إغلاق" : "القائمة"}
            </button>
          </div>

          <nav
            id="admin-sidebar-nav"
            aria-label="أقسام لوحة الإدارة"
            className={`mt-4 space-y-1.5 lg:mt-0 lg:block ${
              mobileMenuOpen ? "block" : "hidden"
            }`}
          >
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
                  className={`flex min-h-11 w-full items-center justify-between rounded-[18px] px-4 py-3 text-sm transition ${
                    active
                      ? "bg-[var(--slate)] font-bold text-[var(--amber)]"
                      : "font-medium text-[var(--ivory)]/80 hover:bg-[var(--slate)]/55 hover:text-[var(--ivory)]"
                  }`}
                >
                  <span className="flex items-center gap-3">
                    <span className={active ? "text-[var(--amber)]" : "text-[var(--muted-dark)]"}>
                      {item.icon}
                    </span>
                    {item.label}
                  </span>
                  {item.badge ? (
                    <span className="tabular-nums rounded-full bg-[var(--amber)] px-2.5 py-0.5 text-[11px] font-bold text-[var(--night)]">
                      {item.badge}
                    </span>
                  ) : null}
                </button>
              );
            })}
          </nav>
        </div>

        {/* Sidebar Footer */}
        <div
          className={`mt-5 space-y-4 border-t border-[var(--ivory)]/10 pt-4 lg:mt-8 lg:block lg:pt-5 ${
            mobileMenuOpen ? "block" : "hidden"
          }`}
        >
          <div className="rounded-[18px] bg-[var(--slate)] p-4">
            <div className="flex items-center gap-2 text-xs font-bold text-[var(--present)]">
              <Lock className="h-3.5 w-3.5 shrink-0" />
              سلسلة ML-DSA-65 الكمّية
            </div>
            <p className="mt-1 text-[11px] text-[var(--muted-dark)]">
              {auditVerification?.valid
                ? `سليمة 100% (${auditVerification.checked} سجلات موقّعة)`
                : "جارٍ التحقق الرياضي..."}
            </p>
          </div>

          <div className="flex items-center justify-between gap-2 px-1">
            <div className="min-w-0 space-y-0.5">
              <div className="truncate text-xs font-bold text-[var(--ivory)]">
                {authUser.name}
              </div>
              <div className="text-[11px] text-[var(--muted-dark)]">
                وصول إداري مقيّد · noindex
              </div>
            </div>
            <button
              type="button"
              onClick={handleLogout}
              className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-[14px] text-[var(--muted-dark)] transition hover:bg-[var(--slate)] hover:text-[var(--ivory)]"
              title="تسجيل الخروج"
              aria-label="تسجيل الخروج"
            >
              <LogOut className="h-4 w-4" />
            </button>
          </div>
        </div>
      </aside>

      {/* Main Warm Paper Canvas (#F4EAD8) */}
      <main className="min-w-0 max-w-full flex-1 overflow-x-clip px-4 py-3.5 sm:px-8 sm:py-7 lg:px-12 lg:py-10">
        {/* Compact mobile header so core metrics/data appear above the fold without scrolling */}
        <header className="mb-4 flex flex-col justify-between gap-2.5 sm:mb-8 sm:flex-row sm:flex-wrap sm:items-end sm:gap-4">
          <div className="min-w-0 space-y-0.5 sm:space-y-1">
            <div className="hidden text-xs font-bold text-[var(--accent-light)] sm:block">
              {activeNav.eyebrow}
            </div>
            <div className="flex items-center justify-between gap-2">
              <h1 className="font-display text-xl text-[var(--night)] sm:text-3xl lg:text-4xl">
                {activeNav.label}
              </h1>
              <button
                type="button"
                onClick={refreshAll}
                disabled={loading}
                aria-label="تحديث البيانات"
                className="fajr-press inline-flex min-h-11 shrink-0 items-center gap-1.5 rounded-[14px] bg-[var(--ivory)] px-3 py-2 text-xs font-bold text-[var(--night)] transition hover:bg-white sm:hidden"
              >
                <RefreshCw className={`h-3.5 w-3.5 ${loading ? "animate-spin" : ""}`} />
                تحديث
              </button>
            </div>
            <p className="text-xs leading-5 text-[var(--dusk)] sm:text-sm sm:leading-6">
              {overview?.campaign?.name || "حملة رجال الفجر"} ·{" "}
              <strong className="text-[var(--night)]">
                {overview?.campaign?.checkin_window_minutes || 30} د
              </strong>{" "}
              ·{" "}
              <span dir="ltr" className="font-mono text-xs font-semibold">
                {overview?.today || "—"}
              </span>
            </p>
          </div>

          <div className="hidden flex-wrap items-center gap-2.5 sm:flex">
            {overview?.pqc_audit_integrity && (
              <div
                className={`fajr-pill !px-3 !py-1.5 !text-xs ${
                  overview.pqc_audit_integrity.valid
                    ? "fajr-pill-present"
                    : "fajr-pill-action"
                }`}
              >
                <ShieldCheck className="h-4 w-4 shrink-0" />
                {overview.pqc_audit_integrity.valid
                  ? "توثيق كمّي سليم (ML-DSA-65)"
                  : "تنبيه سلامة السلسلة"}
              </div>
            )}
            <button
              type="button"
              onClick={refreshAll}
              disabled={loading}
              className="fajr-press inline-flex min-h-11 items-center gap-2 rounded-[14px] bg-[var(--ivory)] px-4 py-2 text-xs font-bold text-[var(--night)] transition hover:bg-white"
            >
              <RefreshCw className={`h-3.5 w-3.5 ${loading ? "animate-spin" : ""}`} />
              تحديث
            </button>
          </div>
        </header>

        {toast && (
          <div
            role="status"
            aria-live="polite"
            className="fajr-pop-in mb-4 flex items-center justify-between rounded-[18px] bg-[var(--present)] px-5 py-3.5 text-sm font-bold text-[var(--night)] sm:mb-6"
          >
            <span>{toast}</span>
            <button
              type="button"
              onClick={() => setToast(null)}
              className="fajr-press min-h-10 px-2 text-xs underline underline-offset-4"
            >
              إخفاء
            </button>
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 1: OVERVIEW                                                    */}
        {/* ================================================================= */}
        {activeTab === "overview" && overview && (
          <div className="space-y-6 sm:space-y-8">
            {/* Warm Sand KPI Boxes FIRST so core data is visible immediately on mobile without scrolling */}
            <div className="grid grid-cols-2 gap-3 sm:gap-4 xl:grid-cols-4">
              <StatCard
                label="تم التسجيل اليوم"
                value={overview.metrics.today_approved}
                sub={`${overview.metrics.awaiting_quorum} قيد المراجعة`}
                pillClass="fajr-pill-present"
                icon={<CheckCircle2 className="h-4 w-4" />}
              />
              <StatCard
                label="قائمة الثقة المطلقة"
                value={overview.metrics.absolute_trusted_count}
                sub={`من أصل ${overview.metrics.total_coordinators} مشرفين`}
                pillClass="fajr-pill-pending"
                icon={<Sparkles className="h-4 w-4" />}
              />
              <StatCard
                label="الطلاب المشاركون"
                value={overview.metrics.total_students}
                sub={`${overview.metrics.total_mosques} مساجد نشطة`}
                pillClass="fajr-pill-unrecorded"
                icon={<Users className="h-4 w-4" />}
              />
              <StatCard
                label="بحاجة لإجراء"
                value={
                  overview.metrics.disputed_count +
                  overview.metrics.sybil_islands_rejected
                }
                sub={`${overview.metrics.disputed_count} اعتراض · ${overview.metrics.sybil_islands_rejected} معزولة`}
                pillClass="fajr-pill-action"
                icon={<ShieldAlert className="h-4 w-4" />}
              />
            </div>

            <div className="grid grid-cols-1 gap-7 xl:grid-cols-3">
              {/* Mosque Quorum Runs — Mobile Cards + Desktop Pill Row Table */}
              <section className="min-w-0 xl:col-span-2">
                <div className="mb-3 flex items-center justify-between gap-2">
                  <h2 className="font-display text-lg text-[var(--night)]">
                    جولات الإجماع اللامركزي للمساجد
                  </h2>
                  <span className="shrink-0 text-xs font-bold text-[var(--accent-light)]">
                    Mutual BLE Graph
                  </span>
                </div>

                {overview.recent_quorums.length === 0 ? (
                  <div className="flex flex-col items-start justify-between gap-4 rounded-[24px] bg-[var(--ivory)] p-5 sm:flex-row sm:items-center sm:p-6">
                    <div>
                      <h3 className="font-display text-base text-[var(--night)]">
                        لا توجد جولات حضور مسجّلة بعد
                      </h3>
                      <p className="mt-1 text-sm text-[var(--dusk)]">
                        أضف أول مسجد ومشرفي الثقة المطلقة لتظهر جولات إجماع الفجر هنا فور بدء الحملة.
                      </p>
                    </div>
                    <button
                      type="button"
                      onClick={() => {
                        setActiveTab("mosques");
                        setShowAddMosque(true);
                      }}
                      className="fajr-press min-h-11 w-full shrink-0 rounded-[14px] bg-[var(--amber)] px-5 py-2.5 text-sm font-bold text-[var(--night)] transition hover:brightness-105 sm:w-auto"
                    >
                      إضافة أول مسجد
                    </button>
                  </div>
                ) : (
                  <>
                    <div className="space-y-3 md:hidden">
                      {overview.recent_quorums.map((q) => (
                        <div key={q.id} className="space-y-2.5 rounded-[20px] bg-[var(--ivory)] p-4">
                          <div className="flex flex-wrap items-center justify-between gap-2">
                            <div className="font-bold text-[var(--night)]">
                              {q.mosque?.name || `#${q.mosque_id}`}
                            </div>
                            <span className="fajr-pill fajr-pill-present">
                              {q.status === "valid"
                                ? "تم التسجيل"
                                : q.status === "cold_start_valid"
                                  ? "نصاب تأسيسي"
                                  : q.status}
                            </span>
                          </div>
                          <div className="flex flex-wrap items-center gap-2 text-xs text-[var(--dusk)]">
                            <span className="font-mono" dir="ltr">{q.fajr_date}</span>
                            <span>·</span>
                            <span className="tabular-nums font-bold text-[var(--night)]">{q.main_cluster_size} أجهزة</span>
                            <span>·</span>
                            <span className="tabular-nums font-mono font-bold text-[var(--night)]">ثقة {q.cumulative_trust.toFixed(2)}</span>
                          </div>
                          {(q.has_absolute_anchor || q.sybil_islands_rejected > 0) && (
                            <div className="flex flex-wrap gap-2">
                              {q.has_absolute_anchor && (
                                <span className="fajr-pill fajr-pill-pending !py-0.5 !text-[11px]">ثقة مطلقة</span>
                              )}
                              {q.sybil_islands_rejected > 0 && (
                                <span className="fajr-pill fajr-pill-action !py-0.5 !text-[11px]">{q.sybil_islands_rejected} معزولة</span>
                              )}
                            </div>
                          )}
                        </div>
                      ))}
                    </div>
                    <div className="hidden overflow-x-auto md:block">
                      <table className="fajr-table text-sm">
                      <thead>
                        <tr>
                          <th>المسجد</th>
                          <th>التاريخ</th>
                          <th>العنقود الرئيسي</th>
                          <th>مجموع الثقة</th>
                          <th>جزر معزولة</th>
                          <th>الحالة</th>
                        </tr>
                      </thead>
                      <tbody>
                        {overview.recent_quorums.map((q) => (
                          <tr key={q.id}>
                            <td className="font-bold text-[var(--night)]">
                              {q.mosque?.name || `#${q.mosque_id}`}
                              {q.has_absolute_anchor && (
                                <span className="fajr-pill fajr-pill-pending mr-2 !py-0.5 !text-[10px]">
                                  ثقة مطلقة
                                </span>
                              )}
                            </td>
                            <td className="font-mono text-xs text-[var(--dusk)]" dir="ltr">
                              {q.fajr_date}
                            </td>
                            <td className="tabular-nums font-bold">
                              {q.main_cluster_size} أجهزة
                            </td>
                            <td className="tabular-nums font-mono text-xs font-bold">
                              {q.cumulative_trust.toFixed(2)}
                            </td>
                            <td className="tabular-nums">
                              {q.sybil_islands_rejected > 0 ? (
                                <span className="fajr-pill fajr-pill-action">
                                  {q.sybil_islands_rejected} معزولة
                                </span>
                              ) : (
                                <span className="text-xs text-[var(--dusk)]">0</span>
                              )}
                            </td>
                            <td>
                              <span className="fajr-pill fajr-pill-present">
                                {q.status === "valid"
                                  ? "تم التسجيل"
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
                  </>
                )}
              </section>

              {/* Mosque Commitment Summary */}
              <section className="min-w-0">
                <div className="mb-3 flex items-center justify-between">
                  <h2 className="font-display text-lg text-[var(--night)]">
                    التزام المساجد
                  </h2>
                  <span className="text-xs font-bold text-[var(--accent-light)]">
                    المتوسط المرجّح
                  </span>
                </div>

                {overview.mosque_leaderboard.length === 0 ? (
                  <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-sm text-[var(--dusk)]">
                    تظهر خلاصة التزام المساجد تلقائياً بعد إضافة المساجد وتسجيل أول فجر.
                  </div>
                ) : (
                  <div className="space-y-3">
                    {overview.mosque_leaderboard.map((m) => (
                      <div
                        key={m.mosque_id}
                        className="flex items-center justify-between rounded-[20px] bg-[var(--ivory)] px-4 py-3.5"
                      >
                        <div className="flex items-center gap-3">
                          <span className="tabular-nums flex h-8 w-8 items-center justify-center rounded-[12px] bg-[var(--night)] font-display text-xs text-[var(--amber)]">
                            {m.rank}
                          </span>
                          <div>
                            <div className="text-sm font-bold text-[var(--night)]">
                              {m.mosque_name}
                            </div>
                            <div className="text-xs text-[var(--dusk)]">
                              {m.active_students} طلاب · متوسط {m.raw_avg_days} أيام
                            </div>
                          </div>
                        </div>
                        <div className="text-left">
                          <div className="tabular-nums font-mono text-sm font-bold text-[var(--night)]">
                            {m.bayesian_score.toFixed(2)}
                          </div>
                          <div className="text-[10px] text-[var(--accent-light)]">
                            مؤشر مرجّح
                          </div>
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </section>
            </div>

            {/* Dawn Lantern Architectural Motivation Banner placed after primary live metrics */}
            <DawnMotivationBanner
              campaignName={overview.campaign?.name || "حملة رجال الفجر"}
              todayApproved={overview.metrics.today_approved}
              totalStudents={overview.metrics.total_students}
              pointsBase={overview.campaign?.points_base || 10}
              pointsEarly={overview.campaign?.points_early || 5}
            />
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 2: CHECKINS & COMMITMENT                                       */}
        {/* ================================================================= */}
        {activeTab === "checkins" && (
          <div className="grid grid-cols-1 gap-7 xl:grid-cols-3">
            <section className="min-w-0 xl:col-span-2">
              <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
                <h2 className="font-display text-lg text-[var(--night)]">
                  سجلات الحضور الحية
                </h2>
                <button
                  type="button"
                  onClick={() => token && fajrApi.downloadAttendanceCsv(token)}
                  className="fajr-press inline-flex min-h-11 items-center gap-2 rounded-[14px] bg-[var(--night)] px-4 py-2 text-xs font-bold text-[var(--ivory)] transition hover:bg-[var(--slate)]"
                >
                  <Download className="h-3.5 w-3.5 text-[var(--amber)]" />
                  تصدير Excel (CSV)
                </button>
              </div>

              {checkins.length === 0 ? (
                <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-sm text-[var(--dusk)]">
                  لا توجد سجلات حضور مسجّلة حتى الآن.
                </div>
              ) : (
                <>
                  <div className="space-y-3 md:hidden">
                    {checkins.map((c) => {
                      const st = checkinStatusMeta(c.status);
                      return (
                        <div key={c.id} className="space-y-2.5 rounded-[20px] bg-[var(--ivory)] p-4">
                          <div className="flex flex-wrap items-start justify-between gap-2">
                            <div>
                              <div className="font-bold text-[var(--night)]">{c.student?.name || `#${c.id}`}</div>
                              <div className="text-xs text-[var(--dusk)]">
                                {ageLabel(c.student?.age_group || "child")} · {c.checked_in_mosque?.name || "—"}
                              </div>
                            </div>
                            <span className={`fajr-pill ${st.pillClass}`}>{st.label}</span>
                          </div>
                          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-[var(--border)] pt-2 text-xs">
                            <span className="text-[var(--dusk)]">{methodLabel(c.primary_method)} · <span dir="ltr" className="font-mono">{c.fajr_date}</span></span>
                            <div className="flex items-center gap-2">
                              <span className="tabular-nums font-mono font-bold text-[var(--night)]">{Math.round(c.confidence_score * 100)}%</span>
                              <span className="tabular-nums font-mono font-bold text-[var(--emerald)]">+{c.points_awarded}</span>
                            </div>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                  <div className="hidden overflow-x-auto md:block">
                    <table className="fajr-table text-sm">
                    <thead>
                      <tr>
                        <th>الطالب</th>
                        <th>المسجد والتاريخ</th>
                        <th>الطريقة</th>
                        <th>الثقة</th>
                        <th>النقاط</th>
                        <th>الحالة</th>
                      </tr>
                    </thead>
                    <tbody>
                      {checkins.map((c) => {
                        const st = checkinStatusMeta(c.status);
                        return (
                          <tr key={c.id}>
                            <td className="font-bold text-[var(--night)]">
                              {c.student?.name || `#${c.id}`}
                              <div className="text-[11px] font-normal text-[var(--dusk)]">
                                {ageLabel(c.student?.age_group || "child")}
                              </div>
                            </td>
                            <td className="text-xs">
                              <div className="font-semibold">
                                {c.checked_in_mosque?.name || "—"}
                              </div>
                              <div className="font-mono text-[11px] text-[var(--dusk)]" dir="ltr">
                                {c.fajr_date}
                              </div>
                            </td>
                            <td className="text-xs font-medium text-[var(--dusk)]">
                              {methodLabel(c.primary_method)}
                            </td>
                            <td className="tabular-nums font-mono text-xs font-bold">
                              {Math.round(c.confidence_score * 100)}%
                              {c.peer_edge_count > 0 && (
                                <span className="mr-1 text-[10px] font-normal text-[var(--dusk)]">
                                  ({c.peer_edge_count} BLE)
                                </span>
                              )}
                            </td>
                            <td className="tabular-nums font-mono text-xs font-bold text-[var(--emerald)]">
                              +{c.points_awarded}
                            </td>
                            <td>
                              <span className={`fajr-pill ${st.pillClass}`}>
                                {st.label}
                              </span>
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
                </>
              )}
            </section>

            <section className="min-w-0">
              <div className="mb-3 flex items-center justify-between">
                <h2 className="font-display text-lg text-[var(--night)]">
                  مواظبة الطلاب
                </h2>
                <span className="text-xs font-bold text-[var(--accent-light)]">
                  السلسلة والتبكير
                </span>
              </div>

              {studentRankings.length === 0 ? (
                <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-sm text-[var(--dusk)]">
                  سيظهر سجل المواظبة والنقاط فور اعتماد أول أيام الحضور.
                </div>
              ) : (
                <div className="space-y-2.5">
                  {studentRankings.map((s) => (
                    <div
                      key={s.student_id}
                      className="flex items-center justify-between rounded-[20px] bg-[var(--ivory)] px-4 py-3"
                    >
                      <div className="flex items-center gap-3">
                        <span className="tabular-nums flex h-8 w-8 items-center justify-center rounded-[12px] bg-[var(--night)] font-display text-xs text-[var(--amber)]">
                          {s.rank}
                        </span>
                        <div>
                      <div className="text-sm font-bold text-[var(--night)]">
                        {s.student_name}
                        <span className="fajr-pill fajr-pill-pending me-2 ms-2 !py-0.5 !text-[10px]">
                          {resolveFajrTier(s.approved_days).titleAr}
                        </span>
                      </div>
                          <div className="text-xs text-[var(--dusk)]">
                            {s.current_streak} أيام متواصلة · تبكير {s.early_count} · ثقة{" "}
                            {Math.round(s.trust_score * 100)}%
                          </div>
                        </div>
                      </div>
                      <span className="fajr-pill fajr-pill-present tabular-nums font-mono">
                        {s.total_points} ن
                      </span>
                    </div>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 3: USERS & TRUST CONTROL                                       */}
        {/* ================================================================= */}
        {activeTab === "users" && (
          <div className="space-y-6">
            <div className="flex flex-col gap-3 sm:flex-row sm:flex-wrap sm:items-center sm:justify-between">
              <div className="flex flex-col gap-2.5 sm:flex-row sm:flex-wrap sm:items-center">
                <div className="relative w-full sm:w-64">
                  <label htmlFor="users-search-input" className="sr-only">
                    بحث عن مستخدم بالاسم أو الكود
                  </label>
                  <Search
                    className="pointer-events-none absolute right-3.5 top-3.5 h-4 w-4 text-[var(--dusk)]"
                    aria-hidden="true"
                  />
                  <input
                    id="users-search-input"
                    type="search"
                    value={searchTerm}
                    onChange={(e) => setSearchTerm(e.target.value)}
                    placeholder="بحث بالاسم أو الكود..."
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] py-2.5 pr-10 pl-4 text-base text-[var(--night)] outline-none focus:border-[var(--night)] sm:text-sm"
                  />
                </div>
                <div>
                  <label htmlFor="users-role-filter" className="sr-only">
                    تصفية حسب الدور
                  </label>
                  <select
                    id="users-role-filter"
                    aria-label="تصفية حسب الدور"
                    value={roleFilter}
                    onChange={(e) => setRoleFilter(e.target.value)}
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base font-medium text-[var(--night)] outline-none sm:w-auto sm:text-sm"
                  >
                    <option value="">كل الأدوار</option>
                    <option value="coordinator">المشرفون والمنسّقون</option>
                    <option value="student">الطلاب</option>
                  </select>
                </div>
                {usersLoading && (
                  <span className="inline-flex items-center gap-1.5 text-xs font-bold text-[var(--dusk)]" role="status">
                    <RefreshCw className="h-3.5 w-3.5 animate-spin" aria-hidden="true" />
                    جارٍ البحث...
                  </span>
                )}
              </div>

              <button
                type="button"
                onClick={() => setShowAddUser(!showAddUser)}
                className="fajr-press inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-[14px] bg-[var(--amber)] px-5 py-2.5 text-sm font-bold text-[var(--night)] transition hover:brightness-105 sm:w-auto"
              >
                <Plus className="h-4 w-4 shrink-0" />
                إضافة طالب / مشرف
              </button>
            </div>

            {showAddUser && (
              <form
                onSubmit={handleCreateUser}
                className="grid grid-cols-1 gap-3.5 rounded-[24px] bg-[var(--sand-panel)] p-5 sm:p-6 md:grid-cols-3"
              >
                <div className="space-y-1">
                  <label htmlFor="new-user-name" className="block text-xs font-bold text-[var(--night)]">
                    الاسم الكامل
                  </label>
                  <input
                    id="new-user-name"
                    required
                    value={newUserName}
                    onChange={(e) => setNewUserName(e.target.value)}
                    placeholder="الاسم الكامل للطالب أو المشرف"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  />
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-user-role" className="block text-xs font-bold text-[var(--night)]">
                    الدور
                  </label>
                  <select
                    id="new-user-role"
                    value={newUserRole}
                    onChange={(e) =>
                      setNewUserRole(e.target.value as "student" | "coordinator")
                    }
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  >
                    <option value="student">طالب</option>
                    <option value="coordinator">مشرف / منسّق (يبدأ بثقة 10%)</option>
                  </select>
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-user-mosque" className="block text-xs font-bold text-[var(--night)]">
                    المسجد
                  </label>
                  <select
                    id="new-user-mosque"
                    value={newUserMosqueId}
                    onChange={(e) => setNewUserMosqueId(e.target.value)}
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  >
                    {mosques.length === 0 ? (
                      <option value="">أضف مسجداً أولاً من تبويب المساجد</option>
                    ) : (
                      mosques.map((m) => (
                        <option key={m.id} value={m.id}>
                          {m.name}
                        </option>
                      ))
                    )}
                  </select>
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-user-age" className="block text-xs font-bold text-[var(--night)]">
                    الفئة العمرية
                  </label>
                  <select
                    id="new-user-age"
                    value={newUserAge}
                    onChange={(e) =>
                      setNewUserAge(
                        e.target.value as "child" | "middle" | "high" | "adult"
                      )
                    }
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  >
                    <option value="child">ابتدائي (أطفال)</option>
                    <option value="middle">إعدادي</option>
                    <option value="high">ثانوي</option>
                    <option value="adult">بالغ / مشرف</option>
                  </select>
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-user-pin" className="block text-xs font-bold text-[var(--night)]">
                    رمز PIN (4-6 أرقام)
                  </label>
                  <input
                    id="new-user-pin"
                    required
                    value={newUserPin}
                    onChange={(e) => setNewUserPin(e.target.value)}
                    placeholder="1234"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 font-mono text-base sm:text-sm"
                    dir="ltr"
                  />
                </div>
                <label className="flex min-h-11 items-center gap-2.5 self-end text-sm font-medium text-[var(--night)]">
                  <input
                    type="checkbox"
                    checked={newUserHasPhone}
                    onChange={(e) => setNewUserHasPhone(e.target.checked)}
                    className="h-5 w-5 accent-[var(--night)]"
                  />
                  يمتلك هاتفاً شخصياً
                </label>
                <div className="flex justify-end gap-2.5 md:col-span-3">
                  <button
                    type="button"
                    onClick={() => setShowAddUser(false)}
                    className="min-h-11 flex-1 rounded-[14px] bg-[var(--ivory)] px-4 py-2.5 text-sm font-bold text-[var(--night)] sm:flex-none"
                  >
                    إلغاء
                  </button>
                  <button
                    type="submit"
                    disabled={mosques.length === 0}
                    className="min-h-11 flex-1 rounded-[14px] bg-[var(--night)] px-5 py-2.5 text-sm font-bold text-[var(--amber)] disabled:opacity-40 sm:flex-none"
                  >
                    حفظ الحساب
                  </button>
                </div>
              </form>
            )}

            {/* Mobile Stacked User Cards (zero table clipping on phones) */}
            <div className="space-y-3 md:hidden">
              {users.map((u) => {
                const pct = Math.round(u.effective_trust_score * 100);
                return (
                  <div key={u.id} className="space-y-3 rounded-[20px] bg-[var(--ivory)] p-4">
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <div className="font-bold text-[var(--night)]">{u.name}</div>
                        <div className="mt-0.5 text-xs text-[var(--dusk)]">
                          {roleLabel(u.role)} · {ageLabel(u.age_group)}
                        </div>
                        <div className="mt-0.5 font-mono text-[11px] text-[var(--dusk)]">
                          كود: {u.short_code || "—"} · {u.mosque?.name || "عام"} ·{" "}
                          {u.has_phone ? "معه هاتف" : "بلا هاتف"}
                        </div>
                      </div>
                      {u.is_absolute_trusted ? (
                        <span className="fajr-pill fajr-pill-pending shrink-0">
                          <Sparkles className="h-3.5 w-3.5" />
                          ثقة مطلقة
                        </span>
                      ) : u.slashed_until ? (
                        <span className="fajr-pill fajr-pill-action shrink-0">
                          <ShieldAlert className="h-3.5 w-3.5" />
                          بحاجة لإجراء
                        </span>
                      ) : (
                        <span className="fajr-pill fajr-pill-unrecorded shrink-0">
                          تدريجية
                        </span>
                      )}
                    </div>
                    <div className="flex items-center gap-3">
                      <div className="h-2.5 flex-1 overflow-hidden rounded-full bg-[var(--sand-panel)]">
                        <div
                          className="h-full rounded-full"
                          style={{
                            width: `${pct}%`,
                            backgroundColor: u.is_absolute_trusted
                              ? "var(--amber)"
                              : pct >= 70
                                ? "var(--emerald)"
                                : pct === 0
                                  ? "var(--crimson)"
                                  : "var(--slate)",
                          }}
                        />
                      </div>
                      <span className="tabular-nums font-mono text-xs font-bold text-[var(--night)]">
                        {pct}%
                      </span>
                    </div>
                    {u.role !== "super_admin" && (
                      <button
                        type="button"
                        onClick={() => setTrustTarget(u)}
                        className="fajr-press min-h-11 w-full rounded-[12px] bg-[var(--night)] px-4 py-2.5 text-xs font-bold text-[var(--ivory)]"
                      >
                        تعديل الثقة / القائمة المطلقة
                      </button>
                    )}
                  </div>
                );
              })}
            </div>

            <div className="hidden overflow-x-auto md:block">
              <table className="fajr-table text-sm">
                <thead>
                  <tr>
                    <th>الاسم والكود</th>
                    <th>الدور والفئة</th>
                    <th>المسجد</th>
                    <th>درجة الموثوقية</th>
                    <th>التصنيف</th>
                    <th>تحكم السوبر أدمن</th>
                  </tr>
                </thead>
                <tbody>
                  {users.map((u) => {
                    const pct = Math.round(u.effective_trust_score * 100);
                    return (
                      <tr key={u.id}>
                        <td>
                          <div className="font-bold text-[var(--night)]">
                            {u.name}
                          </div>
                          <div className="font-mono text-[11px] text-[var(--dusk)]">
                            كود: {u.short_code || "—"} ·{" "}
                            {u.has_phone ? "معه هاتف" : "بلا هاتف (ابتدائي)"}
                          </div>
                        </td>
                        <td>
                          <div className="text-xs font-bold">{roleLabel(u.role)}</div>
                          <div className="text-[11px] text-[var(--dusk)]">
                            {ageLabel(u.age_group)}
                          </div>
                        </td>
                        <td className="text-xs font-medium">
                          {u.mosque?.name || "—"}
                        </td>
                        <td>
                          <div className="flex items-center gap-2.5">
                            <div className="h-2.5 w-24 overflow-hidden rounded-full bg-[var(--sand-panel)]">
                              <div
                                className="h-full rounded-full"
                                style={{
                                  width: `${pct}%`,
                                  backgroundColor: u.is_absolute_trusted
                                    ? "var(--amber)"
                                    : pct >= 70
                                      ? "var(--emerald)"
                                      : pct === 0
                                        ? "var(--crimson)"
                                        : "var(--slate)",
                                }}
                              />
                            </div>
                            <span className="tabular-nums font-mono text-xs font-bold">
                              {pct}%
                            </span>
                          </div>
                        </td>
                        <td>
                          {u.is_absolute_trusted ? (
                            <span className="fajr-pill fajr-pill-pending">
                              <Sparkles className="h-3.5 w-3.5" />
                              ثقة مطلقة
                            </span>
                          ) : u.slashed_until ? (
                            <span className="fajr-pill fajr-pill-action">
                              <ShieldAlert className="h-3.5 w-3.5" />
                              بحاجة لإجراء
                            </span>
                          ) : (
                            <span className="fajr-pill fajr-pill-unrecorded">
                              ثقة تدريجية
                            </span>
                          )}
                        </td>
                        <td>
                          {u.role !== "super_admin" && (
                            <button
                              type="button"
                              onClick={() => setTrustTarget(u)}
                              className="rounded-[12px] bg-[var(--night)] px-3.5 py-2 text-xs font-bold text-[var(--ivory)] transition hover:bg-[var(--slate)]"
                            >
                              تعديل الثقة / المطلقة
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

        {/* ================================================================= */}
        {/* TAB 4: CAMPAIGNS & STREAK FREEZES                                  */}
        {/* ================================================================= */}
        {activeTab === "points" && token && (
          <PointsPanel token={token} campaigns={campaigns} users={users} notify={showNotice} />
        )}

        {activeTab === "campaigns" && (
          <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
            <section className="space-y-4">
              <h2 className="font-display text-lg text-[var(--night)]">
                إعدادات الحملة النشطة
              </h2>
              {campaigns.map((c) => (
                <div
                  key={c.id}
                  className="space-y-4 rounded-[24px] bg-[var(--ivory)] p-6"
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <div className="font-display text-base text-[var(--night)]">
                        {c.name}
                      </div>
                      <div className="mt-0.5 font-mono text-xs text-[var(--dusk)]" dir="ltr">
                        {String(c.starts_at).slice(0, 10)} → {String(c.ends_at).slice(0, 10)}
                      </div>
                    </div>
                    <span className="fajr-pill fajr-pill-present">
                      {c.status === "active" ? "حملة نشطة" : c.status}
                    </span>
                  </div>

                  <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
                    <div className="rounded-[16px] bg-[var(--sand-panel)] p-3 text-center">
                      <div className="text-[11px] text-[var(--dusk)]">نقاط الحضور</div>
                      <div className="tabular-nums font-display mt-1 text-lg text-[var(--night)]">
                        +{c.points_base}
                      </div>
                    </div>
                    <div className="rounded-[16px] bg-[var(--sand-panel)] p-3 text-center">
                      <div className="text-[11px] text-[var(--dusk)]">مكافأة التبكير</div>
                      <div className="tabular-nums font-display mt-1 text-lg text-[var(--night)]">
                        +{c.points_early}
                      </div>
                    </div>
                    <div className="rounded-[16px] bg-[var(--sand-panel)] p-3 text-center">
                      <div className="text-[11px] text-[var(--dusk)]">النافذة</div>
                      <div className="tabular-nums font-display mt-1 text-lg text-[var(--accent-light)]">
                        {c.checkin_window_minutes} د
                      </div>
                    </div>
                    <div className="rounded-[16px] bg-[var(--sand-panel)] p-3 text-center">
                      <div className="text-[11px] text-[var(--dusk)]">أعذار/شهر</div>
                      <div className="tabular-nums font-display mt-1 text-lg text-[var(--night)]">
                        {c.max_freezes_per_month}
                      </div>
                    </div>
                  </div>

                  <div className="flex flex-col gap-2.5 pt-1 sm:flex-row sm:flex-wrap">
                    <button
                      type="button"
                      onClick={() =>
                        handleUpdateCampaignField(c.id, {
                          points_early: c.points_early === 5 ? 7 : 5,
                        })
                      }
                      className="fajr-press min-h-11 rounded-[14px] bg-[var(--paper)] px-4 py-2.5 text-xs font-bold text-[var(--night)] transition hover:bg-[var(--amber)]"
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
                      className="fajr-press min-h-11 rounded-[14px] bg-[var(--paper)] px-4 py-2.5 text-xs font-bold text-[var(--night)] transition hover:bg-[var(--present)]"
                    >
                      النصاب التأسيسي: {c.quorum_min_devices} أجهزة (تبديل)
                    </button>
                  </div>
                </div>
              ))}
            </section>

            <section className="space-y-4">
              <div>
                <h2 className="font-display text-lg text-[var(--night)]">
                  طلبات الأعذار وتجميد السلسلة
                </h2>
                <p className="mt-1 text-xs text-[var(--dusk)]">
                  قبول عذر المرض أو السفر يحفظ استمرارية الطالب دون لوم أو انقطاع.
                </p>
              </div>
              <div className="space-y-3">
                {freezes.length === 0 ? (
                  <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-sm text-[var(--dusk)]">
                    لا توجد طلبات أعذار قيد المراجعة حالياً.
                  </div>
                ) : (
                  freezes.map((f) => (
                    <div
                      key={f.id}
                      className="flex flex-wrap items-center justify-between gap-3 rounded-[20px] bg-[var(--ivory)] p-4"
                    >
                      <div>
                        <div className="text-sm font-bold text-[var(--night)]">
                          {f.student?.name || `#${f.student_id}`}{" "}
                          <span className="font-mono text-xs font-normal text-[var(--dusk)]" dir="ltr">
                            ({f.fajr_date})
                          </span>
                        </div>
                        <div className="mt-0.5 text-xs text-[var(--dusk)]">
                          العذر: {f.reason}
                        </div>
                      </div>
                      {f.status === "pending" ? (
                        <div className="flex gap-2">
                          <button
                            type="button"
                            onClick={() => handleDecideFreeze(f.id, "approved")}
                            className="min-h-11 rounded-[12px] bg-[var(--present)] px-3.5 py-2 text-xs font-bold text-[var(--night)]"
                          >
                            قبول العذر
                          </button>
                          <button
                            type="button"
                            onClick={() => handleDecideFreeze(f.id, "rejected")}
                            className="min-h-11 rounded-[12px] bg-[var(--action-needed)] px-3.5 py-2 text-xs font-bold text-[var(--night)]"
                          >
                            رفض
                          </button>
                        </div>
                      ) : (
                        <span
                          className={`fajr-pill ${
                            f.status === "approved"
                              ? "fajr-pill-present"
                              : "fajr-pill-action"
                          }`}
                        >
                          {f.status === "approved" ? "تم القبول" : "مرفوض"}
                        </span>
                      )}
                    </div>
                  ))
                )}
              </div>
            </section>
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 5: SUPERVISOR TRANSPARENCY                                     */}
        {/* ================================================================= */}
        {activeTab === "transparency" && overview && (
          <div className="space-y-4">
            <div className="rounded-[24px] bg-[var(--sand-panel)] p-5">
              <h2 className="font-display text-base text-[var(--night)]">
                سجل الشفافية الحي بين المشرفين
              </h2>
              <p className="mt-1 text-xs leading-6 text-[var(--dusk)]">
                كل تسجيل إشرافي مباشر أو طلب إكمال نصاب يظهر فورياً لباقي مشرفي
                المسجد مع إمكانية الاعتراض والمراجعة.
              </p>
            </div>

            {overview.recent_transparency.length === 0 ? (
              <div className="rounded-[24px] bg-[var(--ivory)] p-6 text-sm text-[var(--dusk)]">
                لا توجد أحداث رقابية مسجّلة بعد.
              </div>
            ) : (
              <div className="space-y-3">
                {overview.recent_transparency.map((ev) => (
                  <div
                    key={ev.id}
                    className={`rounded-[20px] p-5 ${
                      ev.disputed_at
                        ? "bg-[var(--action-needed)]"
                        : "bg-[var(--ivory)]"
                    }`}
                  >
                    <div className="flex flex-wrap items-start justify-between gap-3">
                      <div className="space-y-2">
                        <div className="flex flex-wrap items-center gap-2">
                          <span className="rounded-full bg-[var(--night)] px-3 py-1 text-[11px] font-bold text-[var(--amber)]">
                            {ev.mosque?.name || `#${ev.mosque_id}`}
                          </span>
                          <span className="font-mono text-xs text-[var(--dusk)]" dir="ltr">
                            {ev.fajr_date}
                          </span>
                          <span className="fajr-pill fajr-pill-present">
                            أُشعِر {ev.notified_supervisors_count} مشرفين
                          </span>
                        </div>
                        <p className="text-sm font-medium text-[var(--night)]">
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
                            className="min-h-11 rounded-[12px] bg-[var(--present)] px-3.5 py-2 text-xs font-bold text-[var(--night)]"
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
                            className="min-h-11 rounded-[12px] bg-[var(--night)] px-3.5 py-2 text-xs font-bold text-[var(--ivory)]"
                          >
                            رفض + سحب الثقة
                          </button>
                        </div>
                      )}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 6: MOSQUES & FAJR WINDOWS                                      */}
        {/* ================================================================= */}
        {activeTab === "mosques" && (
          <div className="space-y-6">
            <div className="flex justify-end">
              <button
                type="button"
                onClick={() => setShowAddMosque(!showAddMosque)}
                className="fajr-press inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-[14px] bg-[var(--amber)] px-5 py-2.5 text-sm font-bold text-[var(--night)] transition hover:brightness-105 sm:w-auto"
              >
                <Plus className="h-4 w-4 shrink-0" />
                إضافة مسجد جديد
              </button>
            </div>

            {showAddMosque && (
              <form
                onSubmit={handleCreateMosque}
                className="grid grid-cols-1 gap-3.5 rounded-[24px] bg-[var(--sand-panel)] p-5 sm:p-6 md:grid-cols-3"
              >
                <div className="space-y-1">
                  <label htmlFor="new-mosque-name" className="block text-xs font-bold text-[var(--night)]">
                    اسم المسجد
                  </label>
                  <input
                    id="new-mosque-name"
                    required
                    value={newMosqueName}
                    onChange={(e) => setNewMosqueName(e.target.value)}
                    placeholder="اسم المسجد"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  />
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-mosque-city" className="block text-xs font-bold text-[var(--night)]">
                    المدينة
                  </label>
                  <input
                    id="new-mosque-city"
                    required
                    value={newMosqueCity}
                    onChange={(e) => setNewMosqueCity(e.target.value)}
                    placeholder="المدينة"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 text-base sm:text-sm"
                  />
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-mosque-iqamah" className="block text-xs font-bold text-[var(--night)]">
                    دقائق الإقامة بعد الأذان
                  </label>
                  <input
                    id="new-mosque-iqamah"
                    required
                    value={newMosqueIqamah}
                    onChange={(e) => setNewMosqueIqamah(e.target.value)}
                    placeholder="20"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 font-mono text-base sm:text-sm"
                    dir="ltr"
                  />
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-mosque-lat" className="block text-xs font-bold text-[var(--night)]">
                    خط العرض (Latitude)
                  </label>
                  <input
                    id="new-mosque-lat"
                    required
                    value={newMosqueLat}
                    onChange={(e) => setNewMosqueLat(e.target.value)}
                    placeholder="31.9539"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 font-mono text-base sm:text-sm"
                    dir="ltr"
                  />
                </div>
                <div className="space-y-1">
                  <label htmlFor="new-mosque-lng" className="block text-xs font-bold text-[var(--night)]">
                    خط الطول (Longitude)
                  </label>
                  <input
                    id="new-mosque-lng"
                    required
                    value={newMosqueLng}
                    onChange={(e) => setNewMosqueLng(e.target.value)}
                    placeholder="35.9106"
                    className="min-h-11 w-full rounded-[14px] border border-[var(--border)] bg-[var(--ivory)] px-4 py-2.5 font-mono text-base sm:text-sm"
                    dir="ltr"
                  />
                </div>
                <div className="flex items-end justify-end gap-2.5">
                  <button
                    type="button"
                    onClick={() => setShowAddMosque(false)}
                    className="min-h-11 flex-1 rounded-[14px] bg-[var(--ivory)] px-4 py-2.5 text-sm font-bold text-[var(--night)] sm:flex-none"
                  >
                    إلغاء
                  </button>
                  <button
                    type="submit"
                    className="min-h-11 flex-1 rounded-[14px] bg-[var(--night)] px-5 py-2.5 text-sm font-bold text-[var(--amber)] sm:flex-none"
                  >
                    حفظ المسجد
                  </button>
                </div>
              </form>
            )}

            {mosques.length === 0 ? (
              <div className="rounded-[24px] bg-[var(--ivory)] p-8 text-center">
                <h3 className="font-display text-lg text-[var(--night)]">
                  ابدأ بإضافة أول مسجد في الحملة
                </h3>
                <p className="mt-1.5 text-sm text-[var(--dusk)]">
                  بعد إدخال إحداثيات المسجد، تُحسب نافذة الـ 30 دقيقة بعد أذان الفجر تلقائياً وتُرسل للهواتف للعمل أوفلاين.
                </p>
              </div>
            ) : (
              <div className="grid grid-cols-1 gap-5 md:grid-cols-2">
                {mosques.map((m) => (
                  <div
                    key={m.id}
                    className="rounded-[24px] bg-[var(--ivory)] p-6"
                  >
                    <div className="flex items-start justify-between gap-2">
                      <div>
                        <h3 className="font-display text-lg text-[var(--night)]">
                          {m.name}
                        </h3>
                        <p className="mt-0.5 text-xs text-[var(--dusk)]">
                          {m.city} · النطاق: {m.geofence_radius_m}م · الحساب:{" "}
                          {m.calc_method}
                        </p>
                      </div>
                      <div className="flex items-center gap-2">
                        <span className="fajr-pill fajr-pill-pending">
                          {m.absolute_anchors_count || 0} ثقة مطلقة
                        </span>
                        <button
                          type="button"
                          onClick={() => {
                            setEditingMosqueId(editingMosqueId === m.id ? null : m.id);
                            setEditAdhanOffset(String(m.adhan_offset_min));
                            setEditIqamahOffset(String(m.iqamah_offset_min));
                            setEditRadius(String(m.geofence_radius_m));
                          }}
                          className="inline-flex min-h-11 min-w-11 items-center justify-center rounded-[12px] bg-[var(--sand-panel)] text-[var(--night)] hover:brightness-95"
                          title="ضبط الإقامة والإزاحة والنطاق"
                          aria-label={`ضبط إعدادات ${m.name}`}
                        >
                          <SlidersHorizontal className="h-4 w-4" />
                        </button>
                      </div>
                    </div>

                    {editingMosqueId === m.id && (
                      <div className="mt-4 grid grid-cols-3 gap-2.5 rounded-[18px] bg-[var(--sand-panel)] p-4 text-xs">
                        <label className="space-y-1 font-bold">
                          <span>إزاحة الأذان (د)</span>
                          <input
                            type="number"
                            value={editAdhanOffset}
                            onChange={(e) => setEditAdhanOffset(e.target.value)}
                            className="min-h-10 w-full rounded-[10px] bg-[var(--ivory)] px-2.5 py-1.5 font-mono"
                            dir="ltr"
                          />
                        </label>
                        <label className="space-y-1 font-bold">
                          <span>الإقامة (د)</span>
                          <input
                            type="number"
                            value={editIqamahOffset}
                            onChange={(e) => setEditIqamahOffset(e.target.value)}
                            className="min-h-10 w-full rounded-[10px] bg-[var(--ivory)] px-2.5 py-1.5 font-mono"
                            dir="ltr"
                          />
                        </label>
                        <label className="space-y-1 font-bold">
                          <span>النطاق (م)</span>
                          <input
                            type="number"
                            value={editRadius}
                            onChange={(e) => setEditRadius(e.target.value)}
                            className="min-h-10 w-full rounded-[10px] bg-[var(--ivory)] px-2.5 py-1.5 font-mono"
                            dir="ltr"
                          />
                        </label>
                        <div className="col-span-3 flex justify-end gap-2 pt-1">
                          <button
                            type="button"
                            onClick={() => setEditingMosqueId(null)}
                            className="min-h-10 rounded-[10px] bg-[var(--ivory)] px-3 py-1.5 font-bold"
                          >
                            إلغاء
                          </button>
                          <button
                            type="button"
                            onClick={() => handleSaveMosqueEdit(m.id)}
                            className="min-h-10 rounded-[10px] bg-[var(--night)] px-3.5 py-1.5 font-bold text-[var(--amber)]"
                          >
                            حفظ الضبط
                          </button>
                        </div>
                      </div>
                    )}

                    {m.today_fajr_window && (
                      <div className="mt-5 grid grid-cols-3 gap-2.5 rounded-[18px] bg-[var(--sand-panel)] p-3.5 text-center">
                        <div>
                          <div className="text-[11px] text-[var(--dusk)]">
                            أذان الفجر
                          </div>
                          <div className="tabular-nums mt-0.5 font-mono text-sm font-bold text-[var(--night)]">
                            {formatShortTime(m.today_fajr_window.adhan_local)}
                          </div>
                        </div>
                        <div>
                          <div className="text-[11px] text-[var(--dusk)]">
                            الإقامة (+5 ن)
                          </div>
                          <div className="tabular-nums mt-0.5 font-mono text-sm font-bold text-[var(--emerald)]">
                            {formatShortTime(m.today_fajr_window.iqamah_local)}
                          </div>
                        </div>
                        <div>
                          <div className="flex items-center justify-center gap-1 text-[11px] text-[var(--dusk)]">
                            <Clock className="h-3 w-3" />
                            إغلاق النافذة
                          </div>
                          <div className="tabular-nums mt-0.5 font-mono text-sm font-bold text-[var(--accent-light)]">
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
            )}
          </div>
        )}

        {/* ================================================================= */}
        {/* TAB 7: POST-QUANTUM AUDIT CHAIN                                    */}
        {/* ================================================================= */}
        {activeTab === "audit" && (
          <div className="space-y-5">
            <div className="flex flex-col items-start justify-between gap-4 rounded-[24px] bg-[var(--night)] p-5 text-[var(--ivory)] sm:flex-row sm:flex-wrap sm:items-center sm:p-6">
              <div className="flex min-w-0 items-center gap-3.5">
                <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-[16px] bg-[var(--slate)] text-[var(--amber)]">
                  <Lock className="h-5 w-5" />
                </div>
                <div className="min-w-0">
                  <h2 className="font-display text-sm leading-6 text-[var(--ivory)] sm:text-base">
                    سجل التدقيق غير القابل للتلاعب{" "}
                    <span dir="ltr" className="inline-block font-mono text-xs text-[var(--amber)]">
                      (NIST FIPS 204 · ML-DSA-65 + SHA3-256)
                    </span>
                  </h2>
                  <p className="mt-1 text-xs text-[var(--muted-dark)]">
                    {auditVerification?.valid
                      ? `تم التحقق رياضياً من جميع الروابط والتواقيع الكمّية بنجاح (${auditVerification.checked} سجلات).`
                      : auditVerification?.reason || "فشل التحقق"}
                  </p>
                </div>
              </div>
              <span
                className={`fajr-pill shrink-0 ${
                  auditVerification?.valid
                    ? "fajr-pill-present"
                    : "fajr-pill-action"
                }`}
              >
                {auditVerification?.valid ? "سلسلة سليمة 100%" : "بحاجة لمراجعة"}
              </span>
            </div>

            {/* Mobile Stacked Audit Cards (zero horizontal overflow or clipped SHA3 hashes) */}
            <div className="space-y-3 md:hidden">
              {auditEntries.map((entry) => (
                <div key={entry.id} className="space-y-2.5 rounded-[20px] bg-[var(--ivory)] p-4">
                  <div className="flex items-center justify-between gap-2">
                    <span className="font-mono text-xs font-bold text-[var(--dusk)]">#{entry.id}</span>
                    <span className="fajr-pill fajr-pill-present font-mono !py-0.5 !text-[11px]">
                      {entry.pqc_alg} ✓
                    </span>
                  </div>
                  <div className="break-all font-mono text-xs font-bold text-[var(--night)]" dir="ltr">
                    {entry.action}
                  </div>
                  <div className="flex flex-wrap items-center justify-between gap-1 text-xs text-[var(--dusk)]">
                    <span>المنفّذ: <strong className="text-[var(--night)]">{entry.actor?.name || "النظام"}</strong></span>
                    <span className="font-mono text-[11px]">{new Date(entry.created_at).toLocaleString("ar-JO")}</span>
                  </div>
                  <code
                    dir="ltr"
                    className="block break-all rounded-[10px] bg-[var(--paper)] px-2.5 py-1.5 font-mono text-[11px] text-[var(--dusk)]"
                  >
                    SHA3: {entry.entry_hash_sha3.slice(0, 32)}…
                  </code>
                </div>
              ))}
            </div>

            <div className="hidden overflow-x-auto md:block">
              <table className="fajr-table text-xs">
                <thead>
                  <tr>
                    <th>#</th>
                    <th>الإجراء</th>
                    <th>المنفّذ</th>
                    <th>بصمة SHA3-256</th>
                    <th>التوقيع الكمّي</th>
                    <th>الوقت</th>
                  </tr>
                </thead>
                <tbody>
                  {auditEntries.map((entry) => (
                    <tr key={entry.id}>
                      <td className="font-mono font-bold">{entry.id}</td>
                      <td className="font-mono font-bold text-[var(--night)]" dir="ltr">
                        {entry.action}
                      </td>
                      <td className="font-medium">
                        {entry.actor?.name || "النظام"}
                      </td>
                      <td className="font-mono text-[11px] text-[var(--dusk)]" dir="ltr">
                        {entry.entry_hash_sha3.slice(0, 18)}…
                      </td>
                      <td>
                        <span className="fajr-pill fajr-pill-present font-mono !text-[11px]">
                          {entry.pqc_alg} ✓
                        </span>
                      </td>
                      <td className="font-mono text-[11px] text-[var(--dusk)]">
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
            refreshAll();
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
  pillClass,
}: {
  label: string;
  value: number;
  sub: string;
  icon: React.ReactNode;
  pillClass: string;
}) {
  return (
    <div className="fajr-card-lift min-w-0 rounded-[20px] bg-[var(--sand-panel)] p-4 sm:rounded-[24px] sm:p-6">
      <div className="flex items-center justify-between gap-2">
        <span className="truncate text-xs font-bold text-[var(--night)] sm:text-sm">{label}</span>
        <span className={`fajr-pill ${pillClass} shrink-0 !p-1.5 sm:!p-2`}>{icon}</span>
      </div>
      <div className="tabular-nums font-display mt-2 text-2xl text-[var(--night)] sm:mt-3 sm:text-4xl">
        {value}
      </div>
      <div className="mt-1 truncate text-[11px] font-medium text-[var(--dusk)] sm:mt-1.5 sm:text-xs">{sub}</div>
    </div>
  );
}
