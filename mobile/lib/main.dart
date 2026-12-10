import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:workmanager/workmanager.dart';

import 'core/auth/auth_session_service.dart';
import 'core/ble/mosque_mesh_service.dart';
import 'core/crypto/ble_token_service.dart';
import 'core/sync/offline_outbox_service.dart';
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
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF0C1B2A),
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: _session == null
            ? LoginScreen(
                authService: _auth,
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

    return Scaffold(
      body: IndexedStack(index: _navIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navIndex,
        onDestinationSelected: (i) => setState(() => _navIndex = i),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.mosque_outlined),
            selectedIcon: Icon(Icons.mosque_rounded),
            label: 'الفجر',
          ),
          const NavigationDestination(
            icon: Icon(Icons.emoji_events_outlined),
            selectedIcon: Icon(Icons.emoji_events_rounded),
            label: 'الصدارة',
          ),
          if (session.isSupervisor)
            const NavigationDestination(
              icon: Icon(Icons.verified_user_outlined),
              selectedIcon: Icon(Icons.verified_user_rounded),
              label: 'الشفافية',
            ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'حسابي',
          ),
        ],
      ),
    );
  }
}
