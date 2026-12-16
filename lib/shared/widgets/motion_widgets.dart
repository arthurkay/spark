import 'package:flutter/widgets.dart';

import '../../app/motion.dart';

class EntranceGroup {
  DateTime? _startedAt;

  static const _window = Duration(milliseconds: 400);

  bool shouldAnimate(int index) {
    if (index >= Motion.staggerCap) return false;
    final now = DateTime.now();
    final started = _startedAt ??= now;
    return now.difference(started) < _window;
  }

  void reset() => _startedAt = null;
}

class EntranceItem extends StatefulWidget {
  const EntranceItem({
    super.key,
    required this.group,
    required this.index,
    required this.child,
    this.rise = 8,
  });

  final EntranceGroup group;
  final int index;
  final Widget child;
  final double rise;

  @override
  State<EntranceItem> createState() => _EntranceItemState();
}

class _EntranceItemState extends State<EntranceItem>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _curve;

  @override
  void initState() {
    super.initState();
    if (!widget.group.shouldAnimate(widget.index)) return;
    final delay = Motion.stagger * widget.index;
    final total = delay + Motion.entry;
    final controller = AnimationController(vsync: this, duration: total);
    _controller = controller;
    _curve = CurvedAnimation(
      parent: controller,
      curve: Interval(
        delay.inMicroseconds / total.inMicroseconds,
        1,
        curve: Motion.settle,
      ),
    );
    controller.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null) return widget.child;
    final rise = Motion.reduced(context) ? 0.0 : widget.rise;
    return AnimatedBuilder(
      animation: curve,
      child: widget.child,
      builder: (context, child) {
        final t = curve.value;
        if (t >= 1) return child!;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, rise * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

class ArrivalFade extends StatefulWidget {
  const ArrivalFade({
    super.key,
    required this.animate,
    required this.child,
    this.onStarted,
    this.rise = 6,
  });

  final bool animate;
  final Widget child;
  final VoidCallback? onStarted;
  final double rise;

  @override
  State<ArrivalFade> createState() => _ArrivalFadeState();
}

class _ArrivalFadeState extends State<ArrivalFade>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _curve;

  @override
  void initState() {
    super.initState();
    if (!widget.animate) return;
    final controller = AnimationController(vsync: this, duration: Motion.entry);
    _controller = controller;
    _curve = CurvedAnimation(parent: controller, curve: Motion.settle);
    widget.onStarted?.call();
    controller.forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null) return widget.child;
    final rise = Motion.reduced(context) ? 0.0 : widget.rise;
    return AnimatedBuilder(
      animation: curve,
      child: widget.child,
      builder: (context, child) {
        final t = curve.value;
        if (t >= 1) return child!;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, rise * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

class AttentionPulse extends StatefulWidget {
  const AttentionPulse({super.key, required this.child, this.token});

  final Widget child;
  final Object? token;

  @override
  State<AttentionPulse> createState() => _AttentionPulseState();
}

class _AttentionPulseState extends State<AttentionPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Motion.pulse,
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void didUpdateWidget(AttentionPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return widget.child;
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = _controller.value;
        if (t <= 0 || t >= 1) return child!;
        final wave = t < 0.5 ? t * 2 : 2 - t * 2;
        final eased = Motion.inOut.transform(wave);
        return Transform.scale(scale: 1 + 0.02 * eased, child: child);
      },
    );
  }
}

class PressLift extends StatefulWidget {
  const PressLift({super.key, required this.child});

  final Widget child;

  @override
  State<PressLift> createState() => _PressLiftState();
}

class _PressLiftState extends State<PressLift> {
  bool _pressed = false;

  void _set(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _pressed && !Motion.reduced(context) ? 1.015 : 1,
        duration: Motion.instant,
        curve: Motion.standard,
        child: widget.child,
      ),
    );
  }
}

class RiseSwitcher extends StatelessWidget {
  const RiseSwitcher({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.reduced(context);
    return AnimatedSwitcher(
      duration: Motion.base,
      reverseDuration: Motion.baseExit,
      switchInCurve: Motion.settle,
      switchOutCurve: Motion.lift,
      transitionBuilder: (child, animation) {
        final fade = FadeTransition(opacity: animation, child: child);
        if (reduced) return fade;
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.6),
            end: Offset.zero,
          ).animate(animation),
          child: fade,
        );
      },
      child: child,
    );
  }
}
