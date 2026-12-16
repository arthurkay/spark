import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/opencode_client.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/app_toast.dart';
import 'chat_provider.dart';

/// Undoes the turn that starts at [messageId]: hides it and everything after
/// it, and restores the files those turns changed. Reversible from
/// [UndoBanner] until the next message is sent.
Future<void> undoFromMessage(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  required String messageId,
}) async {
  final error = await ref
      .read(chatControllerProvider(sessionId))
      .undoFrom(messageId);
  if (!context.mounted) return;
  if (error != null) {
    showAppToast(context, title: 'Could not undo', description: error);
  } else {
    Haptics.commit();
  }
}

/// Opens a copy of [sessionId] as a new session: the history before
/// [beforeMessageId], or all of it. [draft] goes into the new session's
/// composer, so a message can be edited and sent again on the copy.
Future<void> forkSession(
  BuildContext context,
  WidgetRef ref, {
  required String sessionId,
  String? beforeMessageId,
  String? draft,
}) async {
  try {
    final forked = await ref
        .read(chatControllerProvider(sessionId))
        .fork(before: beforeMessageId);
    if (draft != null && draft.trim().isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(chatDraftKey(forked.id), draft);
    }
    if (!context.mounted) return;
    Haptics.commit();
    context.push('/session/${forked.id}');
  } on OpencodeApiException catch (e) {
    if (!context.mounted) return;
    showAppToast(context, title: 'Could not fork', description: e.message);
  }
}

/// The key a chat's unsent composer text is saved under.
String chatDraftKey(String sessionId) => 'draft_$sessionId';

/// Shown above the composer while an undo is staged: how much was undone,
/// with Redo to bring it back and Discard to delete it for good.
class UndoBanner extends ConsumerStatefulWidget {
  const UndoBanner({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<UndoBanner> createState() => _UndoBannerState();
}

class _UndoBannerState extends ConsumerState<UndoBanner> {
  bool _busy = false;

  Future<void> _run(
    Future<String?> Function(ChatController controller) action,
    String failure,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await action(
      ref.read(chatControllerProvider(widget.sessionId)),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      showAppToast(context, title: failure, description: error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = ref.watch(chatUndoneCountProvider(widget.sessionId));
    if (count == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.muted,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(LucideIcons.undo2, size: 16),
            const Gap(10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    count == 1 ? '1 message undone' : '$count messages undone',
                  ).small.semiBold,
                  const Text(
                    'Sending a new message makes this permanent',
                  ).xSmall.muted,
                ],
              ),
            ),
            GhostButton(
              size: ButtonSize.small,
              onPressed: _busy
                  ? null
                  : () => _run((c) => c.discardUndone(), 'Could not discard'),
              child: const Text('Discard'),
            ),
            OutlineButton(
              size: ButtonSize.small,
              onPressed: _busy
                  ? null
                  : () => _run((c) => c.redo(), 'Could not redo'),
              child: const Text('Redo'),
            ),
          ],
        ),
      ),
    );
  }
}
