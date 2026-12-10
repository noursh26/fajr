import 'dart:math';

/// Mirror of the server's `UsernameGenerator`: turns an Arabic name into a short
/// latin handle ("محمد أحمد" → "mohammad.a"). Used for an instant preview while
/// typing; the server picks the final unique suffix.
class UsernameSuggester {
  static const _known = {
    'محمد': 'mohammad', 'أحمد': 'ahmad', 'احمد': 'ahmad', 'عبدالله': 'abdullah', 'عمر': 'omar', 'علي': 'ali',
    'يوسف': 'yousef', 'إبراهيم': 'ibrahim', 'ابراهيم': 'ibrahim', 'خالد': 'khaled', 'حمزة': 'hamza', 'مصطفى': 'mustafa',
    'عثمان': 'othman', 'زيد': 'zaid', 'أنس': 'anas', 'انس': 'anas', 'معاذ': 'moath', 'بلال': 'bilal', 'سعد': 'saad',
    'نور': 'nour', 'إياد': 'iyad', 'اياد': 'iyad', 'محمود': 'mahmoud', 'حسن': 'hasan', 'حسين': 'hussein',
    'عبدالرحمن': 'abdulrahman', 'طارق': 'tareq', 'ياسر': 'yaser', 'آدم': 'adam',
  };

  static const _letters = {
    'ا': 'a', 'أ': 'a', 'إ': 'i', 'آ': 'a', 'ء': '', 'ؤ': 'o', 'ئ': 'e', 'ب': 'b', 'ت': 't', 'ث': 'th', 'ج': 'j',
    'ح': 'h', 'خ': 'kh', 'د': 'd', 'ذ': 'th', 'ر': 'r', 'ز': 'z', 'س': 's', 'ش': 'sh', 'ص': 's', 'ض': 'd', 'ط': 't',
    'ظ': 'z', 'ع': 'a', 'غ': 'gh', 'ف': 'f', 'ق': 'q', 'ك': 'k', 'ل': 'l', 'م': 'm', 'ن': 'n', 'ه': 'h', 'ة': 'a',
    'و': 'w', 'ي': 'y', 'ى': 'a', 'ـ': '',
  };

  static String base(String name) {
    var n = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    n = n.replaceAll(RegExp('[ً-ٰٟ]'), '');
    n = n.replaceAll('عبد الله', 'عبدالله').replaceAll('عبد الرحمن', 'عبدالرحمن');
    final parts = n.split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'fajr';

    var first = _latin(parts[0]);
    if (first.length > 14) first = first.substring(0, 14);
    if (first.length < 2) first = 'fajr';
    final second = parts.length > 1 ? _latin(parts[1]) : '';
    return second.isNotEmpty ? '$first.${second[0]}' : first;
  }

  static String preview(String name, {Random? random}) {
    final r = random ?? Random();
    return '${base(name)}.${1000 + r.nextInt(9000)}';
  }

  static String _latin(String word) {
    final known = _known[word];
    if (known != null) return known;
    final chars = word.split('');
    final b = StringBuffer();
    for (var i = 0; i < chars.length; i++) {
      final ch = chars[i];
      if (i == chars.length - 1 && ch == 'ي') {
        b.write('i');
      } else if (_letters.containsKey(ch)) {
        b.write(_letters[ch]);
      } else if (RegExp(r'[a-zA-Z0-9]').hasMatch(ch)) {
        b.write(ch.toLowerCase());
      }
    }
    return b.toString().replaceAllMapped(RegExp(r'(.)\1+'), (m) => m[1]!);
  }
}
