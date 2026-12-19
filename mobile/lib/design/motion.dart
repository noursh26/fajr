import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// Press feedback: scales slightly instantly on touch-down, springs back on release.
/// Wraps the child in button semantics. The scale is skipped under reduced motion
/// (the opacity dip stays so feedback is never lost).
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool haptic;
  final String? semanticLabel;

  /// Fade when disabled. Off for controls that draw their own solid disabled look, so nothing
  /// behind them (a photo) shows through.
  final bool dimWhenDisabled;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.975,
    this.haptic = true,
    this.semanticLabel,
    this.dimWhenDisabled = true,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final reduced = Motion.reduced(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      onTap: widget.semanticLabel != null ? widget.onTap : null,
      onLongPress: widget.semanticLabel != null ? widget.onLongPress : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapCancel: () => _set(false),
        onLongPressEnd: (_) => _set(false),
        onTapUp: (_) => _set(false),
        onTap: enabled
            ? () {
                if (widget.haptic) HapticFeedback.selectionClick();
                widget.onTap?.call();
              }
            : null,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: enabled && _down && !reduced ? widget.pressedScale : 1,
          duration: Motion.of(context, _down ? const Duration(milliseconds: 80) : Motion.medium),
          curve: _down ? Motion.press : Motion.enter,
          child: AnimatedOpacity(
            opacity: !enabled ? (widget.dimWhenDisabled ? 0.45 : 1) : (_down ? 0.86 : 1),
            duration: Motion.of(context, Motion.fast),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Fade + 9pt rise on first build, staggered by [index]. Used for screen entrances
/// (always caused by a navigation the user made). Instant under reduced motion.
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final int index;
  final double offset;
  final Duration duration;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.offset = 9,
    this.duration = Motion.slow,
  });

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);
  late final Animation<double> _t = CurvedAnimation(parent: _c, curve: Motion.enter);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _started = true;
      _c.value = 1;
    } else if (!_started) {
      _started = true;
      final delay = Motion.stagger * math.min(widget.index, 5);
      Future<void>.delayed(delay, () {
        if (mounted && !_c.isCompleted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _t,
      builder: (context, child) => Opacity(
        opacity: _t.value,
        child: Transform.translate(offset: Offset(0, (1 - _t.value) * widget.offset), child: child),
      ),
      child: widget.child,
    );
  }
}

/// A number that rolls smoothly to its new value (points, streaks, counters).
class AnimatedNumber extends StatelessWidget {
  final int value;
  final TextStyle? style;
  final String prefix;
  final String suffix;
  final Duration duration;

  const AnimatedNumber({
    super.key,
    required this.value,
    this.style,
    this.prefix = '',
    this.suffix = '',
    this.duration = const Duration(milliseconds: 900),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      // Counts up from zero when first shown, then rolls between values.
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: Motion.of(context, duration),
      curve: Motion.enter,
      builder: (context, v, _) => Text(
        '$prefix${v.round()}$suffix',
        style: style,
        textDirection: TextDirection.ltr,
      ),
    );
  }
}

/// Horizontal error shake. Change [trigger] (e.g. increment an int) to replay it.
class Shake extends StatefulWidget {
  final Widget child;
  final int trigger;

  const Shake({super.key, required this.child, required this.trigger});

  @override
  State<Shake> createState() => _ShakeState();
}

class _ShakeState extends State<Shake> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420));

  @override
  void didUpdateWidget(covariant Shake old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger && !Motion.reduced(context)) {
      HapticFeedback.heavyImpact();
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        final dx = math.sin(t * math.pi * 5) * 10 * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}

/// Scale-in with a soft overshoot; used for success marks and badges.
class PopIn extends StatelessWidget {
  final Widget child;
  final Duration delay;

  const PopIn({super.key, required this.child, this.delay = Duration.zero});

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: reduced ? 1 : 0, end: 1),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 520) + delay,
      curve: Interval(
        delay.inMilliseconds / (520 + delay.inMilliseconds),
        1,
        curve: Curves.elasticOut,
      ),
      builder: (context, v, child) => Transform.scale(scale: 0.6 + 0.4 * v, child: Opacity(opacity: v.clamp(0, 1), child: child)),
      child: child,
    );
  }
}

/// Cross-fades + slightly scales between children keyed by value (text swaps, icon swaps).
class SwapTransition extends StatelessWidget {
  final Widget child;
  final Duration duration;

  const SwapTransition({super.key, required this.child, this.duration = const Duration(milliseconds: 240)});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.of(context, duration),
      switchInCurve: Motion.enter,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(anim), child: child),
      ),
      child: child,
    );
  }
}
