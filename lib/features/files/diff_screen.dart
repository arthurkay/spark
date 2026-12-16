import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/file_node.dart';
import '../../shared/widgets/code_highlight_view.dart';
import '../../app/app_colors.dart';
import '../../app/motion.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/empty_state.dart';

final _diffProvider = FutureProvider.family<List<FileDiff>, String>((
  ref,
  sessionId,
) async {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) return [];
  final first = await client.userMessageIds(sessionId);
  if (first.isEmpty) return [];
  final last = await client.userMessageIds(sessionId, newestFirst: true);
  return client.sessionDiff(
    sessionId,
    from: first.first,
    to: last.isEmpty || last.first == first.first ? null : last.first,
  );
});

class DiffScreen extends ConsumerWidget {
  const DiffScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final diffAsync = ref.watch(_diffProvider(sessionId));
    return Scaffold(
      headers: [
        AppBar(
          leading: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.arrowLeft),
              onPressed: () => context.pop(),
            ),
          ],
          title: const Text('Changes'),
          trailing: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.refreshCw),
              onPressed: () => ref.invalidate(_diffProvider(sessionId)),
            ),
          ],
        ),
      ],
      child: diffAsync.when(
        loading: () => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const Gap(16),
              const Text('Comparing files...').small.muted,
            ],
          ),
        ),
        error: (e, _) => EmptyState(
          icon: LucideIcons.triangleAlert,
          title: 'Could not load changes',
          message: e is OpencodeApiException ? e.message : '$e',
          actionLabel: 'Retry',
          onAction: () => ref.invalidate(_diffProvider(sessionId)),
        ),
        data: (diffs) {
          if (diffs.isEmpty) {
            return const EmptyState(
              icon: LucideIcons.gitCompare,
              title: 'No changes yet',
              message:
                  'Changes appear here once the session edits files in its '
                  'project.',
            );
          }
          final totalAdd = diffs.fold(0, (s, d) => s + d.additions);
          final totalDel = diffs.fold(0, (s, d) => s + d.deletions);
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            itemCount: diffs.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Row(
                    children: [
                      Text(
                        '${diffs.length} file${diffs.length == 1 ? '' : 's'} changed',
                      ).semiBold.small,
                      const Spacer(),
                      _DiffCounts(additions: totalAdd, deletions: totalDel),
                    ],
                  ),
                );
              }
              final diff = diffs[index - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _FileDiffCard(
                  key: ValueKey(diff.file),
                  diff: diff,
                  initiallyExpanded: diffs.length <= 3,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _DiffCounts extends StatelessWidget {
  const _DiffCounts({required this.additions, required this.deletions});

  final int additions;
  final int deletions;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '+$additions',
          style: const TextStyle(
            color: AppColors.success,
            fontWeight: FontWeight.w600,
          ),
        ).xSmall,
        const Gap(8),
        Text(
          '-$deletions',
          style: const TextStyle(
            color: AppColors.danger,
            fontWeight: FontWeight.w600,
          ),
        ).xSmall,
      ],
    );
  }
}

class _FileDiffCard extends StatefulWidget {
  const _FileDiffCard({
    super.key,
    required this.diff,
    required this.initiallyExpanded,
  });

  final FileDiff diff;
  final bool initiallyExpanded;

  @override
  State<_FileDiffCard> createState() => _FileDiffCardState();
}

class _FileDiffCardState extends State<_FileDiffCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final diff = widget.diff;
    final slash = diff.file.lastIndexOf('/');
    final name = slash < 0 ? diff.file : diff.file.substring(slash + 1);
    final folder = slash < 0 ? null : diff.file.substring(0, slash);
    final patch = diff.displayPatch;
    return Container(
      decoration: BoxDecoration(
        color: scheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              Haptics.selection();
              setState(() => _expanded = !_expanded);
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.fileDiff,
                    size: 16,
                    color: scheme.mutedForeground,
                  ),
                  const Gap(10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ).small.semiBold,
                        if (folder != null)
                          Text(
                            folder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ).xSmall.muted,
                      ],
                    ),
                  ),
                  const Gap(10),
                  _DiffCounts(
                    additions: diff.additions,
                    deletions: diff.deletions,
                  ),
                  const Gap(8),
                  AnimatedRotation(
                    turns: _expanded ? 0.25 : 0,
                    duration: Motion.base,
                    curve: Motion.standard,
                    child: Icon(
                      LucideIcons.chevronRight,
                      size: 14,
                      color: scheme.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.base,
            curve: Motion.inOut,
            alignment: Alignment.topCenter,
            child: !_expanded
                ? const SizedBox(width: double.infinity)
                : patch.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: const Text('No textual changes to show').muted.small,
                  )
                : CodeHighlightView(
                    code: patch,
                    language: 'diff',
                    fontSize: 12,
                    constraints: const BoxConstraints(maxHeight: 420),
                  ),
          ),
        ],
      ),
    );
  }
}
