<?php

namespace App\Support;

use App\Models\User;

/**
 * Generates a short, readable, unique username from the person's (usually Arabic) name,
 * e.g. "محمد أحمد" → "mohammad.a.4821". Students never have to invent one.
 */
final class UsernameGenerator
{
    /** Common first-name spellings that a letter-by-letter map gets wrong. */
    private const KNOWN = [
        'محمد' => 'mohammad', 'أحمد' => 'ahmad', 'احمد' => 'ahmad', 'عبدالله' => 'abdullah', 'عبد الله' => 'abdullah',
        'عمر' => 'omar', 'علي' => 'ali', 'يوسف' => 'yousef', 'إبراهيم' => 'ibrahim', 'ابراهيم' => 'ibrahim',
        'خالد' => 'khaled', 'حمزة' => 'hamza', 'مصطفى' => 'mustafa', 'عثمان' => 'othman', 'زيد' => 'zaid',
        'أنس' => 'anas', 'انس' => 'anas', 'معاذ' => 'moath', 'بلال' => 'bilal', 'سعد' => 'saad',
        'نور' => 'nour', 'إياد' => 'iyad', 'اياد' => 'iyad', 'محمود' => 'mahmoud', 'حسن' => 'hasan', 'حسين' => 'hussein',
        'عبدالرحمن' => 'abdulrahman', 'عبد الرحمن' => 'abdulrahman', 'طارق' => 'tareq', 'ياسر' => 'yaser', 'آدم' => 'adam',
    ];

    private const LETTERS = [
        'ا' => 'a', 'أ' => 'a', 'إ' => 'i', 'آ' => 'a', 'ء' => '', 'ؤ' => 'o', 'ئ' => 'e', 'ب' => 'b', 'ت' => 't',
        'ث' => 'th', 'ج' => 'j', 'ح' => 'h', 'خ' => 'kh', 'د' => 'd', 'ذ' => 'th', 'ر' => 'r', 'ز' => 'z',
        'س' => 's', 'ش' => 'sh', 'ص' => 's', 'ض' => 'd', 'ط' => 't', 'ظ' => 'z', 'ع' => 'a', 'غ' => 'gh',
        'ف' => 'f', 'ق' => 'q', 'ك' => 'k', 'ل' => 'l', 'م' => 'm', 'ن' => 'n', 'ه' => 'h', 'ة' => 'a',
        'و' => 'w', 'ي' => 'y', 'ى' => 'a', 'ـ' => '',
    ];

    public function suggest(string $name): string
    {
        $base = $this->base($name);
        for ($attempt = 0; $attempt < 25; $attempt++) {
            $candidate = $base.'.'.random_int(1000, 9999);
            if (! User::query()->where('username', $candidate)->exists()) {
                return $candidate;
            }
        }

        return $base.'.'.bin2hex(random_bytes(3));
    }

    public function base(string $name): string
    {
        $name = trim(preg_replace('/\s+/u', ' ', $name) ?? '');
        // Strip Arabic diacritics (tashkeel)
        $name = preg_replace('/[\x{064B}-\x{065F}\x{0670}]/u', '', $name) ?? $name;

        $compound = ['عبد الله' => 'عبدالله', 'عبد الرحمن' => 'عبدالرحمن'];
        $name = strtr($name, $compound);

        $parts = array_values(array_filter(explode(' ', $name), fn ($p) => $p !== ''));
        if ($parts === []) {
            return 'fajr';
        }

        $first = $this->latin($parts[0]);
        $initial = isset($parts[1]) ? substr($this->latin($parts[1]), 0, 1) : '';

        $first = substr($first, 0, 14);
        if (strlen($first) < 2) {
            $first = 'fajr';
        }

        return $initial !== '' ? $first.'.'.$initial : $first;
    }

    private function latin(string $word): string
    {
        if (isset(self::KNOWN[$word])) {
            return self::KNOWN[$word];
        }
        $out = '';
        $chars = mb_str_split($word);
        $last = count($chars) - 1;
        foreach ($chars as $idx => $ch) {
            if ($idx === $last && $ch === 'ي') {
                $out .= 'i'; // سامي → sami
            } elseif (isset(self::LETTERS[$ch])) {
                $out .= self::LETTERS[$ch];
            } elseif (preg_match('/[a-zA-Z0-9]/', $ch)) {
                $out .= strtolower($ch);
            }
        }
        // Collapse runs like "aa" → "a" for readability
        return preg_replace('/(.)\1+/', '$1', $out) ?? $out;
    }
}
