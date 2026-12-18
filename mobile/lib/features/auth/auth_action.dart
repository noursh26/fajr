import 'package:flutter/widgets.dart';

import '../../design/tokens.dart';

/// Each entry action travels to the matching button on the first form.
enum AuthAction {
  register,
  login;

  Widget transition(BuildContext context, Widget button) {
    if (Motion.reduced(context)) return button;
    return Hero(
      tag: this,
      flightShuttleBuilder: _transition,
      child: button,
    );
  }

  static Widget _transition(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext from,
    BuildContext to,
  ) {
    // The route animation runs backwards on pop. Blend the two labels in
    // mid-flight so neither the text nor the button style changes on takeoff.
    final push = direction == HeroFlightDirection.push;
    final form = animation.drive(CurveTween(curve: const Interval(.24, .76, curve: Curves.easeInOut)));
    final source = (from.widget as Hero).child;
    final target = (to.widget as Hero).child;
    return IgnorePointer(
      child: DefaultTextStyle(
        style: DefaultTextStyle.of(from).style,
        child: Stack(fit: StackFit.expand, children: [
          FadeTransition(opacity: ReverseAnimation(form), child: push ? source : target),
          FadeTransition(opacity: form, child: push ? target : source),
        ]),
      ),
    );
  }
}
