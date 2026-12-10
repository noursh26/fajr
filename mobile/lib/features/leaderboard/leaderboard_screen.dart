import 'package:flutter/material.dart';

import '../../core/auth/auth_session_service.dart';

/// Clean 3-tab Leaderboard Screen (مسجدي / الحملة / تحدي المساجد المرجّح).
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
      backgroundColor: const Color(0xFFF6F4EF),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1B2A),
        foregroundColor: Colors.white,
        title: const Text('لوحات الصدارة'),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: const Color(0xFFC68627),
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          tabs: const [
            Tab(text: 'مسجدي'),
            Tab(text: 'الحملة'),
            Tab(text: 'المساجد'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _buildStudentList(_data['mosque'] ?? const []),
                _buildStudentList(_data['global'] ?? const []),
                _buildMosqueList(_data['mosques'] ?? const []),
              ],
            ),
    );
  }

  Widget _buildStudentList(List<Map<String, dynamic>> items) {
    if (items.isEmpty) {
      return const Center(child: Text('لا توجد بيانات متاحة حالياً.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final it = items[i];
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE3DDD2)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: i < 3
                    ? const Color(0xFFF6EBD4)
                    : const Color(0xFFF0ECE4),
                child: Text(
                  '${it['rank']}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: i < 3
                        ? const Color(0xFF9C6615)
                        : const Color(0xFF122130),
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
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '🔥 سلسلة ${it['current_streak']} أيام • تبكير ${it['early_count']}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF5A6877)),
                    ),
                  ],
                ),
              ),
              Text(
                '${it['total_points']} نقطة',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF147A5C),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMosqueList(List<Map<String, dynamic>> items) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final m = items[i];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE3DDD2)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: const Color(0xFF0C1B2A),
                child: Text(
                  '${m['rank']}',
                  style: const TextStyle(
                    color: Color(0xFFC68627),
                    fontWeight: FontWeight.w800,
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
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${m['city']} • ${m['active_students']} طلاب نشطين',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF5A6877)),
                    ),
                  ],
                ),
              ),
              Text(
                '${((m['bayesian_score'] as num?) ?? 0).toStringAsFixed(2)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF147A5C),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
