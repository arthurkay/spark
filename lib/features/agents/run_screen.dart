import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../app/app_colors.dart';
import '../../app/motion.dart';
import '../../core/api/opencode_client.dart';
import '../../core/api/permission_provider.dart';
import '../../core/api/providers.dart';
import '../../core/api/sse_client.dart';
import '../../shared/debouncer.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/app_toast.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/markdown_view.dart';
import '../permissions/permission_banner.dart';
import '../sessions/sessions_screen.dart' show sessionTimeAgo;
import 'agents_provider.dart';
import 'run_report_pdf.dart';

const _refreshEvents = {
  'experimental.job.updated',
  'session.created',
  'session.deleted',
  'session.execution.started',
  'session.execution.succeeded',
  'session.execution.failed',
  'session.execution.interrupted',
  'server.reconnected',
};

class RunScreen extends ConsumerStatefulWidget {
  const RunScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  ConsumerState<RunScreen> createState() => _RunScreenState();
}

class _RunScreenState extends ConsumerState<RunScreen> {
  static const _pollInterval = Duration(seconds: 10);

  final _debouncer = Debouncer(delay: const Duration(milliseconds: 400));
  Timer? _poll;
  bool _stopping = false;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<AsyncValue<OpencodeEvent>>(eventStreamProvider, (_, next) {
      final event = next.value;
      if (event == null || !_refreshEvents.contains(event.type)) return;
      _debouncer.run(_refresh);
    });
    _poll = Timer.periodic(_pollInterval, (_) {
      final overview = ref.read(runOverviewProvider(widget.sessionId)).value;
      if (overview == null || overview.active) _refresh();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _debouncer.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(runOverviewProvider(widget.sessionId));
  }

  Future<void> _stop(RunOverview overview) async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    Haptics.commit();
    setState(() => _stopping = true);
    try {
      for (final task in overview.tasks) {
        if (task.isRunning && task.jobId != null) {
          await client.cancelJob(task.jobId!);
        }
      }
      await client.interrupt(widget.sessionId);
      if (!mounted) return;
      showAppToast(context, title: 'Run stopped');
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        title: 'Could not stop the run',
        description: e.message,
      );
    } finally {
      if (mounted) setState(() => _stopping = false);
      _refresh();
    }
  }

  Future<void> _exportPdf(RunOverview overview) async {
    if (_exporting) return;
    Haptics.selection();
    setState(() => _exporting = true);
    try {
      String? prompt;
      try {
        prompt = await ref
            .read(opencodeClientProvider)
            ?.firstUserText(widget.sessionId);
      } on OpencodeApiException {
        prompt = null;
      }
      final now = DateTime.now();
      final bytes = await buildRunReportPdf(
        overview: overview,
        generatedAt: now,
        prompt: prompt,
      );
      await Printing.sharePdf(
        bytes: bytes,
        filename: runReportFileName(overview, now),
      );
    } catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        title: 'Could not export the report',
        description: '$e',
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _cancelTask(RunTask task) async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    Haptics.selection();
    try {
      if (task.jobId != null) {
        await client.cancelJob(task.jobId!);
      } else if (task.sessionId != null) {
        await client.interrupt(task.sessionId!);
      }
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
      showAppToast(
        context,
        title: 'Could not stop this part',
        description: e.message,
      );
    }
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(runOverviewProvider(widget.sessionId));
    final overview = async.value;
    final title = overview?.lead?.title?.trim();
    return Scaffold(
      headers: [
        AppBar(
          leading: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.arrowLeft),
              onPressed: () => context.pop(),
            ),
          ],
          title: const Text('Run'),
          subtitle: title == null || title.isEmpty
              ? null
              : Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ).muted.small,
          trailing: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.messagesSquare),
              onPressed: () => context.push('/session/${widget.sessionId}'),
            ),
          ],
        ),
      ],
      child: overview == null
          ? async.hasError
                ? EmptyState(
                    icon: LucideIcons.triangleAlert,
                    title: 'Could not load this run',
                    message: async.error is OpencodeApiException
                        ? (async.error as OpencodeApiException).message
                        : '${async.error}',
                    actionLabel: 'Retry',
                    onAction: _refresh,
                  )
                : const Center(child: CircularProgressIndicator())
          : RefreshTrigger(
              onRefresh: () async {
                _refresh();
                await Future<void>.delayed(Motion.slow);
              },
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  _StatusCard(
                    overview: overview,
                    stale: async.hasError,
                    stopping: _stopping,
                    onStop: () => _stop(overview),
                    sessionId: widget.sessionId,
                  ),
                  const Gap(12),
                  const PermissionBanner(),
                  const Gap(8),
                  Row(
                    children: [
                      const Text('Parts').semiBold,
                      const Spacer(),
                      if (overview.tasks.isNotEmpty)
                        Text(
                          '${overview.finished} of ${overview.tasks.length} '
                          'finished',
                        ).xSmall.muted,
                    ],
                  ),
                  const Gap(10),
                  if (overview.tasks.isEmpty)
                    Text(
                      overview.running
                          ? 'The lead is planning. Parts appear here as it '
                                'starts them.'
                          : 'This session did not start any parallel parts.',
                    ).small.muted
                  else
                    _TaskList(tasks: overview.tasks, onCancel: _cancelTask),
                  const Gap(24),
                  Row(
                    children: [
                      Expanded(child: const Text('Final report').semiBold),
                      if (!overview.active &&
                          (overview.report ?? '').isNotEmpty)
                        OutlineButton(
                          size: ButtonSize.small,
                          onPressed: _exporting
                              ? null
                              : () => _exportPdf(overview),
                          leading: const Icon(LucideIcons.fileDown, size: 14),
                          child: Text(
                            _exporting ? 'Exporting...' : 'Export PDF',
                          ),
                        ),
                    ],
                  ),
                  const Gap(10),
                  if (overview.active)
                    const Text(
                      'The report appears here once every part has finished.',
                    ).small.muted
                  else if ((overview.report ?? '').isEmpty)
                    const Text('The lead has not written a report.').small.muted
                  else
                    _ReportCard(report: overview.report!),
                ],
              ),
            ),
    );
  }
}

class _StatusCard extends ConsumerWidget {
  const _StatusCard({
    required this.overview,
    required this.stale,
    required this.stopping,
    required this.onStop,
    required this.sessionId,
  });

  final RunOverview overview;
  final bool stale;
  final bool stopping;
  final VoidCallback onStop;
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final ids = {
      sessionId,
      for (final t in overview.tasks)
        if (t.sessionId != null) t.sessionId!,
    };
    final waiting = ref.watch(
      pendingPermissionsProvider.select(
        (pending) =>
            pending.values.where((p) => ids.contains(p.sessionID)).length,
      ),
    );
    final total = overview.tasks.length;
    final (label, color, icon) = waiting > 0
        ? ('Waiting for approval', AppColors.warning, LucideIcons.shieldAlert)
        : overview.active
        ? ('Running', scheme.primary, LucideIcons.loader)
        : overview.failed > 0
        ? ('Finished with problems', AppColors.warning, LucideIcons.circleAlert)
        : ('Finished', AppColors.success, LucideIcons.circleCheck);
    final detail = waiting > 0
        ? '$waiting request${waiting == 1 ? '' : 's'} need an answer before '
              'the run can continue.'
        : overview.active
        ? total == 0
              ? 'Working on the server.'
              : '${overview.finished} of $total parts finished.'
        : total == 0
        ? 'Nothing is running.'
        : overview.failed > 0
        ? '${overview.failed} of $total parts failed or were stopped.'
        : 'All $total parts finished.';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const Gap(10),
              Expanded(child: Text(label).semiBold),
              if (overview.active)
                OutlineButton(
                  size: ButtonSize.small,
                  onPressed: stopping ? null : onStop,
                  child: Text(stopping ? 'Stopping...' : 'Stop'),
                ),
            ],
          ),
          const Gap(6),
          Text(detail).small.muted,
          if (total > 0) ...[
            const Gap(12),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 6,
                child: Stack(
                  children: [
                    Container(color: scheme.muted),
                    AnimatedFractionallySizedBox(
                      duration: Motion.base,
                      curve: Motion.standard,
                      widthFactor: overview.finished / total,
                      child: Container(color: color),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (stale) ...[
            const Gap(10),
            const Text(
              'Offline. Showing the last known state; the run continues on '
              'the server.',
            ).xSmall.muted,
          ],
        ],
      ),
    );
  }
}

class _TaskList extends StatelessWidget {
  const _TaskList({required this.tasks, required this.onCancel});

  final List<RunTask> tasks;
  final ValueChanged<RunTask> onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < tasks.length; i++) ...[
            if (i > 0) Container(height: 1, color: scheme.border),
            _TaskRow(task: tasks[i], onCancel: () => onCancel(tasks[i])),
          ],
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task, required this.onCancel});

  final RunTask task;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusLabel = runTaskStatusLabel(task.status);
    final color = switch (task.status) {
      'running' => scheme.primary,
      'completed' => AppColors.success,
      'cancelled' => scheme.mutedForeground,
      _ => AppColors.danger,
    };
    final meta = [
      statusLabel,
      if (task.kind == 'shell') 'command' else ?task.agent,
      if (task.started != null) sessionTimeAgo(task.started),
    ].where((s) => s.isNotEmpty).join(' · ');
    final open = task.sessionId;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: open == null
          ? null
          : () {
              Haptics.selection();
              context.push('/session/$open');
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: task.isRunning
                  ? const RepaintBoundary(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      task.isDone
                          ? LucideIcons.circleCheck
                          : task.status == 'cancelled'
                          ? LucideIcons.circleSlash
                          : LucideIcons.circleX,
                      size: 18,
                      color: color,
                    ),
            ),
            const Gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ).small.semiBold,
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ).xSmall.muted,
                ],
              ),
            ),
            if (task.isRunning)
              IconButton.ghost(
                size: ButtonSize.small,
                icon: const Icon(LucideIcons.square, size: 14),
                onPressed: onCancel,
              )
            else if (open != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  LucideIcons.chevronRight,
                  size: 14,
                  color: scheme.mutedForeground,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final String report;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.border),
      ),
      child: MarkdownView(data: report),
    );
  }
}
