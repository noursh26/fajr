import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'tokens.dart';

enum FajrButtonStyle { filled, tinted, plain, destructive }

/// Full-pill button. 56pt tall (primary) / 44pt (compact). Morphs into a spinner
/// while [loading] and into a check mark when [success] — confirmation in place.
class FajrButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final FajrButtonStyle style;
  final bool loading;
  final bool success;
  final bool compact;
  final bool expand;

  const FajrButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.style = FajrButtonStyle.filled,
    this.loading = false,
    this.success = false,
    this.compact = false,
    this.expand = true,
  });

  const FajrButton.tinted({super.key, required this.label, this.onPressed, this.icon, this.loading = false, this.success = false, this.compact = false, this.expand = true})
      : style = FajrButtonStyle.tinted;

  const FajrButton.plain({super.key, required this.label, this.onPressed, this.icon, this.loading = false, this.success = false, this.compact = true, this.expand = false})
      : style = FajrButtonStyle.plain;

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final (bg, fg) = switch (style) {
      FajrButtonStyle.filled => (success ? p.success : p.accent, success ? Theme.of(context).colorScheme.onSecondary : p.onAccent),
      FajrButtonStyle.tinted => (success ? p.successSoft : p.accentSoft, success ? p.success : p.accentText),
      FajrButtonStyle.plain => (Colors.transparent, p.accentText),
      FajrButtonStyle.destructive => (p.dangerSoft, p.danger),
    };
    final height = compact ? 48.0 : 56.0;
    final busy = loading || success;
    // Disabled: the same colours, mixed with the page instead of faded, so the button stays
    // solid (opaque) over photos and stays readable.
    final disabled = onPressed == null && !busy;
    final plain = style == FajrButtonStyle.plain;
    final solidBg = plain
        ? bg
        : Color.alphaBlend(disabled ? bg.withValues(alpha: bg.a * 0.5) : bg, p.surface);
    final solidFg = disabled && !plain ? Color.alphaBlend(fg.withValues(alpha: 0.6), solidBg) : fg;

    Widget content;
    if (loading) {
      content = SizedBox(
        key: const ValueKey('loading'),
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.6, color: fg, strokeCap: StrokeCap.round),
      );
    } else if (success) {
      content = Icon(Icons.check_rounded, key: const ValueKey('ok'), color: fg, size: 26);
    } else {
      content = Row(
        key: ValueKey(label),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, color: solidFg, size: compact ? 20 : 22), const SizedBox(width: 8)],
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: 'NotoSansArabic', fontFamilyFallback: const ['Roboto'], fontSize: compact ? 15 : 17, fontWeight: FontWeight.w700, color: solidFg, height: 1.2),
            ),
          ),
        ],
      );
    }

    return Pressable(
      onTap: busy ? null : onPressed,
      semanticLabel: loading ? '$label، جارٍ التنفيذ' : success ? '$label، تمّ' : label,
      haptic: style != FajrButtonStyle.plain,
      dimWhenDisabled: style == FajrButtonStyle.plain,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.enter,
        constraints: BoxConstraints(minHeight: height),
        width: expand ? double.infinity : null,
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 22, vertical: 8),
        decoration: ShapeDecoration(color: solidBg, shape: const StadiumBorder()),
        alignment: Alignment.center,
        child: SwapTransition(child: content),
      ),
    );
  }
}

/// Round icon button (44pt hit target) for toolbars.
class FajrIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final String semanticLabel;
  final bool filled;

  const FajrIconButton({super.key, required this.icon, required this.onPressed, required this.semanticLabel, this.filled = true});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Pressable(
      onTap: onPressed,
      semanticLabel: semanticLabel,
      pressedScale: 0.9,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(color: filled ? p.surfaceRaised : Colors.transparent, shape: BoxShape.circle),
        child: Icon(icon, size: 22, color: p.label),
      ),
    );
  }
}

/// Solid surface card with continuous corners and a soft tinted shadow (light mode only).
class FajrCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;
  final double radius;
  final Gradient? gradient;

  const FajrCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Gap.lg - 4),
    this.color,
    this.onTap,
    this.radius = Radii.card,
    this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final card = DecoratedBox(
      decoration: ShapeDecoration(
        color: gradient == null ? (color ?? p.surface) : null,
        gradient: gradient,
        shape: continuous(radius, side: BorderSide(color: p.separator, width: 0.6)),
        shadows: isLight ? [BoxShadow(color: p.shadow, blurRadius: 24, offset: const Offset(0, 8), spreadRadius: -8)] : null,
      ),
      child: Padding(padding: padding, child: child),
    );
    if (onTap == null) return card;
    return Pressable(onTap: onTap, pressedScale: 0.98, child: card);
  }
}

/// Inset grouped list section (like iOS Settings). Rows are separated by hairlines.
class GroupedSection extends StatelessWidget {
  final String? header;
  final String? footer;
  final List<Widget> children;

  const GroupedSection({super.key, this.header, this.footer, required this.children});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i < children.length - 1) {
        rows.add(Padding(padding: const EdgeInsetsDirectional.only(start: 60), child: Divider(height: 0.6, color: p.separator)));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(Gap.md, 0, Gap.md, Gap.xs),
            child: Text(header!, style: Theme.of(context).textTheme.labelMedium),
          ),
        ClipPath(
          clipper: ShapeBorderClipper(shape: continuous(Radii.tile)),
          child: ColoredBox(color: p.surface, child: Column(children: rows)),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(Gap.md, Gap.xs, Gap.md, 0),
            child: Text(footer!, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// One row in a [GroupedSection]: coloured icon tile, title, optional subtitle and trailing.
class GroupedRow extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool destructive;
  final bool showChevron;

  const GroupedRow({
    super.key,
    required this.icon,
    required this.title,
    this.iconColor,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.destructive = false,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final tint = destructive ? p.danger : (iconColor ?? p.accentText);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: ShapeDecoration(color: tint.withValues(alpha: 0.16), shape: continuous(10)),
              child: Icon(icon, size: 19, color: tint),
            ),
            const SizedBox(width: Gap.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: destructive ? p.danger : p.label, height: 1.35)),
                  if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            if (trailing != null) trailing!,
            if (onTap != null && showChevron && trailing == null)
              Icon(Icons.chevron_right_rounded, color: p.secondaryLabel, size: 22),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Pressable(onTap: onTap, pressedScale: 0.985, child: row);
  }
}

/// Rounded filled text field with a floating label above it.
class FajrTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? error;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final bool autofocus;
  final IconData? icon;
  final TextDirection? textDirection;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;

  const FajrTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.error,
    this.keyboardType,
    this.onChanged,
    this.autofocus = false,
    this.icon,
    this.textDirection,
    this.inputFormatters,
    this.textInputAction,
    this.onSubmitted,
    this.autofillHints,
  });

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final hasError = error != null && error!.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: Gap.xs, bottom: Gap.xs),
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        ),
        AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          decoration: ShapeDecoration(
            // White field with a hairline edge: visible both on the page and inside cards/sheets.
            color: p.surface,
            shape: continuous(Radii.field, side: BorderSide(color: hasError ? p.danger : p.separator, width: hasError ? 1.5 : 1)),
          ),
          child: Semantics(
            label: label,
            child: TextField(
            controller: controller,
            autofocus: autofocus,
            keyboardType: keyboardType,
            onChanged: onChanged,
            textDirection: textDirection,
            inputFormatters: inputFormatters,
            textInputAction: textInputAction,
            onSubmitted: onSubmitted,
            autofillHints: autofillHints,
            style: TextStyle(fontSize: 17, color: p.label, fontFamily: 'NotoSansArabic'),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: p.secondaryLabel, fontSize: 17),
              prefixIcon: icon == null ? null : Icon(icon, color: p.secondaryLabel, size: 22),
              border: InputBorder.none,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(Radii.field),
                borderSide: BorderSide(color: hasError ? p.danger : p.accentText, width: 1.8),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: 16),
            ),
          ),
          ),
        ),
        AnimatedSize(
          duration: Motion.of(context, Motion.fast),
          curve: Motion.enter,
          child: hasError
              ? Padding(
                  padding: const EdgeInsetsDirectional.only(start: Gap.xs, top: Gap.xs),
                  child: Row(children: [
                    Icon(Icons.error_rounded, size: 16, color: p.danger),
                    const SizedBox(width: 6),
                    Expanded(child: Semantics(liveRegion: true, child: Text(error!, style: TextStyle(fontSize: 13, color: p.danger, fontWeight: FontWeight.w700)))),
                  ]),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

/// Small rounded status label; meaning is carried by text + icon, never colour alone.
class StatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;

  const StatusPill({super.key, required this.label, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(color: color.withValues(alpha: 0.16), shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
          Flexible(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color, height: 1.35))),
        ],
      ),
    );
  }
}

/// Sliding pill segmented control.
class FajrSegmented<T> extends StatelessWidget {
  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;

  const FajrSegmented({super.key, required this.segments, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    final index = segments.indexWhere((s) => s.$1 == value);
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      decoration: ShapeDecoration(color: p.surfaceRaised, shape: const StadiumBorder()),
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth / segments.length;
        final rtl = Directionality.of(context) == TextDirection.rtl;
        return Stack(
          children: [
            AnimatedPositioned(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.move,
              top: 0,
              bottom: 0,
              left: rtl ? null : w * index,
              right: rtl ? w * index : null,
              width: w,
              child: Container(decoration: ShapeDecoration(color: p.surface, shape: const StadiumBorder(), shadows: [BoxShadow(color: p.shadow, blurRadius: 8, offset: const Offset(0, 2))])),
            ),
            Row(
              children: [
                for (final s in segments)
                  Expanded(
                    child: Semantics(
                      selected: s.$1 == value,
                      button: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (s.$1 != value) {
                            HapticFeedback.selectionClick();
                            onChanged(s.$1);
                          }
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: Motion.of(context, Motion.fast),
                            style: TextStyle(
                              fontFamily: 'NotoSansArabic', fontFamilyFallback: const ['Roboto'],
                              fontSize: 14,
                              fontWeight: s.$1 == value ? FontWeight.w700 : FontWeight.w400,
                              color: s.$1 == value ? p.accentText : p.secondaryLabel,
                            ),
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(s.$2, maxLines: 1)),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      }),
    );
  }
}

/// A selectable rounded tile (age group, mosque, category) with an animated check.
class SelectTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final String? emoji;
  final bool selected;
  final VoidCallback onTap;

  const SelectTile({super.key, required this.title, this.subtitle, this.icon, this.emoji, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Semantics(
      selected: selected,
      child: Pressable(
        onTap: onTap,
        pressedScale: 0.98,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.medium),
          curve: Motion.enter,
          padding: const EdgeInsets.all(Gap.md),
          decoration: ShapeDecoration(
            color: selected ? p.accentSoft : p.surface,
            shape: continuous(Radii.tile, side: BorderSide(color: selected ? p.accent : p.separator, width: selected ? 2 : 1)),
          ),
          child: Row(
            children: [
              if (emoji != null)
                Text(emoji!, style: const TextStyle(fontSize: 28))
              else if (icon != null)
                Icon(icon, color: selected ? p.accentText : p.secondaryLabel, size: 26),
              const SizedBox(width: Gap.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleMedium),
                    if (subtitle != null) Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              AnimatedScale(
                scale: selected ? 1 : 0,
                duration: Motion.of(context, Motion.medium),
                curve: Curves.easeOutBack,
                child: Icon(Icons.check_circle_rounded, color: p.accentText, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Section title used in scrolling pages.
class SectionTitle extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const SectionTitle(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.sm),
      child: Row(children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.headlineSmall)),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

/// Friendly empty / error state that always offers the next action.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) {
    final p = FajrPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(Gap.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopIn(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: p.accentSoft, shape: BoxShape.circle),
              child: Icon(icon, size: 34, color: p.accentText),
            ),
          ),
          const SizedBox(height: Gap.md),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Gap.xs),
          Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          if (actionLabel != null) ...[
            const SizedBox(height: Gap.lg),
            FajrButton.tinted(label: actionLabel!, onPressed: onAction, compact: true, expand: false),
          ],
        ],
      ),
    );
  }
}

/// Bottom sheet with a grabber and continuous top corners; content scrolls if tall.
Future<T?> showFajrSheet<T>(BuildContext context, {required WidgetBuilder builder, bool expand = false}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: AnimationStyle(duration: Motion.of(context, const Duration(milliseconds: 420)), curve: Motion.drawer),
    builder: (ctx) {
      final p = FajrPalette.of(ctx);
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * (expand ? 0.92 : 0.86)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Container(width: 40, height: 5, decoration: ShapeDecoration(color: p.tertiaryLabel, shape: const StadiumBorder())),
              Flexible(child: builder(ctx)),
            ],
          ),
        ),
      );
    },
  );
}

/// In-place toast that slides down from the top edge (used when there is no on-screen origin).
void showFajrToast(BuildContext context, String message, {IconData icon = Icons.check_circle_rounded, bool error = false}) {
  final p = FajrPalette.of(context);
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: error ? p.danger : p.label,
        content: Row(children: [
          Icon(icon, color: p.background, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ]),
        duration: const Duration(seconds: 3),
      ),
    );
}

/// Keep usable results on screen and make a failed refresh visible.
class RefreshNotice extends StatelessWidget {
  final VoidCallback retry;
  const RefreshNotice({super.key, required this.retry});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: Gap.sm),
      child: Row(children: [
        Icon(Icons.cloud_off_rounded, size: 20, color: FajrPalette.of(context).secondaryLabel),
        const SizedBox(width: Gap.xs),
        Expanded(child: Text('نعرض آخر بيانات متاحة', style: Theme.of(context).textTheme.bodyMedium)),
        TextButton(onPressed: retry, child: const Text('تحديث')),
      ]),
    ),
  );
}
