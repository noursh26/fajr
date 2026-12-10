import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../enrollment/face_enrollment_screen.dart';

/// Student Settings & Store-Compliance Screen:
/// - Manual Offline Pack Refresh (30-day Fajr times + mosque roster)
/// - Guided 3-Angle Face Enrollment
/// - Streak Freeze Request (illness/travel)
/// - Mandatory Apple/Google Store Permanent Account & Biometric Deletion Button
class StudentSettingsScreen extends StatefulWidget {
  final AuthSessionService authService;
  final BleTokenService crypto;
  final String apiBaseUrl;
  final UserSession session;
  final VoidCallback onLoggedOut;

  const StudentSettingsScreen({
    super.key,
    required this.authService,
    required this.crypto,
    required this.apiBaseUrl,
    required this.session,
    required this.onLoggedOut,
  });

  @override
  State<StudentSettingsScreen> createState() => _StudentSettingsScreenState();
}

class _StudentSettingsScreenState extends State<StudentSettingsScreen> {
  bool _busy = false;

  Future<void> _refreshOfflinePack() async {
    setState(() => _busy = true);
    try {
      await widget.authService.refreshOfflinePack(widget.session.token);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تحديث مواقيت الفجر (30 يوماً) وقائمة المسجد أوفلاين ✅'),
          backgroundColor: Color(0xFF147A5C),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تأكد من اتصالك بالإنترنت للتحديث.')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestStreakFreeze() async {
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('طلب تجميد السلسلة (عذر)'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'اذكر العذر باختصار (مرض أو سفر)...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('إرسال الطلب'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (reason == null || reason.length < 3) return;
    try {
      final dio = Dio(BaseOptions(
        baseUrl: widget.apiBaseUrl,
        headers: {
          'Authorization': 'Bearer ${widget.session.token}',
          'Accept': 'application/json',
        },
      ));
      await dio.post('/streaks/freeze-request', data: {
        'fajr_date': DateTime.now().toIso8601String().substring(0, 10),
        'reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم رفع طلب تجميد السلسلة بنجاح ✅'),
          backgroundColor: Color(0xFF147A5C),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر إرسال الطلب أو تجاوزت الحد الشهري.')),
      );
    }
  }

  Future<void> _confirmPermanentDeletion() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الحساب والبيانات نهائياً'),
        content: const Text(
          'سيتم حذف حسابك وكافة البيانات البيومترية المشفّرة نهائياً من السيرفر ومن هاتفك. هل أنت متأكد؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFC23B3B),
              foregroundColor: Colors.white,
            ),
            child: const Text('نعم، احذف نهائياً'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await widget.authService.deleteAccountPermanently(widget.session.token);
    widget.onLoggedOut();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4EF),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0C1B2A),
        foregroundColor: Colors.white,
        title: const Text('حسابي والإعدادات'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.sync_rounded, color: Color(0xFF147A5C)),
              title: const Text('تحديث بيانات المسجد الأوفلاين (30 يوماً)'),
              subtitle: const Text('مواقيت الفجر + قائمة الأصدقاء + تثبيت الساعة'),
              trailing: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_left),
              onTap: _busy ? null : _refreshOfflinePack,
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.face_retouching_natural_rounded, color: Color(0xFF0C1B2A)),
              title: const Text('تسجيل / تحديث بصمة الوجه (3 زوايا)'),
              subtitle: const Text('مشفّرة محلياً — لا تُحفظ أي صورة خام'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => FaceEnrollmentScreen(
                    crypto: widget.crypto,
                    apiBaseUrl: widget.apiBaseUrl,
                    token: widget.session.token,
                  ),
                ),
              ),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.ac_unit_rounded, color: Color(0xFFC68627)),
              title: const Text('طلب تجميد السلسلة (مرض / سفر)'),
              subtitle: const Text('يحمي سلسلتك عند وجود عذر مشروع'),
              trailing: const Icon(Icons.chevron_left),
              onTap: _requestStreakFreeze,
            ),
          ),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: () async {
              await widget.authService.logout();
              widget.onLoggedOut();
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('تسجيل الخروج'),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _confirmPermanentDeletion,
            icon: const Icon(Icons.delete_forever_rounded, color: Color(0xFFC23B3B)),
            label: const Text(
              'حذف الحساب وكافة البيانات البيومترية نهائياً',
              style: TextStyle(color: Color(0xFFC23B3B)),
            ),
          ),
        ],
      ),
    );
  }
}
