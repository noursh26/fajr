import '../time/offline_clock_service.dart';
import 'models.dart';

/// Everything the UI needs from the server. The real implementation is
/// [HttpFajrBackend]; tests and screenshot goldens use an in-memory fake.
abstract class FajrBackend {
  Future<List<MosqueOption>> fetchMosques();
  Future<String> suggestUsername(String name);
  Future<UserSession> register(RegistrationRequest request);
  Future<UserSession> loginWithPin({required String identifier, required String pin});
  Future<UserSession> loginWithFace({required FaceCapture face, required String pin});

  /// Restores the last signed-in session from secure storage (offline-friendly).
  Future<UserSession?> restoreSession();
  Future<UserSession> refreshSession(UserSession session);
  Future<void> logout();
  Future<void> deleteAccount();

  /// The 30-day Fajr schedule from the last offline pack (empty until first sync).
  Future<List<FajrDayWindow>> cachedSchedule();

  // Passkeys
  Future<String> passkeyRegistrationChallenge();
  Future<String> registerPasskey({required String challenge, required String publicKeyB64, required String signatureB64, required String label});
  Future<String> passkeyLoginChallenge(String credentialId);
  Future<UserSession> passkeyLogin({required String credentialId, required String challenge, required String signatureB64});
  Future<List<PasskeyInfo>> listPasskeys();
  Future<void> deletePasskey(int id);

  // Points & progress
  /// Snapshots are for display only. Never use them to approve a new attendance.
  Future<PointsSummary?> cachedMyPoints();
  Future<List<LeaderEntry>?> cachedLeaderboard(String scope);
  Future<PointsSummary> fetchMyPoints();
  Future<List<LeaderEntry>> fetchLeaderboard(String scope);
  Future<void> requestStreakFreeze(String reason);
  Future<void> enrollFace(FaceCapture face);

  // Supervisors
  Future<SupervisorFeed> fetchSupervisorFeed();
  Future<void> coSign(int checkinId);
  Future<void> dispute(int eventId, String reason);
  Future<PointsRoster> fetchPointsRoster();
  Future<List<(int, int)>> adjustPoints({required List<int> studentIds, required int points, required String category, required String reason});
}

/// Canonical messages signed by the passkey (must match PasskeyController.php).
class PasskeyMessages {
  static String register(int userId, String challenge) => 'fajr-passkey-register:v1:$userId:$challenge';
  static String login(String credentialId, String challenge) => 'fajr-passkey-login:v1:$credentialId:$challenge';
}
