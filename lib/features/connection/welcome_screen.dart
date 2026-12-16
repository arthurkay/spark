import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../local_server/local_server_provider.dart';
import '../../app/motion.dart';

class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: Motion.intro,
  );
  late final _logoScale = Tween<double>(
    begin: 0.8,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _controller, curve: Motion.settle));
  late final _logoFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.6, curve: Motion.settle),
  );
  late final _textFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.2, 0.8, curve: Motion.settle),
  );
  late final _buttonFade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.4, 1.0, curve: Motion.settle),
  );

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Spacer(flex: 3),
                FadeTransition(
                  opacity: _logoFade,
                  child: ScaleTransition(
                    scale: _logoScale,
                    child: SvgPicture.asset(
                      'assets/logo/spark.svg',
                      width: 96,
                      height: 96,
                      colorFilter: ColorFilter.mode(
                        Theme.of(context).colorScheme.foreground,
                        BlendMode.srcIn,
                      ),
                    ),
                  ),
                ),
                const Gap(24),
                FadeTransition(
                  opacity: _textFade,
                  child: const Text(
                    'Spark',
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                  ),
                ),
                const Gap(8),
                FadeTransition(
                  opacity: _textFade,
                  child: Text(
                    'Your AI coding companion',
                    style: TextStyle(
                      fontSize: 16,
                      color: Theme.of(context).colorScheme.mutedForeground,
                    ),
                  ),
                ),
                const Spacer(flex: 4),
                FadeTransition(
                  opacity: _buttonFade,
                  child: PrimaryButton(
                    onPressed: () {
                      context.push('/servers/add');
                    },
                    child: const Text('Get started'),
                  ),
                ),
                if (isDesktopPlatform) ...[
                  const Gap(12),
                  FadeTransition(
                    opacity: _buttonFade,
                    child: const _LocalServerHint(),
                  ),
                ],
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocalServerHint extends ConsumerWidget {
  const _LocalServerHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localServerProvider);
    final controller = ref.read(localServerProvider.notifier);
    final theme = Theme.of(context);

    return switch (state.status) {
      LocalServerStatus.locating => Text(
        'Looking for opencode…',
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
      LocalServerStatus.missing ||
      LocalServerStatus.idle when state.binaryPath == null => PrimaryButton(
        size: ButtonSize.small,
        onPressed: () => controller.install(),
        child: const Text('Install local server'),
      ),
      LocalServerStatus.installing => Text(
        'Installing opencode…',
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
      LocalServerStatus.starting => Text(
        'Starting local server…',
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
      LocalServerStatus.healthy => Text(
        'Local server running on ${state.port ?? ''}',
        style: TextStyle(
          fontSize: 13,
          color: theme.colorScheme.mutedForeground,
        ),
      ),
      LocalServerStatus.failed => Text(
        state.error ?? 'Local server failed to start',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: theme.colorScheme.destructive),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}
