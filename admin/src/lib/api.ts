const API_BASE =
  process.env.NEXT_PUBLIC_API_BASE_URL || "http://127.0.0.1:8000/api/v1";
export interface AuthUser {
  id: number;
  name: string;
  username: string | null;
  short_code: string | null;
  role: "super_admin" | "coordinator" | "student";
  mosque_id: number | null;
  age_group: string;
  trust_score: number;
  is_absolute_trusted: boolean;
}

export interface MosqueItem {
  id: number;
  name: string;
  city: string;
  country: string;
  latitude: number;
  longitude: number;
  geofence_radius_m: number;
  timezone: string;
  calc_method: string;
  adhan_offset_min: number;
  iqamah_offset_min: number;
  status: string;
  students_count?: number;
  absolute_anchors_count?: number;
  test_mode_active?: boolean;
  test_mode_started_at?: string | null;
  test_mode_until?: string | null;
  today_fajr_window?: {
    is_test?: boolean;
    adhan_local: string;
    iqamah_local: string;
    window_closes_local: string;
  };
}

export interface UserItem {
  id: number;
  name: string;
  username: string | null;
  short_code: string | null;
  role: "super_admin" | "coordinator" | "student";
  mosque_id: number | null;
  mosque?: { id: number; name: string } | null;
  age_group: "child" | "middle" | "high" | "adult";
  has_phone: boolean;
  biometric_exists?: boolean;
  trust_score: number;
  effective_trust_score: number;
  is_absolute_trusted: boolean;
  trust_override_reason: string | null;
  trust_override_expires_at: string | null;
  diversity_index: number;
  slashed_until: string | null;
  fraud_strikes: number;
  status: string;
  email?: string | null;
  guardian_phone?: string | null;
}

export interface UserDetail {
  user: UserItem & {
    has_password: boolean;
    has_pin: boolean;
    is_locked: boolean;
    created_at?: string;
    biometric?: {
      biometric_uid: string;
      model_version: string;
      enrolled_at: string;
      guardian_name: string | null;
      guardian_verified_at: string | null;
    } | null;
  };
  devices: { id: number; device_uid: string; platform: string; is_active: boolean; last_synced_at: string | null }[];
  passkeys: { id: number; label: string; last_used_at: string | null; created_at: string }[];
  sessions: number;
  points: { total_points?: number; current_streak?: number; approved_days?: number } | null;
  checkins: {
    id: number;
    fajr_date: string;
    prayer: string;
    status: string;
    primary_method: string;
    is_early: boolean;
    is_test: boolean;
    points_awarded: number;
    checked_in_mosque?: { id: number; name: string } | null;
  }[];
}

export interface MosqueImpact {
  mosque: { id: number; name: string; city: string };
  students: number;
  coordinators: number;
  checkins: number;
  test_checkins: number;
  other_mosques: { id: number; name: string; city: string }[];
}

export interface MosquePayload {
  name: string;
  city: string;
  country?: string;
  latitude: number;
  longitude: number;
  geofence_radius_m: number;
  timezone?: string;
  calc_method: string;
  adhan_offset_min?: number;
  iqamah_offset_min: number;
  status?: "active" | "inactive";
}

export interface UserPatch {
  name?: string;
  username?: string | null;
  email?: string | null;
  short_code?: string | null;
  role?: "student" | "coordinator";
  mosque_id?: number | null;
  age_group?: "child" | "middle" | "high" | "adult";
  has_phone?: boolean;
  guardian_phone?: string | null;
  status?: "active" | "suspended";
  pin?: string;
  password?: string;
}

export interface TransparencyEvent {
  id: number;
  mosque_id: number;
  fajr_date: string;
  checkin_id: number | null;
  action_type: string;
  actor_trust_snapshot: number;
  summary_ar: string;
  dispute_reason: string | null;
  disputed_at: string | null;
  notified_supervisors_count: number;
  created_at: string;
  mosque?: { id: number; name: string } | null;
  actor?: { id: number; name: string; trust_score: number; is_absolute_trusted: boolean } | null;
  student?: { id: number; name: string } | null;
  disputer?: { id: number; name: string } | null;
}

export interface QuorumRun {
  id: number;
  mosque_id: number;
  fajr_date: string;
  main_cluster_size: number;
  cumulative_trust: number;
  has_absolute_anchor: boolean;
  sybil_islands_rejected: number;
  status: string;
  mosque?: { id: number; name: string; city: string } | null;
}

export interface MosqueLeaderboardEntry {
  rank: number;
  mosque_id: number;
  mosque_name: string;
  city: string;
  active_students: number;
  total_approved_days: number;
  total_points: number;
  raw_avg_days: number;
  bayesian_score: number;
}

export interface CheckinExplorerItem {
  id: number;
  fajr_date: string;
  primary_method: string;
  in_main_cluster: boolean;
  peer_edge_count: number;
  cumulative_witness_weight: number;
  confidence_score: number;
  status: string;
  rejection_reason: string | null;
  is_early: boolean;
  is_test?: boolean;
  prayer?: string;
  points_awarded: number;
  student?: { id: number; name: string; age_group: string; short_code: string | null } | null;
  checked_in_mosque?: { id: number; name: string } | null;
  witnesses?: {
    id: number;
    witness_trust_snapshot: number;
    witness_is_absolute: boolean;
    has_live_face_match: boolean;
    witness?: { id: number; name: string } | null;
  }[];
}

export interface StudentRankItem {
  rank: number;
  student_id: number;
  student_name: string;
  mosque_name: string | null;
  age_group: string;
  total_points: number;
  current_streak: number;
  longest_streak: number;
  early_count: number;
  approved_days: number;
  trust_score: number;
}

export interface CampaignItem {
  id: number;
  name: string;
  slug: string;
  starts_at: string;
  ends_at: string;
  points_base: number;
  points_early: number;
  points_helper: number;
  max_freezes_per_month: number;
  quorum_min_devices: number;
  checkin_window_minutes: number;
  status: "draft" | "active" | "archived";
}

export interface StreakFreezeItem {
  id: number;
  student_id: number;
  fajr_date: string;
  reason: string;
  status: "pending" | "approved" | "rejected";
  student?: { id: number; name: string; age_group: string; mosque?: { id: number; name: string } | null } | null;
  reviewer?: { id: number; name: string } | null;
}

export interface AuditChainItem {
  id: number;
  action: string;
  subject_type: string | null;
  subject_id: number | null;
  payload_json: Record<string, unknown>;
  prev_hash_sha3: string;
  entry_hash_sha3: string;
  pqc_alg: string;
  pqc_signature_b64: string | null;
  created_at: string;
  actor?: { id: number; name: string; role: string } | null;
  mosque?: { id: number; name: string } | null;
}

export interface OverviewResponse {
  campaign: {
    id: number;
    name: string;
    checkin_window_minutes: number;
    points_base: number;
    points_early: number;
    quorum_min_devices: number;
  } | null;
  today: string;
  metrics: {
    total_mosques: number;
    total_students: number;
    total_coordinators: number;
    absolute_trusted_count: number;
    today_approved: number;
    awaiting_quorum: number;
    disputed_count: number;
    sybil_islands_rejected: number;
  };
  pqc_audit_integrity: {
    valid: boolean;
    checked: number;
    total: number;
    complete: boolean;
    failed_entry_id: number | null;
    reason: string | null;
  };
  recent_quorums: QuorumRun[];
  recent_transparency: TransparencyEvent[];
  mosque_leaderboard: MosqueLeaderboardEntry[];
}


// ------------------------------------------------------------------ points control

export type PointRuleKind = "completion" | "early_bonus" | "streak_bonus" | "escalating";

export interface PointRuleConfig {
  points?: number;
  length?: number;
  repeat?: boolean;
  base?: number;
  step?: number;
  max?: number | null;
  on_break?: "reset" | "percent" | "fixed" | "keep";
  break_value?: number;
}

export interface PointRuleItem {
  id: number | null;
  name: string;
  kind: PointRuleKind;
  config: PointRuleConfig;
  is_active: boolean;
  effective_from: string | null;
  effective_until: string | null;
  description?: string;
}

export interface PreviewDay {
  points: number;
  cumulative: number;
  streak: number;
  attended: boolean;
  frozen: boolean;
}

export interface PreviewScenario {
  label: string;
  total: number;
  best_streak: number;
  days: PreviewDay[];
}

export type PointsPreview = Record<string, PreviewScenario>;

export interface PointRulesResponse {
  campaign: { id: number; name: string; points_base: number; points_early: number; daily_points_cap: number | null };
  is_default: boolean;
  daily_points_cap: number | null;
  kinds: { kind: PointRuleKind; label: string }[];
  rules: PointRuleItem[];
  preview: PointsPreview;
}

export interface PointAdjustmentItem {
  id: number;
  student_id: number;
  campaign_id: number;
  points: number;
  category: string;
  reason: string;
  created_at: string;
  student?: { id: number; name: string; mosque?: { id: number; name: string } | null } | null;
  actor?: { id: number; name: string } | null;
}

export class ApiError extends Error {
  constructor(
    message: string,
    public status: number,
    public fieldErrors: Record<string, string[]> = {}
  ) {
    super(message);
    this.name = "ApiError";
  }
}

async function request<T>(
  path: string,
  token: string | null,
  options: RequestInit = {}
): Promise<T> {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: "application/json",
    ...(options.headers as Record<string, string> | undefined),
  };

  if (token) headers["X-Fajr-Console"] = token;

  const timeout = AbortSignal.timeout(25000);
  const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout;
  let res: Response;
  let body: unknown;
  try {
    res = await fetch(`${API_BASE}${path}`, { ...options, signal, headers, redirect: "error", cache: "no-store" });
    body = res.status === 204 ? {} : await res.json().catch(() => null);
  } catch (error) {
    if (options.signal?.aborted) throw error;
    throw new Error(timeout.aborted ? "طال انتظار الخادم. أعد المحاولة." : "تعذّر الاتصال بالخادم. تحقّق من الشبكة.");
  }
  if (timeout.aborted) throw new Error("طال انتظار الخادم. أعد المحاولة.");
  if (res.ok && (!body || typeof body !== "object")) {
    throw new Error("وصل رد غير متوقع من الخادم. تحقّق من الاتصال وأعد المحاولة.");
  }
  const data = (body ?? {}) as { errors?: Record<string, string[]>; message?: string };
  if (!res.ok) {
    if (res.status === 401 && token && path !== "/auth/logout" && typeof window !== "undefined") {
      // Expired or revoked console session: let the shell sign out cleanly.
      window.dispatchEvent(new CustomEvent("fajr:session-expired", { detail: token }));
    }
    const firstFieldError =
      data?.errors && typeof data.errors === "object"
        ? (Object.values(data.errors as Record<string, string[]>)[0]?.[0] as string | undefined)
        : undefined;
    throw new ApiError(
      firstFieldError || data.message || `خطأ في الاتصال بالخادم (${res.status})`,
      res.status,
      (data?.errors as Record<string, string[]>) || {}
    );
  }

  return data as T;
}

async function pages<T, K extends string>(path:string, key:K, token:string, params:URLSearchParams, signal?:AbortSignal) {
  const values:T[]=[];
  for(let page=1; ; page++) {
    params.set("page",String(page));
    const data=await request<Record<K,T[]> & {has_more?:boolean}>(`${path}?${params}`,token,{signal});
    values.push(...data[key]);
    if(!data.has_more || !data[key].length) return {[key]:values} as Record<K,T[]>;
  }
}

export const fajrApi = {
  getPointRules: (token: string, campaignId: number) =>
    request<PointRulesResponse>(`/admin/campaigns/${campaignId}/point-rules`, token),

  savePointRules: (token: string, campaignId: number, rules: PointRuleItem[], dailyCap: number | null, recalculate = true) =>
    request<{ saved: boolean; recalculated_students: number | null; rules: PointRuleItem[] }>(
      `/admin/campaigns/${campaignId}/point-rules`,
      token,
      { method: "PUT", body: JSON.stringify({ rules, daily_points_cap: dailyCap, recalculate }) }
    ),

  previewPointRules: (
    token: string,
    campaignId: number,
    rules: PointRuleItem[],
    dailyCap: number | null,
    pattern?: string,
    signal?: AbortSignal
  ) =>
    request<PointsPreview>(`/admin/campaigns/${campaignId}/point-rules/preview`, token, {
      method: "POST",
      body: JSON.stringify({ rules, daily_points_cap: dailyCap, pattern: pattern || null }),
      signal,
    }),

  recalculatePoints: (token: string, campaignId: number) =>
    request<{ recalculated_students: number }>(`/admin/campaigns/${campaignId}/points/recalculate`, token, { method: "POST" }),

  getPointAdjustments: (token: string, params?: { student_id?: number; campaign_id?: number }) => {
    const q = new URLSearchParams();
    if (params?.student_id) q.set("student_id", String(params.student_id));
    if (params?.campaign_id) q.set("campaign_id", String(params.campaign_id));
    const qs = q.toString();
    return request<{ adjustments: PointAdjustmentItem[] }>(`/admin/point-adjustments${qs ? `?${qs}` : ""}`, token);
  },

  createPointAdjustment: (
    token: string,
    payload: { student_ids: number[]; points: number; category: string; reason: string; campaign_id?: number },
    operationId:string
  ) =>
    request<{ totals: { student_id: number; total_points: number }[] }>("/admin/point-adjustments", token, {
      headers: {"Idempotency-Key": operationId},
      method: "POST",
      body: JSON.stringify(payload),
    }),

  revertPointAdjustment: (token: string, id: number) =>
    request<{ reverted: boolean }>(`/admin/point-adjustments/${id}`, token, { method: "DELETE" }),
  login: (identifier: string, password: string, gate: string, otp: string) => {
    return request<{ console_id?: string; token?: string; user: AuthUser }>("/auth/login", null, {
      headers: { "X-Fajr-Console": "start", "X-Fajr-Admin-Gate": gate },
      method: "POST",
      body: JSON.stringify({ identifier, password, otp, platform: "web" }),
    });
  },

  resume: (id: string) => request<{ user: Pick<AuthUser, "id" | "name" | "role" | "username"> }>("/admin/session", id),
  logoutOther: (token: string) => request("/auth/logout", null, { method: "POST", headers: {Authorization: `Bearer ${token}`} }),
  logout: (token: string) =>
    request<{ logged_out: boolean }>("/auth/logout", token, { method: "POST" }),

  getOverview: (token: string) =>
    request<OverviewResponse>("/admin/overview", token),

  getMosques: (token: string) =>
    request<{ mosques: MosqueItem[] }>("/admin/mosques", token),

  createMosque: (
    token: string,
    payload: {
      name: string;
      city: string;
      latitude: number;
      longitude: number;
      geofence_radius_m: number;
      iqamah_offset_min: number;
      calc_method: string;
    }
  ) =>
    request<{ mosque: MosqueItem }>("/admin/mosques", token, {
      method: "POST",
      body: JSON.stringify(payload),
    }),

  getUsers: (
    token: string,
    params?: { search?: string; role?: string; mosque_id?: string },
    signal?: AbortSignal
  ) => {
    const qs = new URLSearchParams();
    if (params?.search) qs.set("search", params.search);
    if (params?.role) qs.set("role", params.role);
    if (params?.mosque_id) qs.set("mosque_id", params.mosque_id);
    return pages<UserItem,"users">("/admin/users", "users", token, qs,signal);
  },

  createUser: (
    token: string,
    payload: {
      name: string;
      role: "student" | "coordinator";
      mosque_id: number;
      pin: string;
      age_group: "child" | "middle" | "high" | "adult";
      has_phone: boolean;
      guardian_phone?: string;
    }
  ) =>
    request<{ user: UserItem }>("/admin/users", token, {
      method: "POST",
      body: JSON.stringify(payload),
    }),

  updateTrustOverride: (
    token: string,
    userId: number,
    payload: {
      trust_score?: number;
      is_absolute_trusted?: boolean;
      clear_slash?: boolean;
      reason: string;
    }
  ) =>
    request<{
      user: UserItem;
      audit_entry_hash_sha3: string;
      pqc_alg: string;
    }>(`/admin/users/${userId}/trust-override`, token, {
      method: "POST",
      body: JSON.stringify(payload),
    }),

  resolveDispute: (
    token: string,
    checkinId: number,
    decision: "approve" | "reject_and_slash",
    reason: string
  ) =>
    request<{ checkin: unknown }>(`/admin/checkins/${checkinId}/resolve-dispute`, token, {
      method: "POST",
      body: JSON.stringify({ decision, reason }),
    }),

  getCheckins: (token: string, status?: string) =>
    pages<CheckinExplorerItem,"checkins">("/admin/checkins","checkins",token,new URLSearchParams(status ? {status} : {})),

  getStudentLeaderboard: (token: string) =>
    request<{ entries: StudentRankItem[] }>("/admin/student-leaderboard", token),

  updateMosque: (
    token: string,
    mosqueId: number,
    payload: {
      adhan_offset_min?: number;
      iqamah_offset_min?: number;
      geofence_radius_m?: number;
      calc_method?: string;
    }
  ) =>
    request<{ mosque: MosqueItem }>(`/admin/mosques/${mosqueId}`, token, {
      method: "PATCH",
      body: JSON.stringify(payload),
    }),

  getCampaigns: (token: string) =>
    request<{ campaigns: CampaignItem[] }>("/admin/campaigns", token),

  updateCampaign: (
    token: string,
    campaignId: number,
    payload: Partial<CampaignItem>
  ) =>
    request<{ campaign: CampaignItem }>(`/admin/campaigns/${campaignId}`, token, {
      method: "PATCH",
      body: JSON.stringify(payload),
    }),

  getStreakFreezes: (token: string) =>
    request<{ freezes: StreakFreezeItem[] }>("/admin/streak-freezes", token),

  decideStreakFreeze: (
    token: string,
    freezeId: number,
    decision: "approved" | "rejected"
  ) =>
    request<{ freeze: StreakFreezeItem }>(
      `/admin/streak-freezes/${freezeId}/decide`,
      token,
      { method: "POST", body: JSON.stringify({ decision }) }
    ),

  downloadAttendanceCsv: async (token: string) => {
    const headers = { "X-Fajr-Console": token };
    const res = await fetch(`${API_BASE}/admin/export/attendance.csv`, {
      headers, redirect: "error",
    });
    if (!res.ok) throw new Error("فشل تصدير ملف الحضور.");
    const blob = await res.blob();
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = `fajr-attendance-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  },

  // ------------------------------------------------------------ full control
  updateMosqueFull: (token: string, mosqueId: number, payload: Partial<MosquePayload>) =>
    request<{ mosque: MosqueItem }>(`/admin/mosques/${mosqueId}`, token, {
      method: "PATCH",
      body: JSON.stringify(payload),
    }),

  createMosqueFull: (token: string, payload: MosquePayload) =>
    request<{ mosque: MosqueItem }>("/admin/mosques", token, { method: "POST", body: JSON.stringify(payload) }),

  getMosqueImpact: (token: string, mosqueId: number) =>
    request<MosqueImpact>(`/admin/mosques/${mosqueId}/impact`, token),

  deleteMosque: (
    token: string,
    mosqueId: number,
    payload: { members: "move" | "unassign" | "delete"; target_mosque_id?: number; confirm_name: string }
  ) =>
    request<{ deleted: boolean; members: number }>(`/admin/mosques/${mosqueId}`, token, {
      method: "DELETE",
      body: JSON.stringify(payload),
    }),

  startTestMode: (token: string, mosqueId: number, minutes: number) =>
    request<{ mosque: MosqueItem }>(`/admin/mosques/${mosqueId}/test-mode`, token, {
      method: "POST",
      body: JSON.stringify({ minutes }),
    }),

  stopTestMode: (token: string, mosqueId: number, purge: boolean) =>
    request<{ mosque: MosqueItem; purged_checkins: number }>(`/admin/mosques/${mosqueId}/test-mode`, token, {
      method: "DELETE",
      body: JSON.stringify({ purge }),
    }),

  purgeTestCheckins: (token: string, mosqueId: number) =>
    request<{ purged_checkins: number }>(`/admin/mosques/${mosqueId}/test-checkins`, token, { method: "DELETE" }),

  getUser: (token: string, userId: number) => request<UserDetail>(`/admin/users/${userId}`, token),

  updateUser: (token: string, userId: number, patch: UserPatch) =>
    request<{ user: UserItem }>(`/admin/users/${userId}`, token, { method: "PATCH", body: JSON.stringify(patch) }),

  deleteUser: (token: string, userId: number) =>
    request<{ deleted: boolean }>(`/admin/users/${userId}`, token, { method: "DELETE" }),

  clearBiometric: (token: string, userId: number) =>
    request<{ cleared: boolean }>(`/admin/users/${userId}/biometric`, token, { method: "DELETE" }),

  revokeSessions: (token: string, userId: number) =>
    request<{ tokens: number; devices: number; passkeys: number }>(`/admin/users/${userId}/revoke-sessions`, token, {
      method: "POST",
    }),

  changeOwnPassword: (token: string, current_password: string, new_password: string) =>
    request<{ changed: boolean }>("/admin/me/password", token, {
      method: "POST",
      body: JSON.stringify({ current_password, new_password }),
    }),

  createCampaign: (
    token: string,
    payload: { name: string; starts_at: string; ends_at: string; status?: CampaignItem["status"]; checkin_window_minutes?: number }
  ) => request<{ campaign: CampaignItem }>("/admin/campaigns", token, { method: "POST", body: JSON.stringify(payload) }),

  deleteCampaign: (token: string, campaignId: number, confirm_name: string) =>
    request<{ deleted: boolean }>(`/admin/campaigns/${campaignId}`, token, {
      method: "DELETE",
      body: JSON.stringify({ confirm_name }),
    }),

  createCheckin: (
    token: string,
    payload: { student_id: number; fajr_date: string; is_early?: boolean; mosque_id?: number; reason: string }
  ) => request<{ checkin: CheckinExplorerItem }>("/admin/checkins", token, { method: "POST", body: JSON.stringify(payload) }),

  updateCheckin: (token: string, checkinId: number, payload: { status?: string; is_early?: boolean; reason: string }) =>
    request<{ checkin: CheckinExplorerItem }>(`/admin/checkins/${checkinId}`, token, {
      method: "PATCH",
      body: JSON.stringify(payload),
    }),

  deleteCheckin: (token: string, checkinId: number) =>
    request<{ deleted: boolean }>(`/admin/checkins/${checkinId}`, token, { method: "DELETE" }),

  deleteStreakFreeze: (token: string, freezeId: number) =>
    request<{ deleted: boolean }>(`/admin/streak-freezes/${freezeId}`, token, { method: "DELETE" }),

  getAuditChain: (token: string) =>
    request<{
      verification: {
        valid: boolean;
        checked: number;
        total: number;
        complete: boolean;
        failed_entry_id: number | null;
        reason: string | null;
      };
      entries: AuditChainItem[];
    }>("/admin/audit-chain", token),
};
