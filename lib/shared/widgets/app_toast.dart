import 'package:shadcn_flutter/shadcn_flutter.dart';
import '../../app/motion.dart';

void showAppToast(
  BuildContext context, {
  required String title,
  String? description,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  showToast(
    context: context,
    location: ToastLocation.bottomCenter,
    curve: Motion.settle,
    entryDuration: Motion.slow,
    builder: (context, overlay) {
      return SurfaceCard(
        child: Basic(
          title: Text(title),
          subtitle: description != null ? Text(description) : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (actionLabel != null && onAction != null)
                GhostButton(
                  size: ButtonSize.small,
                  onPressed: () {
                    overlay.close();
                    onAction();
                  },
                  child: Text(actionLabel),
                ),
              IconButton.ghost(
                icon: const Icon(LucideIcons.x),
                onPressed: overlay.close,
              ),
            ],
          ),
        ),
      );
    },
  );
}
