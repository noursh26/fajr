import 'package:fajr_mobile/app/app_scope.dart';
import 'package:fajr_mobile/app/checkin_engine.dart';
import 'package:fajr_mobile/core/api/fajr_backend.dart';
import 'package:fajr_mobile/core/api/models.dart';
import 'package:fajr_mobile/core/ble/mosque_mesh_service.dart';
import 'package:fajr_mobile/core/location/mosque_fence.dart';
import 'package:fajr_mobile/core/passkey/passkey_service.dart';
import 'package:fajr_mobile/core/sync/offline_outbox_service.dart';
import 'package:fajr_mobile/core/time/offline_clock_service.dart';
import 'package:fajr_mobile/features/face/face_scan_screen.dart';
import 'package:fajr_mobile/features/home/dawn_dial.dart';
import 'package:flutter/material.dart';

const demoSession = UserSession(
  token: 't',
  userId: 7,
  name: 'محمد أحمد',
  username: 'mohammad.a.4821',
  role: 'student',
  mosqueId: 1,
  mosqueName: 'مسجد النور',
  trustScore: 0.4,
  isAbsoluteTrusted: false,
  currentStreak: 9,
  totalPoints: 186,
);

const supervisorSession = UserSession(
  token: 't',
  userId: 3,
  name: 'خالد المشرف',
  username: 'khaled.s.1001',
  role: 'coordinator',
  mosqueId: 1,
  mosqueName: 'مسجد النور',
  trustScore: 1,
  isAbsoluteTrusted: true,
  currentStreak: 40,
  totalPoints: 900,
);

FaceCapture demoFace({double v = 0.1}) =>
    FaceCapture(embedding: List.generate(192, (i) => i.isEven ? v : -v), livenessScore: 0.92, modelVersion: 'mlkit_geometry_v1');

class FakeBackend implements FajrBackend {
  final List<String> calls = [];
  UserSession? restored;
  RegistrationRequest? lastRegistration;
  BackendException? loginError;
  BackendException? registerError;
  bool failPoints = false;
  bool attendedToday = false;
  int streakDays = 9;
  List<FajrDayWindow>? scheduleOverride;
  final List<(int, String)> passkeys = [];
  String nextChallenge = 'challenge-1';

  FakeBackend({this.scheduleOverride});

  /// Creates a FakeBackend whose Fajr window is currently open around `DateTime.now()`.
  factory FakeBackend.openNow() {
    final now = DateTime.now();
    final adhan = now.subtract(const Duration(minutes: 5));
    return FakeBackend(scheduleOverride: [
      FajrDayWindow(
        fajrDate: now.toIso8601String().substring(0, 10),
        adhanUtcMs: adhan.millisecondsSinceEpoch,
        iqamahUtcMs: adhan.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
        windowClosesUtcMs: adhan.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
      ),
    ]);
  }

  @override
  Future<List<MosqueOption>> fetchMosques() async => const [
        MosqueOption(id: 1, name: 'مسجد النور', city: 'عمّان'),
        MosqueOption(id: 2, name: 'مسجد الهدى', city: 'الزرقاء'),
        MosqueOption(id: 3, name: 'مسجد الفاروق', city: 'إربد'),
      ];

  @override
  Future<String> suggestUsername(String name) async => 'mohammad.a.4821';

  @override
  Future<UserSession> register(RegistrationRequest request) async {
    calls.add('register');
    lastRegistration = request;
    if (registerError != null) throw registerError!;
    return demoSession.copyWith(currentStreak: 0, totalPoints: 0);
  }

  @override
  Future<UserSession> loginWithPin({required String identifier, required String pin}) async {
    calls.add('login:$identifier:$pin');
    if (loginError != null) throw loginError!;
    return demoSession;
  }

  @override
  Future<UserSession> loginWithFace({required FaceCapture face, required String pin}) async {
    calls.add('faceLogin:$pin');
    return demoSession;
  }

  @override
  Future<UserSession?> restoreSession() async => restored;

  @override
  Future<UserSession> refreshSession(UserSession session) async => session;

  @override
  Future<void> logout() async => calls.add('logout');

  @override
  Future<void> deleteAccount() async => calls.add('delete');

  @override
  Future<List<FajrDayWindow>> cachedSchedule() async {
    if (scheduleOverride != null) return scheduleOverride!;
    final base = DateTime(2026, 12, 11, 5, 12);
    return [
      FajrDayWindow(
        fajrDate: '2026-12-11',
        adhanUtcMs: base.millisecondsSinceEpoch,
        iqamahUtcMs: base.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
        windowClosesUtcMs: base.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
      ),
    ];
  }

  @override
  Future<String> passkeyRegistrationChallenge() async => nextChallenge;

  @override
  Future<String> registerPasskey({required String challenge, required String publicKeyB64, required String signatureB64, required String label}) async {
    calls.add('registerPasskey:$challenge:$signatureB64');
    passkeys.add((passkeys.length + 1, label));
    return 'cred-1';
  }

  @override
  Future<String> passkeyLoginChallenge(String credentialId) async => nextChallenge;

  @override
  Future<UserSession> passkeyLogin({required String credentialId, required String challenge, required String signatureB64}) async {
    calls.add('passkeyLogin:$credentialId:$signatureB64');
    if (signatureB64 == 'revoked') throw const BackendException('مفتاح المرور لم يعد صالحاً', code: 'PASSKEY_FAILED');
    return demoSession;
  }

  @override
  Future<List<PasskeyInfo>> listPasskeys() async => [for (final p in passkeys) PasskeyInfo(id: p.$1, label: p.$2)];

  @override
  Future<void> deletePasskey(int id) async => passkeys.removeWhere((p) => p.$1 == id);

  @override
  Future<PointsSummary?> cachedMyPoints() async => null;
  @override
  Future<List<LeaderEntry>?> cachedLeaderboard(String scope) async => null;
  @override
  Future<PointsSummary> fetchMyPoints() async {
    if (failPoints) throw const BackendException('تعذّر الاتصال بالخادم');
    return PointsSummary(
      totalPoints: 186,
      checkinPoints: 171,
      adjustmentPoints: 15,
      currentStreak: streakDays,
      longestStreak: 14,
      approvedDays: 17,
      attendedToday: attendedToday,
      nextPotential: 25,
      nextMilestone: const Milestone(at: 14, points: 30, left: 5),
      hint: 'احضر غداً لتصل إلى 10 أيام متتالية وتربح نقاطاً أكثر كل يوم.',
      rules: const [
        PointsRuleInfo(name: 'حضور الفجر', kind: 'completion', description: '10 نقاط لكل فجر في المسجد'),
        PointsRuleInfo(name: 'التبكير', kind: 'early_bonus', description: '5 نقاط إضافية عند الحضور قبل الإقامة'),
        PointsRuleInfo(name: 'الاستمرار', kind: 'escalating', description: 'نقطة إضافية عن كل يوم متتالٍ حتى 10'),
        PointsRuleInfo(name: 'أسبوع كامل', kind: 'streak_bonus', description: '30 نقطة كل 7 أيام متتالية'),
      ],
      timeline: const [
        PointsEntry(type: 'checkin', date: '2026-12-10', points: 24, title: 'حضور الفجر', isEarly: true, breakdown: [
          PointsBreakdownItem('حضور الفجر', 10),
          PointsBreakdownItem('التبكير', 5),
          PointsBreakdownItem('الاستمرار', 9),
        ]),
        PointsEntry(type: 'adjustment', date: '2026-12-09', points: 15, title: 'مساعدة في ترتيب المصلى', category: 'helper', actor: 'المشرف أبو خالد'),
        PointsEntry(type: 'checkin', date: '2026-12-08', points: 17, title: 'حضور الفجر', breakdown: [
          PointsBreakdownItem('حضور الفجر', 10),
          PointsBreakdownItem('الاستمرار', 7),
        ]),
      ],
    );
  }

  @override
  Future<List<LeaderEntry>> fetchLeaderboard(String scope) async => const [
        LeaderEntry(rank: 1, name: 'عمر سعيد', points: 412, streak: 31),
        LeaderEntry(rank: 2, name: 'يوسف خالد', points: 377, streak: 22),
        LeaderEntry(rank: 3, name: 'زيد علي', points: 301, streak: 12),
        LeaderEntry(rank: 4, name: 'محمد أحمد', points: 186, streak: 9, isMe: true),
        LeaderEntry(rank: 5, name: 'أنس محمود', points: 150, streak: 4),
      ];

  @override
  Future<void> requestStreakFreeze(String reason) async => calls.add('freeze:$reason');

  @override
  Future<void> enrollFace(FaceCapture face) async => calls.add('enrollFace');

  @override
  Future<SupervisorFeed> fetchSupervisorFeed() async => const SupervisorFeed(
        awaitingQuorum: [TransparencyItem(id: 11, checkinId: 11, actorName: '', studentName: 'أنس محمود', status: 'awaiting_quorum', actionType: 'awaiting_quorum', createdAt: '2026-12-10')],
        events: [TransparencyItem(id: 5, checkinId: 9, actorName: 'عمر سعيد', studentName: 'زيد علي', status: 'ok', actionType: 'peer_checkin', createdAt: '2026-12-10 05:31')],
      );

  @override
  Future<void> coSign(int checkinId) async => calls.add('cosign:$checkinId');

  @override
  Future<void> dispute(int eventId, String reason) async => calls.add('dispute:$eventId');

  @override
  Future<PointsRoster> fetchPointsRoster() async => const PointsRoster(
        maxPerAction: 50,
        categories: [('encouragement', 'تشجيع'), ('helper', 'مساعدة'), ('behavior', 'سلوك'), ('competition', 'مسابقة')],
        students: [
          RosterStudent(id: 1, name: 'عمر سعيد', shortCode: '1042', totalPoints: 412, currentStreak: 31),
          RosterStudent(id: 2, name: 'يوسف خالد', shortCode: '1043', totalPoints: 377, currentStreak: 22),
          RosterStudent(id: 3, name: 'زيد علي', shortCode: '1044', totalPoints: 301, currentStreak: 12),
        ],
      );

  @override
  Future<List<(int, int)>> adjustPoints({required List<int> studentIds, required int points, required String category, required String reason}) async {
    calls.add('adjust:${studentIds.join(',')}:$points:$category');
    return [for (final id in studentIds) (id, 500 + points)];
  }
}

class FakeEngine implements CheckinEngine {
  ProbeOutcome outcome = ProbeOutcome.nearby;
  bool done = false;
  TodayCheckinState todayState = TodayCheckinState.none;
  int pending = 0;
  final List<String> calls = [];
  String? ownFaceProblem;
  String? peerFaceProblem;
  void Function(OutboxSyncReport report)? _onSynced;

  void emitSync(OutboxSyncReport report) {
    pending = (pending - report.syncedRecords).clamp(0, 999);
    if (report.selfOutcome != null) {
      final o = report.selfOutcome!;
      todayState = TodayCheckinState(
        status: o.isApproved
            ? TodayCheckinStatus.approved
            : o.isRejected
                ? TodayCheckinStatus.rejected
                : TodayCheckinStatus.pendingApproval,
        rejectionReason: o.rejectionReason,
      );
    }
    _onSynced?.call(report);
  }

  @override
  Future<ProbeOutcome> probe({required int mosqueId, required int userId}) async {
    calls.add('probe');
    return outcome;
  }

  bool gpsFix = true;
  CheckinFailure? failure;

  @override
  Future<int> nowUtcMs() async => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<void> prepareForFace({
    required int mosqueId, required int userId, required FajrDayWindow window, CapturedBleSighting? qr,
  }) async {
    if (qr != null) {
      calls.add('qr');
    } else if (outcome != ProbeOutcome.nearby) {
      calls.add('gps');
    }
    if (failure != null) throw failure!;
    if (!gpsFix) throw CheckinFailure.missing;
  }

  @override
  Future<void> saveSelfCheckin({required int mosqueId, required int userId, required double liveness}) async {
    calls.add('self:$mosqueId:$userId');
    pending++;
    done = true;
    todayState = const TodayCheckinState(status: TodayCheckinStatus.savedLocally);
  }

  @override
  Future<void> saveAssisted({required int mosqueId, required int recorderId, required bool asSupervisor, required AssistTarget target, required FaceCapture face}) async {
    calls.add('assist:${target.id}:face');
    pending++;
  }

  @override
  Future<List<AssistTarget>> searchRoster(String query, {int? excludeId}) async => const [
        AssistTarget(id: 21, name: 'عبدالله سامي', shortCode: '2201', hasBiometric: true),
        AssistTarget(id: 22, name: 'حمزة ماهر', shortCode: '2202'),
      ].where((t) => query.isEmpty || t.name.contains(query)).toList();

  @override
  Future<int> pendingCount() async => pending;

  @override
  void startAutoSync(void Function(OutboxSyncReport report) onSynced) {
    _onSynced = onSynced;
  }

  @override
  Future<bool> checkedInToday(int userId) async => done;

  @override
  Future<TodayCheckinState> todayCheckinState(int userId) async => todayState;

  @override
  Future<String?> validateOwnFace(FaceCapture capture) async => ownFaceProblem;

  @override
  Future<PeerVerdict> verifyPeerFace({
    required AssistTarget target,
    required FaceCapture capture,
    required int recorderId,
    required bool asSupervisor,
  }) async {
    if (peerFaceProblem != null) return PeerVerdict.blocked(peerFaceProblem!);
    if (!target.hasBiometric) {
      return asSupervisor ? const PeerVerdict.needsCosign() : PeerVerdict.blocked('${target.name} لم يسجّل وجهه بعد');
    }
    return const PeerVerdict.verified(0.9);
  }

  @override
  Future<void> saveOwnFace(FaceCapture capture, {required int userId}) async => calls.add('saveOwnFace');
}

class FakeVault implements PasskeyVault {
  bool supported = true;
  bool approve = true;
  StoredPasskey? _stored;
  String signature = 'sig';

  FakeVault({StoredPasskey? stored}) : _stored = stored;

  @override
  Future<bool> isSupported() async => supported;
  @override
  Future<bool> authenticate(String reason) async => approve;
  @override
  Future<String> createKey() async => 'pub';
  @override
  Future<String> sign(String message) async => signature;
  @override
  Future<StoredPasskey?> stored() async => _stored;
  @override
  Future<void> save(StoredPasskey passkey) async => _stored = passkey;
  @override
  Future<void> clear() async => _stored = null;
}

AppServices fakeServices({
  FakeBackend? backend,
  CheckinEngine? engine,
  FakeVault? vault,
  UserSession? session,
  FaceCapture? Function(FaceScanMode mode)? onScan,
}) {
  final b = backend ?? FakeBackend();
  final s = AppServices(
    backend: b,
    checkin: engine ?? FakeEngine(),
    passkeys: PasskeyCoordinator(backend: b, vault: vault ?? FakeVault()),
    scanFace: (context, {required mode, required title, validator}) async {
      final c = onScan != null ? onScan(mode) : demoFace();
      if (c != null && validator != null && await validator(c) != null) return null;
      return c;
    },
    faceRing: (context, request) => FakeFaceRing(request: request, onScan: onScan),
    peerQrRing: (context, {required session, required showMine, required onScanned}) => Center(
      child: showMine
          ? const Text('رمزي')
          : TextButton(
              onPressed: () => onScanned(const CapturedBleSighting(ephemeralUuid: 'fa1a', rssi: -50, timeSlot: 1, observedAtUtcMs: 1)),
              child: const Text('محاكاة مسح الرمز'),
            ),
    ),
  );
  if (session != null) s.session.set(session);
  return s;
}


/// Stands in for the camera inside the Today circle: one tap is one finished face scan.
class FakeFaceRing extends StatelessWidget {
  final FaceRingRequest request;
  final FaceCapture? Function(FaceScanMode mode)? onScan;
  const FakeFaceRing({super.key, required this.request, this.onScan});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton(
        onPressed: () async {
          final c = onScan != null ? onScan!(request.mode) : demoFace();
          if (c == null) return;
          final problem = await request.validator?.call(c);
          if (problem != null) {
            request.onStatus(FaceRingStatus(steps: const [], text: problem, problem: true));
            return;
          }
          request.onCaptured(c);
        },
        child: const Text('تأكيد بالوجه'),
      ),
    );
  }
}
