import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../app/app_colors.dart';
import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/message_id.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/path_utils.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/no_focus_ring.dart';
import '../sessions/sessions_provider.dart';
import 'agent_definition.dart';
import 'agents_provider.dart';

void openNewRunSheet(BuildContext context, String directory) {
  openAppSheet<void>(
    context: context,
    draggable: false,
    builder: (sheetContext) =>
        _NewRunSheet(directory: directory, navigatorContext: context),
  );
}

class _NewRunSheet extends ConsumerStatefulWidget {
  const _NewRunSheet({required this.directory, required this.navigatorContext});

  final String directory;
  final BuildContext navigatorContext;

  @override
  ConsumerState<_NewRunSheet> createState() => _NewRunSheetState();
}

class _NewRunSheetState extends ConsumerState<_NewRunSheet> {
  final _task = TextEditingController();
  final _scope = TextEditingController();
  String? _lead;
  bool _unattended = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _task.dispose();
    _scope.dispose();
    super.dispose();
  }

  Future<void> _start(String lead) async {
    final task = _task.text.trim();
    if (task.isEmpty) {
      Haptics.error();
      setState(() => _error = 'Describe what the run should do');
      return;
    }
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await client.createSession(
        title: runTitle(task),
        directory: widget.directory,
        agent: lead,
        permissions: _unattended ? allowAllPermissions : null,
      );
      await client.prompt(
        sessionId: session.id,
        text: buildRunPrompt(task: task, scope: _scope.text),
        id: newMessageId(),
      );
      ref.read(sessionsRefreshProvider.notifier).state++;
      if (!mounted) return;
      Haptics.commit();
      closeSheet(context);
      if (widget.navigatorContext.mounted) {
        widget.navigatorContext.push('/session/${session.id}/run');
      }
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
      Haptics.error();
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text).semiBold.small,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final agents =
        ref.watch(projectAgentsProvider(widget.directory)).value ?? const [];
    final leads = agents.where((a) => a.mode != 'subagent').toList();
    final fallback = leads.any((a) => a.name == 'orchestrator')
        ? 'orchestrator'
        : leads.any((a) => a.name == 'build')
        ? 'build'
        : (leads.firstOrNull?.name ?? 'build');
    final lead = _lead ?? fallback;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.network, size: 18),
                  const Gap(8),
                  Expanded(child: const Text('New run').h4),
                  IconButton.ghost(
                    size: ButtonSize.small,
                    icon: const Icon(LucideIcons.x, size: 16),
                    onPressed: () => closeSheet(context),
                  ),
                ],
              ),
              Text(
                'Runs on the server in ${compactPath(widget.directory)}. It '
                'keeps going if this app closes or loses its connection.',
              ).muted.small,
              const Gap(16),
              _label('Task'),
              NoFocusRing(
                child: TextField(
                  controller: _task,
                  autofocus: true,
                  placeholder: const Text(
                    'What should be done, and what the final report must cover',
                  ),
                  minLines: 3,
                  maxLines: 8,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
              ),
              const Gap(14),
              _label('Authorized scope (optional)'),
              NoFocusRing(
                child: TextField(
                  controller: _scope,
                  placeholder: const Text(
                    'Hosts, repositories or systems the agents may act on',
                  ),
                  minLines: 2,
                  maxLines: 5,
                ),
              ),
              const Gap(4),
              const Text(
                'For security testing, list only systems you own or have '
                'written permission to test. Every agent is told to stay '
                'inside this.',
              ).xSmall.muted,
              const Gap(14),
              _label('Lead agent'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final agent in leads)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        Haptics.selection();
                        setState(() => _lead = agent.name);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: lead == agent.name
                              ? scheme.primary
                              : scheme.muted,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          agent.name,
                          style: TextStyle(
                            color: lead == agent.name
                                ? scheme.primaryForeground
                                : scheme.foreground,
                          ),
                        ).xSmall.semiBold,
                      ),
                    ),
                ],
              ),
              const Gap(14),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  Haptics.selection();
                  setState(() => _unattended = !_unattended);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Run unattended').small.semiBold,
                          const Text(
                            'Allow every tool without asking. Off: the run '
                            'pauses whenever an agent needs approval.',
                          ).xSmall.muted,
                        ],
                      ),
                    ),
                    const Gap(12),
                    Switch(value: _unattended, onChanged: null),
                  ],
                ),
              ),
              if (_error != null) ...[
                const Gap(10),
                Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger),
                ).xSmall,
              ],
              const Gap(16),
              PrimaryButton(
                onPressed: _busy ? null : () => _start(lead),
                child: Text(_busy ? 'Starting...' : 'Start run'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
