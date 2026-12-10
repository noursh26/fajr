import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/theme/fajr_brand_theme.dart';

/// Supervisor Transparency & Present Co-Signing Quorum Screen (Brand-Kit Night/Slate UI).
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
        _awaitingQuorum = (data['awaiting_quorum'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
        _events = (data['events'] as List<dynamic>? ?? [])
            .cast<Map<String, dynamic>>();
      });
    } catch (_) {
      // Offline — preserve last state
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _coSign(int checkinId) async {
    HapticFeedback.mediumImpact();
    try {
      final res = await widget.authService.coSignCheckin(widget.token, checkinId);
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      final approved = res['status'] == 'approved';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approved
                ? 'اكتمل النصاب وتم اعتماد حضور الطالب بنجاح'
                : 'تمت إضافة نقاط ثقتك للنصاب بنجاح',
          ),
          backgroundColor: FajrColors.present,
        ),
      );
      _load();
    } catch (_) {
      if (!mounted) return;
      HapticFeedback.vibrate();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لا يمكن التأييد إلا إذا ثبت حضورك في المسجد اليوم.'),
          backgroundColor: FajrColors.actionNeeded,
        ),
      );
    }
  }

  Future<void> _promptDispute(int eventId) async {
    HapticFeedback.selectionClick();
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اعتراض شفاف على تسجيل حضور'),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: FajrColors.ivory),
          decoration: InputDecoration(
            hintText: 'اكتب سبب الاعتراض (مثلاً: الطالب لم يكن حاضراً اليوم)',
            hintStyle: const TextStyle(color: FajrColors.mutedOnDark),
            filled: true,
            fillColor: FajrColors.night,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(
              'إلغاء',
              style: TextStyle(color: FajrColors.mutedOnDark),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: FajrColors.actionNeeded,
              foregroundColor: FajrColors.night,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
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
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تسجيل الاعتراض وتوثيقه كمّياً لمراجعة السوبر أدمن.'),
          backgroundColor: FajrColors.pending,
        ),
      );
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FajrColors.night,
      appBar: AppBar(
        title: const Text('شفافية المشرفين والنصاب'),
        actions: [
          IconButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              _load();
            },
            icon: const Icon(Icons.refresh_rounded, color: FajrColors.amber),
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: FajrColors.amber),
            )
          : RefreshIndicator(
              color: FajrColors.amber,
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                children: [
                  const Text(
                    'قيد المراجعة · بانتظار تأييد المشرفين الحاضرين اليوم',
                    style: TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      fontSize: 15,
                      color: FajrColors.amber,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_awaitingQuorum.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: FajrColors.slate,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'لا توجد طلبات بانتظار إكمال النصاب حالياً.',
                        style: TextStyle(color: FajrColors.mutedOnDark),
                      ),
                    )
                  else
                    ..._awaitingQuorum.map((c) {
                      final student = c['student'] as Map<String, dynamic>?;
                      final weight =
                          ((c['cumulative_witness_weight'] as num?) ?? 0) * 100;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: FajrColors.slate,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    student?['name'] as String? ?? 'طالب',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15.5,
                                      color: FajrColors.ivory,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'النصاب الحالي: ${weight.round()}% / 100%',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: FajrColors.mutedOnDark,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            FajrPressScale(
                              heavyHaptic: true,
                              onTap: () => _coSign((c['id'] as num).toInt()),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: FajrColors.present,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Text(
                                  'أؤكد حضوره',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: FajrColors.night,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  const SizedBox(height: 22),
                  const Text(
                    'سجل الشفافية الحي للمسجد',
                    style: TextStyle(
                      fontFamily: 'NotoKufiArabic',
                      fontSize: 15,
                      color: FajrColors.ivory,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_events.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: FajrColors.slate,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'لا توجد أحداث رقابية مسجّلة اليوم.',
                        style: TextStyle(color: FajrColors.mutedOnDark),
                      ),
                    )
                  else
                    ..._events.map((ev) {
                      final disputed = ev['disputed_at'] != null;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: disputed
                              ? FajrColors.actionNeeded.withValues(alpha: 0.16)
                              : FajrColors.slate,
                          borderRadius: BorderRadius.circular(20),
                          border: disputed
                              ? Border.all(
                                  color: FajrColors.actionNeeded.withValues(alpha: 0.5),
                                )
                              : null,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ev['summary_ar'] as String? ?? '',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: FajrColors.ivory,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  ev['fajr_date'] as String? ?? '',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: FajrColors.mutedOnDark,
                                  ),
                                ),
                                if (!disputed)
                                  TextButton.icon(
                                    onPressed: () =>
                                        _promptDispute((ev['id'] as num).toInt()),
                                    icon: const Icon(
                                      Icons.flag_outlined,
                                      size: 16,
                                      color: FajrColors.actionNeeded,
                                    ),
                                    label: const Text(
                                      'اعتراض',
                                      style: TextStyle(
                                        color: FajrColors.actionNeeded,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  )
                                else
                                  const FajrStatusPill(
                                    label: 'بحاجة لإجراء',
                                    backgroundColor: FajrColors.actionNeeded,
                                    icon: Icons.flag_rounded,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}
