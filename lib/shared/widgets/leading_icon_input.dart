import 'package:shadcn_flutter/shadcn_flutter.dart';

/// A text input with an icon before it, for use instead of
/// `InputFeature.leading`.
///
/// shadcn's `TextField` paints its text unclipped (`Clip.none`) and relies on a
/// `Stack` that only clips on layout overflow, which scrolled text never
/// causes, so a long value slides over a leading icon. Here the icon sits
/// outside the field, the field is clipped to its own box, and the field's
/// usual background and border are drawn around both. Give [child] a
/// `TextField` with `decoration: const BoxDecoration()`.
class LeadingIconInput extends StatelessWidget {
  const LeadingIconInput({
    super.key,
    required this.icon,
    required this.child,
    this.iconSize = 16,
    this.showBorder = true,
  });

  final IconData icon;
  final double iconSize;
  final Widget child;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.input.scaleAlpha(0.3),
        borderRadius: BorderRadius.circular(theme.radiusMd),
        border: Border.all(
          color: showBorder ? theme.colorScheme.border : Colors.transparent,
          strokeAlign: BorderSide.strokeAlignCenter,
        ),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Icon(
              icon,
              size: iconSize,
              color: theme.colorScheme.mutedForeground,
            ),
          ),
          Expanded(child: ClipRect(child: child)),
        ],
      ),
    );
  }
}
