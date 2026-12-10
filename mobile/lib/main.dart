import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:workmanager/workmanager.dart';

import 'core/auth/auth_session_service.dart';
import 'core/ble/mosque_mesh_service.dart';
import 'core/crypto/ble_token_service.dart';
import 'core/sync/offline_outbox_service.dart';
import 'core/theme/fajr_brand_theme.dart';
import 'core/time/offline_clock_service.dart';
import 'features/auth/login_screen.dart';
import 'features/checkin/student_home_screen.dart';
import 'features/leaderboard/leaderboard_screen.dart';
import 'features/settings/student_settings_screen.dart';
import 'features/supervisor/supervisor_transparency_screen.dart';

const _bgSyncTaskName = 'fajr_background_outbox_sync';

@pragma('vm:entry-point')
void fajrBackgroundDispatcher() {
  WidgetsFlutterBinding.ensureInitialized();
  Workmanager().executeTask((task, inputData) async {
    try {
      final crypto = BleTokenService();
      final outbox = OfflineOutboxService(
        apiBaseUrl: const String.fromEnvironment(
          'FAJR_API_URL',
          defaultValue: 'http://10.0.2.2:8000/api/v1',
        ),
        crypto: crypto,
      );
      await outbox.flushOutboxNow();
      return true;
    } catch (_) {
      return false;
    }
  });
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: FajrColors.night,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  Workmanager().initialize(fajrBackgroundDispatcher);
  Workmanager().registerPeriodicTask(
    'fajrPeriodicSync',
    _bgSyncTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
  );
  runApp(const FajrApp());
}

class FajrApp extends StatefulWidget {
  const FajrApp({super.key});

  @override
  State<FajrApp> createState() => _FajrAppState();
}

class _FajrAppState extends State<FajrApp> {
  static const _apiUrl = String.fromEnvironment(
    'FAJR_API_URL',
    defaultValue: 'http://10.0.2.2:8000/api/v1',
  );

  late final BleTokenService _crypto;
  late final OfflineClockService _clock;
  late final MosqueMeshService _mesh;
  late final OfflineOutboxService _outbox;
  late final AuthSessionService _auth;

  UserSession? _session;
  int _navIndex = 0;

  @override
  void initState() {
    super.initState();
    _crypto = BleTokenService();
    _clock = OfflineClockService();
    _mesh = MosqueMeshService(_crypto);
    _outbox = OfflineOutboxService(apiBaseUrl: _apiUrl, crypto: _crypto);
    _auth = AuthSessionService(
      apiBaseUrl: _apiUrl,
      crypto: _crypto,
      clock: _clock,
      outbox: _outbox,
    );
  }

  @override
  void dispose() {
    _outbox.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'رجال الفجر',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: FajrBrandTheme.darkTheme(),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: _session == null
            ? LoginScreen(
                authService: _auth,
                crypto: _crypto,
                onLoggedIn: (s) => setState(() => _session = s),
              )
            : _buildSignedInShell(_session!),
      ),
    );
  }

  Widget _buildSignedInShell(UserSession session) {
    final pages = <Widget>[
      StudentHomeScreen(
        crypto: _crypto,
        clock: _clock,
        mesh: _mesh,
        outbox: _outbox,
        mosqueId: session.mosqueId,
        mosqueName: session.mosqueName,
        userId: session.userId,
        studentName: session.name,
        isSupervisor: session.isSupervisor,
        currentStreak: session.currentStreak,
      ),
      LeaderboardScreen(authService: _auth, token: session.token),
      if (session.isSupervisor)
        SupervisorTransparencyScreen(authService: _auth, token: session.token),
      StudentSettingsScreen(
        authService: _auth,
        crypto: _crypto,
        apiBaseUrl: _apiUrl,
        session: session,
        onLoggedOut: () => setState(() {
          _session = null;
          _navIndex = 0;
        }),
      ),
    ];

    final navLabels = <String>[
      'اليوم',
      'الحملة',
      if (session.isSupervisor) 'الشفافية',
      'حسابي',
    ];

    return Scaffold(
      backgroundColor: FajrColors.night,
      body: IndexedStack(index: _navIndex, children: pages),
      // Signature Brand Kit Floating Pill Navigation Bar (matches examples/phone.png!)
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
          child: Container(
            height: 60,
            decoration: BoxDecoration(
              color: FajrColors.slate,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: FajrColors.ivory.withValues(alpha: 0.08),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(navLabels.length, (i) {
                final active = _navIndex == i;
                return Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _navIndex = i);
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          width: active ? 7 : 0,
                          height: active ? 7 : 0,
                          margin: EdgeInsets.only(bottom: active ? 4 : 0),
                          decoration: const BoxDecoration(
                            color: FajrColors.amber,
                            shape: BoxShape.circle,
                          ),
                        ),
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 180),
                          style: TextStyle(
                            fontFamily: 'NotoSansArabic',
                            fontSize: 13.5,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                            color: active
                                ? FajrColors.amber
                                : FajrColors.ivory.withValues(alpha: 0.8),
                          ),
                          child: Text(navLabels[i]),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}
