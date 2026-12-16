import 'package:shadcn_flutter/shadcn_flutter.dart';

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? 16 : 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 44 : 64,
                height: compact ? 44 : 64,
                decoration: BoxDecoration(
                  color: scheme.muted,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: compact ? 20 : 28,
                  color: scheme.mutedForeground,
                ),
              ),
              Gap(compact ? 10 : 16),
              Text(title, textAlign: TextAlign.center).semiBold,
              if (message != null) ...[
                const Gap(4),
                Text(message!, textAlign: TextAlign.center).muted.small,
              ],
              if (actionLabel != null && onAction != null) ...[
                Gap(compact ? 12 : 20),
                OutlineButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
