import 'dart:math' as math;

/// Encouraging identity tiers by streak length (never shaming — a missed day simply
/// shows the current tier again).
class FajrTier {
  final String title;
  final int minDays;
  final int? nextAt;
  final String encouragement;
  const FajrTier(this.title, this.minDays, this.nextAt, this.encouragement);
}

class FajrTiers {
  static const all = [
    FajrTier('بداية النور', 0, 7, 'خطوة مباركة نحو عادة الفجر في المسجد.'),
    FajrTier('رفيق الفجر', 7, 14, 'أسبوع من الثبات والرفقة الطيبة.'),
    FajrTier('نجم الفجر', 14, 30, 'ثبات رائع يضيء صف الفجر كل صباح.'),
    FajrTier('فارس الفجر', 30, 60, 'شهر كامل من الهمّة والتبكير.'),
    FajrTier('حارس الفجر', 60, null, 'قدوة راسخة ومصدر إلهام لأهل المسجد.'),
  ];

  static FajrTier forDays(int days) => all.lastWhere((t) => days >= t.minDays, orElse: () => all.first);

  static double progress(int days) {
    final t = forDays(days);
    if (t.nextAt == null) return 1;
    return ((days - t.minDays) / math.max(1, t.nextAt! - t.minDays)).clamp(0.0, 1.0);
  }
}
