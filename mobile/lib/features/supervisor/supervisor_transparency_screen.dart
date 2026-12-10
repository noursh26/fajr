import 'package:flutter/material.dart';

import '../../core/auth/auth_session_service.dart';

/// Supervisor Transparency & Co-Signing Quorum Screen:
/// 1. Shows check-ins initiated by low-trust supervisors awaiting present co-signers (`Sum(T) >= 1.00`).
/// 2. Shows ALL direct check-ins by other supervisors with a 1-tap "اعتراض 🚩" button for full anti-forgery transparency.
class SupervisorTransparencyScreen extends StatefulWidget {
  final AuthSessionService authService;
  final String token;

  const SupervisorTransparencyScreen({
    super.key,
    required this.authService,
    required this.token,
  });

  @override
  State<SupervisorTransparencyScreen> createState() =>
      _SupervisorTransparencyScreenState();
}

class _SupervisorTransparencyScreenState
    extends State<SupervisorTransparencyScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _awaitingQuorum = const [];
  List<Map<String, dynamic>> _events = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data =
          await widget.authService.fetchSupervisorTransparencyFeed(widget.token);
      if (!mounted) return;
      setState(() {
        _awaitingQuorum =
            (data['awaiting_quorum'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
        _events =
            (data['events'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
      });
    } catch (_) {
      // Offline — gracefully preserve last state
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _coSign(int checkinId) async {
    try {
      final res = await widget.authService.coSignCheckin(widget.token, checkinId);
      if (!mounted) return;
      final approved = res['status'] == 'approved';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approved
                ? 'اكتمل النصاب وتم اعتماد حضور الطالب بنجاح ✅'
                : 'تمت إضافة نقاط ثقتك للنصاب بنجاح',
          ),
          backgroundColor: const Color(0xFF147A5C),
        ),
      );
      _load();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا يمكن التأييد إلا إذا ثبت حضورك في المسجد اليوم.'),
          backgroundColor: Color(0xFFC23B3B),
        ),
      );
    }
  }

  Future<void> _promptDispute(int eventId) async {
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اعتراض شفاف على تسجيل حضور'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'اكتب سبب الاعتراض (مثلاً: الطالب لم يكن حاضراً اليوم)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFC23B3B),
              foregroundColor: Colors.white,
            ),
            child: const Text('رفع الاعتراض'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (reason != null && reason.length >= 4) {
      await widget.authService
          .disputeTransparencyEvent(widget.token, eventId, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تسجيل الاعتراض وتصعيده للسوبر أدمن في السجل الكمّي.'),
        ),
      );
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4EF),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1B2A),
        foregroundColor: Colors.white,
        title: const Text('شفافية المشرفين ونصاب الحاضرين'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'طلبات بانتظار إكمال النصاب (للمشرفين الحاضرين اليوم فقط)',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  if (_awaitingQuorum.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد حالات معلّقة بانتظار النصاب حالياً.'),
                      ),
                    )
                  else
                    ..._awaitingQuorum.map((c) {
                      final student = c['student'] as Map<String, dynamic>?;
                      final weight = ((c['cumulative_witness_weight'] as num?) ?? 0) * 100;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          title: Text(
                            student?['name'] as String? ?? 'طالب',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text('النصاب الحالي: ${weight.round()}% / 100%'),
                          trailing: ElevatedButton(
                            onPressed: () => _coSign((c['id'] as num).toInt()),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF147A5C),
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('أؤكد حضوره ✅'),
                          ),
                        ),
                      );
                    }),
                  const SizedBox(height: 20),
                  const Text(
                    'سجل الشفافية الحي للمسجد',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  ..._events.map((ev) {
                    final disputed = ev['disputed_at'] != null;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: disputed ? const Color(0xFFFCEAEA) : Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ev['summary_ar'] as String? ?? '',
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  ev['fajr_date'] as String? ?? '',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF5A6877)),
                                ),
                                if (!disputed)
                                  TextButton.icon(
                                    onPressed: () => _promptDispute((ev['id'] as num).toInt()),
                                    icon: const Icon(Icons.flag_outlined, size: 16, color: Color(0xFFC23B3B)),
                                    label: const Text(
                                      'اعتراض',
                                      style: TextStyle(color: Color(0xFFC23B3B)),
                                    ),
                                  )
                                else
                                  const Text(
                                    'مُعترض عليه 🚩',
                                    style: TextStyle(
                                      color: Color(0xFFC23B3B),
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}
