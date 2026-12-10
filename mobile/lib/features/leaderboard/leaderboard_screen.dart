import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/theme/fajr_brand_theme.dart';

/// Brand-Kit Campaign & Companionship Leaderboard (`dawn-milestone-lantern.jpg` + Ethical Tiers).
class LeaderboardScreen extends StatefulWidget {
  final AuthSessionService authService;
  final String token;

  const LeaderboardScreen({
    super.key,
    required this.authService,
    required this.token,
  });

  @override
  State<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends State<LeaderboardScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final Map<String, List<Map<String, dynamic>>> _data = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        widget.authService.fetchLeaderboard(widget.token, 'mosque'),
        widget.authService.fetchLeaderboard(widget.token, 'global'),
        widget.authService.fetchLeaderboard(widget.token, 'mosques'),
      ]);
      if (!mounted) return;
      setState(() {
        _data['mosque'] = results[0];
        _data['global'] = results[1];
        _data['mosques'] = results[2];
      });
    } catch (_) {
      // Offline fallback
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FajrColors.night,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Dawn Lantern Architectural Header Banner
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Image.asset(
                        'assets/brand/dawn-milestone-lantern.jpg',
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            const ColoredBox(color: FajrColors.slate),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerRight,
                          end: Alignment.centerLeft,
                          colors: [
                            FajrColors.night.withValues(alpha: 0.94),
                            FajrColors.night.withValues(alpha: 0.65),
                          ],
                        ),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'رفقة قبل المنافسة',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: FajrColors.amber,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'مواظبة الحملة والمساجد',
                                  style: TextStyle(
                                    fontFamily: 'NotoKufiArabic',
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: FajrColors.ivory,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              _loadAll();
                            },
                            icon: const Icon(
                              Icons.refresh_rounded,
                              color: FajrColors.amber,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Brand Slate Pill Tab Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: FajrColors.slate,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: TabBar(
                  controller: _tabs,
                  dividerColor: Colors.transparent,
                  indicatorSize: TabBarIndicatorSize.tab,
                  indicator: BoxDecoration(
                    color: FajrColors.amber,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  labelColor: FajrColors.night,
                  unselectedLabelColor: FajrColors.ivory,
                  labelStyle: const TextStyle(
                    fontFamily: 'NotoSansArabic',
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                  onTap: (_) => HapticFeedback.selectionClick(),
                  tabs: const [
                    Tab(text: 'مسجدي'),
                    Tab(text: 'الحملة'),
                    Tab(text: 'المساجد'),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: FajrColors.amber),
                    )
                  : TabBarView(
                      controller: _tabs,
                      children: [
                        _buildStudentList(_data['mosque'] ?? const []),
                        _buildStudentList(_data['global'] ?? const []),
                        _buildMosqueList(_data['mosques'] ?? const []),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStudentList(List<Map<String, dynamic>> items) {
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'تظهر قائمة المواظبة بعد تسجيل أول أيام الحملة.',
          style: TextStyle(color: FajrColors.mutedOnDark),
        ),
      );
    }
    return RefreshIndicator(
      color: FajrColors.amber,
      onRefresh: _loadAll,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final it = items[i];
          final streak = (it['current_streak'] as num?)?.toInt() ?? 0;
          final tier = FajrMotivation.tierForDays(streak);
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: FajrColors.slate,
              borderRadius: BorderRadius.circular(18),
              border: i < 3
                  ? Border.all(color: FajrColors.amber.withValues(alpha: 0.35))
                  : null,
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i < 3 ? FajrColors.amber : FajrColors.night,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${it['rank']}',
                    style: TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      fontWeight: FontWeight.w700,
                      color: i < 3 ? FajrColors.night : FajrColors.ivory,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        it['student_name'] as String? ?? '',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: FajrColors.ivory,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${tier.titleAr} · $streak أيام · تبكير ${it['early_count']}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: FajrColors.mutedOnDark,
                        ),
                      ),
                    ],
                  ),
                ),
                FajrStatusPill(
                  label: '${it['total_points']} ن',
                  backgroundColor: FajrColors.present,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildMosqueList(List<Map<String, dynamic>> items) {
    if (items.isEmpty) {
      return const Center(
        child: Text(
          'لا توجد مساجد مسجّلة في الحملة بعد.',
          style: TextStyle(color: FajrColors.mutedOnDark),
        ),
      );
    }
    return RefreshIndicator(
      color: FajrColors.amber,
      onRefresh: _loadAll,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 24),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final m = items[i];
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: FajrColors.slate,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: FajrColors.night,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${m['rank']}',
                    style: const TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      color: FajrColors.amber,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m['mosque_name'] as String? ?? '',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: FajrColors.ivory,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        '${m['city']} · ${m['active_students']} طلاب مشاركون',
                        style: const TextStyle(
                          fontSize: 12,
                          color: FajrColors.mutedOnDark,
                        ),
                      ),
                    ],
                  ),
                ),
                FajrStatusPill(
                  label: ((m['bayesian_score'] as num?) ?? 0).toStringAsFixed(2),
                  backgroundColor: FajrColors.amber,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
