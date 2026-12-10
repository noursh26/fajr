import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/auth_session_service.dart';
import '../../core/crypto/ble_token_service.dart';
import '../../core/theme/fajr_brand_theme.dart';
import '../enrollment/face_enrollment_screen.dart';

/// Brand-Kit Student Profile, Ethical Freeze Shield & Store-Compliance Settings Screen.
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
    HapticFeedback.selectionClick();
    setState(() => _busy = true);
    try {
      await widget.authService.refreshOfflinePack(widget.session.token);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم تحديث مواقيت الفجر (30 يوماً) وقائمة المسجد أوفلاين'),
          backgroundColor: FajrColors.present,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تأكد من اتصالك بالإنترنت للتحديث.'),
          backgroundColor: FajrColors.pending,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestStreakFreeze() async {
    HapticFeedback.selectionClick();
    final ctrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('درع العذر — حفظ السلسلة'),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: FajrColors.ivory),
          decoration: InputDecoration(
            hintText: 'اذكر العذر باختصار (مرض أو سفر)...',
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
              backgroundColor: FajrColors.amber,
              foregroundColor: FajrColors.night,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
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
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم رفع طلب العذر — سلسلتك بأمان حتى مراجعة المشرف'),
          backgroundColor: FajrColors.present,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر إرسال الطلب أو تجاوزت الحد الشهري.'),
          backgroundColor: FajrColors.actionNeeded,
        ),
      );
    }
  }

  Future<void> _confirmPermanentDeletion() async {
    HapticFeedback.mediumImpact();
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
            child: const Text(
              'إلغاء',
              style: TextStyle(color: FajrColors.mutedOnDark),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: FajrColors.actionNeeded,
              foregroundColor: FajrColors.night,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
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
    final tier = FajrMotivation.tierForDays(widget.session.currentStreak);
    return Scaffold(
      backgroundColor: FajrColors.night,
      appBar: AppBar(title: const Text('حسابي والإعدادات')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          // Profile & Tier Identity Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: FajrColors.slate,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                DawnCommitmentRing(
                  progress: FajrMotivation.progressInTier(
                    widget.session.currentStreak,
                  ),
                  size: 68,
                  centerLabel: '${widget.session.currentStreak}',
                  centerSublabel: 'يوماً',
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FajrStatusPill(
                        label: 'مرتبة ${tier.titleAr}',
                        backgroundColor: FajrColors.amber,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.session.name,
                        style: const TextStyle(
                          fontFamily: 'NotoKufiArabic',
                          fontSize: 18,
                          color: FajrColors.ivory,
                        ),
                      ),
                      Text(
                        widget.session.mosqueName,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: FajrColors.mutedOnDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          _SettingsTile(
            icon: Icons.sync_rounded,
            iconColor: FajrColors.present,
            title: 'تحديث بيانات المسجد أوفلاين (30 يوماً)',
            subtitle: 'مواقيت الفجر + قائمة المسجد + تثبيت الساعة',
            trailing: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: FajrColors.amber,
                    ),
                  )
                : const Icon(Icons.chevron_left_rounded, color: FajrColors.mutedOnDark),
            onTap: _busy ? null : _refreshOfflinePack,
          ),
          const SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.face_retouching_natural_rounded,
            iconColor: FajrColors.amber,
            title: 'تسجيل / تحديث بصمة الوجه (3 زوايا)',
            subtitle: 'مشفّرة محلياً — لا تُحفظ أي صورة خام نهائياً',
            trailing: const Icon(Icons.chevron_left_rounded, color: FajrColors.mutedOnDark),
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
          const SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.shield_outlined,
            iconColor: FajrColors.present,
            title: 'درع العذر (مرض أو سفر)',
            subtitle: 'يحمي استمراريتك دون انقطاع عند وجود عذر مشروع',
            trailing: const Icon(Icons.chevron_left_rounded, color: FajrColors.mutedOnDark),
            onTap: _requestStreakFreeze,
          ),

          const SizedBox(height: 24),

          FajrPressScale(
            onTap: () async {
              await widget.authService.logout();
              widget.onLoggedOut();
            },
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: FajrColors.slate,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: FajrColors.ivory.withValues(alpha: 0.14),
                ),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.logout_rounded, color: FajrColors.ivory, size: 20),
                  SizedBox(width: 8),
                  Text(
                    'تسجيل الخروج',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: FajrColors.ivory,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton.icon(
            onPressed: _confirmPermanentDeletion,
            icon: const Icon(
              Icons.delete_forever_rounded,
              color: FajrColors.actionNeeded,
            ),
            label: const Text(
              'حذف الحساب وكافة البيانات البيومترية نهائياً',
              style: TextStyle(
                color: FajrColors.actionNeeded,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FajrPressScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: FajrColors.slate,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: FajrColors.night,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: iconColor, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      color: FajrColors.ivory,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: FajrColors.mutedOnDark,
                    ),
                  ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}
