import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/crypto/ble_token_service.dart';
import '../../core/sync/offline_outbox_service.dart';
import '../../core/theme/fajr_brand_theme.dart';
import '../../core/time/offline_clock_service.dart';
import '../checkin/live_face_camera_screen.dart';

/// 3-Tap Offline Elementary Kid / Phoneless Friend Check-In Sheet (Brand-Kit Night/Slate UI).
class AssistChildSheet extends StatefulWidget {
  final int mosqueId;
  final int recorderId;
  final bool isSupervisor;
  final BleTokenService crypto;
  final OfflineClockService clock;
  final OfflineOutboxService outbox;
  final VoidCallback onSaved;

  const AssistChildSheet({
    super.key,
    required this.mosqueId,
    required this.recorderId,
    required this.isSupervisor,
    required this.crypto,
    required this.clock,
    required this.outbox,
    required this.onSaved,
  });

  @override
  State<AssistChildSheet> createState() => _AssistChildSheetState();
}

class _AssistChildSheetState extends State<AssistChildSheet> {
  final _searchCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  List<OfflineRosterStudent> _results = const [];
  OfflineRosterStudent? _selected;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadRoster('');
  }

  Future<void> _loadRoster(String q) async {
    final rows = await widget.outbox.searchOfflineRoster(q);
    if (mounted) {
      setState(() {
        _results = rows.where((r) => r.id != widget.recorderId).toList();
      });
    }
  }

  Future<void> _captureFriendFaceAndSubmit() async {
    final target = _selected;
    if (target == null) return;

    final outcome = await Navigator.of(context).push<FaceCaptureOutcome>(
      MaterialPageRoute(
        builder: (_) => LiveFaceCameraScreen(
          crypto: widget.crypto,
          promptTitle: 'وجّه الكاميرا لوجه (${target.name})',
          isSelfCheck: false,
        ),
      ),
    );

    if (outcome != null) {
      await _submitForSelected(
        capturedFaceVector: outcome.embedding,
        livenessScore: outcome.livenessScore,
      );
    }
  }

  Future<void> _submitForSelected({
    List<double>? capturedFaceVector,
    double? livenessScore,
  }) async {
    final target = _selected;
    if (target == null) return;

    if (capturedFaceVector != null &&
        await widget.crypto.isRecorderOwnFace(capturedFaceVector)) {
      if (!mounted) return;
      HapticFeedback.vibrate();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('هذا وجهك أنت! يرجى توجيه الكاميرا لوجه صديقك فقط.'),
          backgroundColor: FajrColors.actionNeeded,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    final nowMs = await widget.clock.currentMonotonicUtcMs();
    final dayKey = DateTime.fromMillisecondsSinceEpoch(nowMs, isUtc: true)
        .toIso8601String()
        .substring(0, 10);

    await widget.outbox.enqueueOutboxPayload(
      idempotencyKey: 'assist_${widget.recorderId}_${target.id}_$dayKey',
      payload: {
        'mosque_id': widget.mosqueId,
        'assisted_checkins': [
          {
            'student_id': target.id,
            'captured_at_utc_ms': nowMs,
            'as_supervisor': widget.isSupervisor,
            if (_pinCtrl.text.trim().isNotEmpty) 'pin': _pinCtrl.text.trim(),
            if (capturedFaceVector != null)
              'face_probe_vector': capturedFaceVector,
            if (livenessScore != null) 'face_liveness_score': livenessScore,
          },
        ],
      },
    );

    HapticFeedback.heavyImpact();
    widget.onSaved();
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'جزاك الله خيراً! تم تسجيل (${target.name}) أوفلاين (+2 نقاط رفيق)',
        ),
        backgroundColor: FajrColors.present,
      ),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      decoration: const BoxDecoration(
        color: FajrColors.night,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: FajrColors.ivory.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'تسجيل صديق / طالب ابتدائي (أوفلاين)',
            style: TextStyle(
              fontFamily: 'NotoKufiArabic',
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: FajrColors.ivory,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: _loadRoster,
            style: const TextStyle(color: FajrColors.ivory),
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم أو الكود...',
              hintStyle: const TextStyle(color: FajrColors.mutedOnDark),
              prefixIcon: const Icon(Icons.search_rounded, color: FajrColors.amber),
              filled: true,
              fillColor: FajrColors.slate,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _results.isEmpty
                ? const Center(
                    child: Text(
                      'لا توجد نتائج في قائمة المسجد المحفوظة.',
                      style: TextStyle(color: FajrColors.mutedOnDark),
                    ),
                  )
                : ListView.separated(
                    itemCount: _results.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final student = _results[i];
                      final isSelected = _selected?.id == student.id;
                      return GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _selected = student);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? FajrColors.present
                                : FajrColors.slate,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      student.name,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: isSelected
                                            ? FajrColors.night
                                            : FajrColors.ivory,
                                      ),
                                    ),
                                    Text(
                                      student.ageGroup == 'child'
                                          ? 'ابتدائي · بدون بطاقة ورقية'
                                          : 'كود: ${student.shortCode ?? '—'}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isSelected
                                            ? FajrColors.night.withValues(alpha: 0.75)
                                            : FajrColors.mutedOnDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                const Icon(
                                  Icons.check_circle_rounded,
                                  color: FajrColors.night,
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_selected != null) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _pinCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              style: const TextStyle(color: FajrColors.ivory),
              decoration: InputDecoration(
                hintText: 'رمز PIN الصديق (اختياري لزيادة نقاط الثقة)',
                hintStyle: const TextStyle(color: FajrColors.mutedOnDark),
                filled: true,
                fillColor: FajrColors.slate,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (_selected != null &&
              _selected!.hasBiometric &&
              !widget.isSupervisor) ...[
            FajrPressScale(
              heavyHaptic: true,
              onTap: _saving ? null : _captureFriendFaceAndSubmit,
              child: Container(
                height: 50,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: FajrColors.present,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'تأكيد بوجه (${_selected!.name}) الحي',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: FajrColors.night,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          FajrPressScale(
            heavyHaptic: true,
            onTap: (_selected == null || _saving)
                ? null
                : () => _submitForSelected(),
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _selected == null
                    ? FajrColors.slate
                    : FajrColors.amber,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                _saving
                    ? 'جارٍ الحفظ...'
                    : _selected == null
                        ? 'اختر اسم الطالب أولاً'
                        : widget.isSupervisor
                            ? 'تسجيل إشرافي فوري (${_selected!.name})'
                            : 'تسجيل بالشهادة (${_selected!.name})',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: _selected == null
                      ? FajrColors.mutedOnDark
                      : FajrColors.night,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
