/// Plain data models shared by the UI and the backend implementations.
library;

int _i(Object? v, [int d = 0]) => v is num ? v.toInt() : (int.tryParse('$v') ?? d);
double _d(Object? v, [double d = 0]) => v is num ? v.toDouble() : (double.tryParse('$v') ?? d);

class MosqueOption {
  final int id;
  final String name;
  final String city;

  const MosqueOption({required this.id, required this.name, required this.city});

  factory MosqueOption.fromJson(Map<String, dynamic> j) =>
      MosqueOption(id: _i(j['id']), name: j['name'] as String? ?? '', city: j['city'] as String? ?? '');
}

class UserSession {
  final String token;
  final int userId;
  final String name;
  final String username;
  final String role;
  final int mosqueId;
  final String mosqueName;
  final double trustScore;
  final bool isAbsoluteTrusted;
  final int currentStreak;
  final int totalPoints;

  const UserSession({
    required this.token,
    required this.userId,
    required this.name,
    this.username = '',
    required this.role,
    required this.mosqueId,
    required this.mosqueName,
    required this.trustScore,
    required this.isAbsoluteTrusted,
    required this.currentStreak,
    required this.totalPoints,
  });

  bool get isSupervisor => role == 'coordinator' || role == 'super_admin';

  String get firstName => name.trim().split(RegExp(r'\s+')).first;

  UserSession copyWith({int? currentStreak, int? totalPoints, String? mosqueName}) => UserSession(
        token: token,
        userId: userId,
        name: name,
        username: username,
        role: role,
        mosqueId: mosqueId,
        mosqueName: mosqueName ?? this.mosqueName,
        trustScore: trustScore,
        isAbsoluteTrusted: isAbsoluteTrusted,
        currentStreak: currentStreak ?? this.currentStreak,
        totalPoints: totalPoints ?? this.totalPoints,
      );

  Map<String, dynamic> toJson() => {
        'token': token,
        'user_id': userId,
        'name': name,
        'username': username,
        'role': role,
        'mosque_id': mosqueId,
        'mosque_name': mosqueName,
        'trust_score': trustScore,
        'is_absolute_trusted': isAbsoluteTrusted,
        'current_streak': currentStreak,
        'total_points': totalPoints,
      };

  factory UserSession.fromJson(Map<String, dynamic> j) => UserSession(
        token: j['token'] as String,
        userId: _i(j['user_id']),
        name: j['name'] as String? ?? '',
        username: j['username'] as String? ?? '',
        role: j['role'] as String? ?? 'student',
        mosqueId: _i(j['mosque_id'], 1),
        mosqueName: j['mosque_name'] as String? ?? 'المسجد',
        trustScore: _d(j['trust_score'], 0.1),
        isAbsoluteTrusted: j['is_absolute_trusted'] == true,
        currentStreak: _i(j['current_streak']),
        totalPoints: _i(j['total_points']),
      );
}

/// Output of the live face scan.
class FaceCapture {
  final List<double> embedding;
  final double livenessScore;
  final String modelVersion;

  const FaceCapture({required this.embedding, required this.livenessScore, required this.modelVersion});
}

class RegistrationRequest {
  final String name;
  final String? username;
  final String pin;
  final int mosqueId;
  final String ageGroup;
  final FaceCapture face;
  final String? guardianName;
  final String? guardianPhone;
  final FaceCapture? guardianFace;

  const RegistrationRequest({
    required this.name,
    this.username,
    required this.pin,
    required this.mosqueId,
    required this.ageGroup,
    required this.face,
    this.guardianName,
    this.guardianPhone,
    this.guardianFace,
  });

  bool get isMinor => ageGroup != 'adult';
}

class PointsBreakdownItem {
  final String label;
  final int points;

  const PointsBreakdownItem(this.label, this.points);
}

class PointsEntry {
  final String type; // checkin | adjustment
  final String date;
  final int points;
  final String title;
  final bool isEarly;
  final String? category;
  final String? actor;
  final List<PointsBreakdownItem> breakdown;

  const PointsEntry({
    required this.type,
    required this.date,
    required this.points,
    required this.title,
    this.isEarly = false,
    this.category,
    this.actor,
    this.breakdown = const [],
  });

  factory PointsEntry.fromJson(Map<String, dynamic> j) => PointsEntry(
        type: j['type'] as String? ?? 'checkin',
        date: j['date'] as String? ?? '',
        points: _i(j['points']),
        title: j['title'] as String? ?? '',
        isEarly: j['is_early'] == true,
        category: j['category'] as String?,
        actor: j['actor'] as String?,
        breakdown: ((j['breakdown'] as List?) ?? const [])
            .whereType<Map>()
            .map((b) => PointsBreakdownItem(b['label'] as String? ?? '', _i(b['points'])))
            .toList(),
      );
}

class PointsRuleInfo {
  final String name;
  final String kind;
  final String description;

  const PointsRuleInfo({required this.name, required this.kind, required this.description});
}

class Milestone {
  final int at;
  final int points;
  final int left;

  const Milestone({required this.at, required this.points, required this.left});
}

class PointsSummary {
  final int totalPoints;
  final int checkinPoints;
  final int adjustmentPoints;
  final int currentStreak;
  final int longestStreak;
  final int approvedDays;
  final bool attendedToday;
  final int nextPotential;
  final Milestone? nextMilestone;
  final String? hint;
  final List<PointsRuleInfo> rules;
  final List<PointsEntry> timeline;

  const PointsSummary({
    required this.totalPoints,
    this.checkinPoints = 0,
    this.adjustmentPoints = 0,
    required this.currentStreak,
    this.longestStreak = 0,
    this.approvedDays = 0,
    this.attendedToday = false,
    this.nextPotential = 0,
    this.nextMilestone,
    this.hint,
    this.rules = const [],
    this.timeline = const [],
  });

  static const empty = PointsSummary(totalPoints: 0, currentStreak: 0);

  factory PointsSummary.fromJson(Map<String, dynamic> j) {
    final m = j['next_milestone'];
    return PointsSummary(
      totalPoints: _i(j['total_points']),
      checkinPoints: _i(j['checkin_points']),
      adjustmentPoints: _i(j['adjustment_points']),
      currentStreak: _i(j['current_streak']),
      longestStreak: _i(j['longest_streak']),
      approvedDays: _i(j['approved_days']),
      attendedToday: j['attended_today'] == true,
      nextPotential: _i(j['next_potential']),
      nextMilestone: m is Map ? Milestone(at: _i(m['at']), points: _i(m['points']), left: _i(m['left'])) : null,
      hint: j['hint'] as String?,
      rules: ((j['rules'] as List?) ?? const [])
          .whereType<Map>()
          .map((r) => PointsRuleInfo(name: r['name'] as String? ?? '', kind: r['kind'] as String? ?? '', description: r['description'] as String? ?? ''))
          .toList(),
      timeline: ((j['timeline'] as List?) ?? const []).whereType<Map<String, dynamic>>().map(PointsEntry.fromJson).toList(),
    );
  }
}

class LeaderEntry {
  final int rank;
  final String name;
  final String? subtitle;
  final int points;
  final int streak;
  final bool isMe;

  const LeaderEntry({required this.rank, required this.name, this.subtitle, required this.points, this.streak = 0, this.isMe = false});

  factory LeaderEntry.fromJson(Map<String, dynamic> j, {int? myId}) => LeaderEntry(
        rank: _i(j['rank']),
        name: (j['student_name'] ?? j['mosque_name'] ?? j['name'] ?? '') as String,
        subtitle: (j['student_name'] != null ? j['mosque_name'] : j['city']) as String?,
        points: _i(j['total_points'] ?? j['points']),
        streak: _i(j['current_streak'] ?? j['longest_streak']),
        isMe: myId != null && _i(j['student_id'] ?? j['user_id'], -1) == myId,
      );
}

class RosterStudent {
  final int id;
  final String name;
  final String? shortCode;
  final String ageGroup;
  final int totalPoints;
  final int currentStreak;

  const RosterStudent({required this.id, required this.name, this.shortCode, this.ageGroup = 'high', required this.totalPoints, this.currentStreak = 0});

  factory RosterStudent.fromJson(Map<String, dynamic> j) => RosterStudent(
        id: _i(j['id']),
        name: j['name'] as String? ?? '',
        shortCode: j['short_code'] as String?,
        ageGroup: j['age_group'] as String? ?? 'high',
        totalPoints: _i(j['total_points']),
        currentStreak: _i(j['current_streak']),
      );

  RosterStudent withPoints(int p) => RosterStudent(id: id, name: name, shortCode: shortCode, ageGroup: ageGroup, totalPoints: p, currentStreak: currentStreak);
}

class PointsRoster {
  final int maxPerAction;
  final List<(String, String)> categories;
  final List<RosterStudent> students;

  const PointsRoster({required this.maxPerAction, required this.categories, required this.students});
}

class PasskeyInfo {
  final int id;
  final String label;
  final DateTime? lastUsedAt;

  const PasskeyInfo({required this.id, required this.label, this.lastUsedAt});
}

class TransparencyItem {
  final int id;
  final int? checkinId;
  final String actorName;
  final String studentName;
  final String status;
  final String actionType;
  final String createdAt;

  const TransparencyItem({
    required this.id,
    this.checkinId,
    required this.actorName,
    required this.studentName,
    required this.status,
    required this.actionType,
    required this.createdAt,
  });
}

class SupervisorFeed {
  final List<TransparencyItem> awaitingQuorum;
  final List<TransparencyItem> events;

  const SupervisorFeed({required this.awaitingQuorum, required this.events});
}

class BackendException implements Exception {
  final String message;
  final String? code;
  final int? status;

  const BackendException(this.message, {this.code, this.status});

  @override
  String toString() => message;
}
