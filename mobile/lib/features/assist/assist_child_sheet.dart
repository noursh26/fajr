import 'package:flutter/material.dart';

import '../../core/crypto/ble_token_service.dart';
import '../../core/sync/offline_outbox_service.dart';
import '../../core/time/offline_clock_service.dart';
import '../checkin/live_face_camera_screen.dart';

/// 3-Tap Offline Elementary Kid / Phoneless Friend Check-In Sheet:
/// - Zero printed cards needed (uses offline cached mosque roster!).
/// - Supports BOTH:
///   1) Instant direct confirm (for high-trust supervisors OR elementary `< 13` 2-witness flow + optional PIN)
///   2) 1-tap Live Face Check of friend (with instant offline Anti-Face-Swap self-exclusion!)
/// - Auto-syncs immediately upon internet reconnect.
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

    // Double-check instant offline Anti-Face-Swap Guard!
    if (capturedFaceVector != null &&
        await widget.crypto.isRecorderOwnFace(capturedFaceVector)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('هذا وجهك أنت! يرجى توجيه الكاميرا لوجه صديقك فقط.'),
          backgroundColor: Color(0xFFC23B3B),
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

    widget.onSaved();
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'تم تسجيل (${target.name}) أوفلاين وسيتزامن فور توفر الإنترنت ✅',
        ),
        backgroundColor: const Color(0xFF147A5C),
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
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      decoration: const BoxDecoration(
        color: Colors.white,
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
                color: const Color(0xFFD7D0C4),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'تسجيل صديق / طالب ابتدائي (أوفلاين)',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            onChanged: _loadRoster,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم أو الكود...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: const Color(0xFFF6F4EF),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _results.isEmpty
                ? const Center(
                    child: Text(
                      'لا توجد نتائج في قائمة المسجد المحفوظة.',
                      style: TextStyle(color: Color(0xFF5A6877)),
                    ),
                  )
                : ListView.separated(
                    itemCount: _results.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final student = _results[i];
                      final isSelected = _selected?.id == student.id;
                      return ListTile(
                        selected: isSelected,
                        selectedTileColor: const Color(0xFFE3F4EE),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        title: Text(
                          student.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          student.ageGroup == 'child'
                              ? 'ابتدائي • بدون بطاقة ورقية'
                              : 'كود: ${student.shortCode ?? '—'}',
                        ),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle, color: Color(0xFF147A5C))
                            : null,
                        onTap: () => setState(() => _selected = student),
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
              decoration: InputDecoration(
                hintText: 'رمز PIN الصديق (اختياري لزيادة نقاط الثقة +10%)',
                filled: true,
                fillColor: const Color(0xFFF6F4EF),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (_selected != null && _selected!.hasBiometric && !widget.isSupervisor) ...[
            ElevatedButton.icon(
              onPressed: _saving ? null : _captureFriendFaceAndSubmit,
              icon: const Icon(Icons.face_retouching_natural_rounded),
              label: Text(
                'تأكيد بوجه (${_selected!.name}) الحي',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF147A5C),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          ElevatedButton(
            onPressed: (_selected == null || _saving)
                ? null
                : () => _submitForSelected(),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0C1B2A),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(
              _saving
                  ? 'جاري الحفظ...'
                  : _selected == null
                      ? 'اختر اسم الطالب أولاً'
                      : widget.isSupervisor
                          ? 'تسجيل إشرافي فوري (${_selected!.name}) ✅'
                          : 'تسجيل بالشهادة (${_selected!.name}) ✅',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
