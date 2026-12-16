import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Hides shadcn's focus outline for the input fields below it.
///
/// `TextField` / `TextArea` draw their focus outline from the theme's `ring`
/// colour and pass their own `FocusOutlineTheme`, so a component theme can't
/// turn it off. Overriding `ring` here scopes the change to inputs; buttons
/// elsewhere keep their keyboard-focus ring.
class NoFocusRing extends StatelessWidget {
  const NoFocusRing({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        colorScheme: () =>
            theme.colorScheme.copyWith(ring: () => Colors.transparent),
      ),
      child: child,
    );
  }
}
