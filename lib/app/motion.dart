import 'package:shadcn_flutter/shadcn_flutter.dart';

///
/// Durations and curves live here so motion reads as one system instead of a
/// per-widget guess. Prefer these over inline `Duration(milliseconds: ...)` /
/// `Curves.*` literals.
abstract final class Motion {
  static const instant = Duration(milliseconds: 90);

  static const fast = Duration(milliseconds: 150);

  static const base = Duration(milliseconds: 240);

  static const slow = Duration(milliseconds: 340);

  static const baseExit = Duration(milliseconds: 180);
  static const slowExit = Duration(milliseconds: 255);

  static const entry = Duration(milliseconds: 260);

  static const stagger = Duration(milliseconds: 20);

  static const staggerCap = 8;

  static const pulse = Duration(milliseconds: 520);

  static const ambient = Duration(milliseconds: 1200);

  static const shimmer = Duration(milliseconds: 1500);

  static const intro = Duration(milliseconds: 600);

  static const feedbackHold = Duration(seconds: 2);

  static const settle = Curves.easeOutCubic;

  static const lift = Curves.easeInCubic;

  static const standard = Curves.easeOutCubic;

  static const inOut = Curves.easeInOutCubic;

  static const spring = SpringDescription(mass: 1, stiffness: 380, damping: 39);

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}
