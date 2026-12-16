import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../app/app_colors.dart';
import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/provider.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/path_utils.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_toast.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/no_focus_ring.dart';
import 'agent_definition.dart';
import 'agents_provider.dart';
import 'new_run_sheet.dart';

class AgentsScreen extends ConsumerWidget {
  const AgentsScreen({super.key, required this.directory});

  final String directory;

  void _refresh(WidgetRef ref) {
    ref.invalidate(projectAgentsProvider(directory));
    ref.invalidate(customAgentNamesProvider(directory));
  }

  void _pickPreset(BuildContext context, Set<String> taken) {
    openAppSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('New agent').h4,
              const Gap(4),
              const Text(
                'Start from a preset or from scratch. You can edit '
                'everything before saving.',
              ).muted.small,
              const Gap(16),
              for (final preset in agentPresets) ...[
                OutlineButton(
                  onPressed: () {
                    closeSheet(sheetContext);
                    _edit(
                      context,
                      taken.contains(preset.name)
                          ? preset.copyWith(name: '${preset.name}-2')
                          : preset,
                      isNew: true,
                      taken: taken,
                    );
                  },
                  child: Row(
                    children: [
                      Icon(
                        preset.mode == 'primary'
                            ? LucideIcons.network
                            : LucideIcons.bot,
                        size: 16,
                      ),
                      const Gap(10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(preset.name),
                            Text(agentModeLabel(preset.mode)).xSmall.muted,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const Gap(8),
              ],
              OutlineButton(
                onPressed: () {
                  closeSheet(sheetContext);
                  _edit(
                    context,
                    const AgentDefinition(name: ''),
                    isNew: true,
                    taken: taken,
                  );
                },
                child: const Row(
                  children: [
                    Icon(LucideIcons.plus, size: 16),
                    Gap(10),
                    Text('Blank agent'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _edit(
    BuildContext context,
    AgentDefinition definition, {
    required bool isNew,
    required Set<String> taken,
  }) {
    openAppSheet<void>(
      context: context,
      draggable: false,
      builder: (sheetContext) => _AgentEditor(
        directory: directory,
        initial: definition,
        isNew: isNew,
        taken: taken,
      ),
    );
  }

  Future<void> _openCustom(
    BuildContext context,
    WidgetRef ref,
    String name,
    Set<String> taken,
  ) async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    try {
      final definition = await loadAgentDefinition(client, directory, name);
      if (!context.mounted) return;
      _edit(context, definition, isNew: false, taken: taken);
    } on OpencodeApiException catch (e) {
      if (!context.mounted) return;
      showAppToast(
        context,
        title: 'Could not open agent',
        description: e.message,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agentsAsync = ref.watch(projectAgentsProvider(directory));
    final custom =
        ref.watch(customAgentNamesProvider(directory)).value ??
        const <String>{};
    final taken = {...custom, ...?agentsAsync.value?.map((a) => a.name)};
    return Scaffold(
      headers: [
        AppBar(
          leading: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.arrowLeft),
              onPressed: () => context.pop(),
            ),
          ],
          title: const Text('Agents'),
          subtitle: Text(
            compactPath(directory),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ).muted.small,
          trailing: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.plus),
              onPressed: () => _pickPreset(context, taken),
            ),
          ],
        ),
      ],
      child: agentsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => EmptyState(
          icon: LucideIcons.triangleAlert,
          title: 'Could not load agents',
          message: e is OpencodeApiException ? e.message : '$e',
          actionLabel: 'Retry',
          onAction: () => _refresh(ref),
        ),
        data: (agents) {
          final leads = agents.where((a) => a.mode != 'subagent').toList();
          final workers = agents.where((a) => a.mode == 'subagent').toList();
          return RefreshTrigger(
            onRefresh: () async => _refresh(ref),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                PrimaryButton(
                  onPressed: () => openNewRunSheet(context, directory),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(LucideIcons.play, size: 16),
                      Gap(8),
                      Text('Start a run'),
                    ],
                  ),
                ),
                const Gap(20),
                _section(
                  context,
                  ref,
                  'Leads',
                  'Take a task, split it up and report back.',
                  leads,
                  custom,
                  taken,
                ),
                const Gap(20),
                _section(
                  context,
                  ref,
                  'Workers',
                  'Run one part each, in parallel.',
                  workers,
                  custom,
                  taken,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _section(
    BuildContext context,
    WidgetRef ref,
    String title,
    String hint,
    List<Agent> agents,
    Set<String> custom,
    Set<String> taken,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title).semiBold,
        Text(hint).xSmall.muted,
        const Gap(10),
        if (agents.isEmpty)
          const Text('None yet').small.muted
        else
          Container(
            decoration: BoxDecoration(
              color: scheme.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < agents.length; i++) ...[
                  if (i > 0) Container(height: 1, color: scheme.border),
                  _AgentRow(
                    agent: agents[i],
                    custom: custom.contains(agents[i].name),
                    onTap: custom.contains(agents[i].name)
                        ? () => _openCustom(context, ref, agents[i].name, taken)
                        : null,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _AgentRow extends StatelessWidget {
  const _AgentRow({required this.agent, required this.custom, this.onTap});

  final Agent agent;
  final bool custom;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              Haptics.selection();
              onTap!();
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            Icon(
              agent.mode == 'subagent' ? LucideIcons.bot : LucideIcons.network,
              size: 16,
              color: scheme.mutedForeground,
            ),
            const Gap(10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          agent.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ).small.semiBold,
                      ),
                      if (!custom) ...[
                        const Gap(8),
                        const Text('built-in').xSmall.muted,
                      ],
                    ],
                  ),
                  if ((agent.description ?? '').isNotEmpty)
                    Text(
                      agent.description!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ).xSmall.muted,
                ],
              ),
            ),
            if (custom) ...[
              const Gap(8),
              Icon(
                LucideIcons.chevronRight,
                size: 14,
                color: scheme.mutedForeground,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AgentEditor extends ConsumerStatefulWidget {
  const _AgentEditor({
    required this.directory,
    required this.initial,
    required this.isNew,
    required this.taken,
  });

  final String directory;
  final AgentDefinition initial;
  final bool isNew;
  final Set<String> taken;

  @override
  ConsumerState<_AgentEditor> createState() => _AgentEditorState();
}

class _AgentEditorState extends ConsumerState<_AgentEditor> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _description = TextEditingController(
    text: widget.initial.description,
  );
  late final _steps = TextEditingController(
    text: widget.initial.steps?.toString() ?? '',
  );
  late final _system = TextEditingController(text: widget.initial.system);
  late String _mode = widget.initial.mode;
  String? _nameError;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _steps.dispose();
    _system.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final nameError = widget.isNew
        ? validateAgentName(name, taken: widget.taken)
        : null;
    final stepsText = _steps.text.trim();
    final steps = stepsText.isEmpty ? null : int.tryParse(stepsText);
    String? error;
    if (stepsText.isNotEmpty && (steps == null || steps < 1)) {
      error = 'Step limit must be a whole number above zero';
    } else if (_system.text.trim().isEmpty) {
      error = 'Write the instructions this agent follows';
    }
    setState(() {
      _nameError = nameError;
      _error = error;
    });
    if (nameError != null || error != null) {
      Haptics.error();
      return;
    }
    setState(() => _busy = true);
    try {
      await saveAgentDefinition(
        ref,
        widget.directory,
        AgentDefinition(
          name: name,
          description: _description.text,
          mode: _mode,
          steps: steps,
          system: _system.text,
        ),
      );
      if (!mounted) return;
      Haptics.commit();
      closeSheet(context);
      showAppToast(context, title: 'Saved $name');
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    try {
      await deleteAgentDefinition(ref, widget.directory, widget.initial.name);
      if (!mounted) return;
      closeSheet(context);
      showAppToast(context, title: 'Deleted ${widget.initial.name}');
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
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
                  Expanded(
                    child: Text(
                      widget.isNew ? 'New agent' : widget.initial.name,
                    ).h4,
                  ),
                  IconButton.ghost(
                    size: ButtonSize.small,
                    icon: const Icon(LucideIcons.x, size: 16),
                    onPressed: () => closeSheet(context),
                  ),
                ],
              ),
              const Gap(12),
              if (widget.isNew) ...[
                _label('Name'),
                NoFocusRing(
                  child: TextField(
                    controller: _name,
                    placeholder: const Text('recon-worker'),
                    onChanged: (_) {
                      if (_nameError != null) {
                        setState(() => _nameError = null);
                      }
                    },
                  ),
                ),
                if (_nameError != null) ...[
                  const Gap(6),
                  Text(
                    _nameError!,
                    style: const TextStyle(color: AppColors.danger),
                  ).xSmall,
                ],
                const Gap(14),
              ],
              _label('Role'),
              Row(
                children: [
                  for (final mode in agentModes) ...[
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          Haptics.selection();
                          setState(() => _mode = mode);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 9),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _mode == mode
                                ? scheme.primary
                                : scheme.muted,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            agentModeLabel(mode),
                            style: TextStyle(
                              color: _mode == mode
                                  ? scheme.primaryForeground
                                  : scheme.foreground,
                            ),
                          ).xSmall.semiBold,
                        ),
                      ),
                    ),
                    if (mode != agentModes.last) const Gap(6),
                  ],
                ],
              ),
              const Gap(14),
              _label('When to use it'),
              NoFocusRing(
                child: TextField(
                  controller: _description,
                  placeholder: const Text(
                    'Shown to the lead when it picks a worker',
                  ),
                  minLines: 2,
                  maxLines: 4,
                ),
              ),
              const Gap(14),
              _label('Step limit (optional)'),
              NoFocusRing(
                child: TextField(
                  controller: _steps,
                  placeholder: const Text('No limit'),
                  keyboardType: TextInputType.number,
                ),
              ),
              const Gap(14),
              _label('Instructions'),
              NoFocusRing(
                child: TextField(
                  controller: _system,
                  placeholder: const Text('What this agent does and how'),
                  minLines: 6,
                  maxLines: 14,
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
                onPressed: _busy ? null : _save,
                child: Text(_busy ? 'Saving...' : 'Save agent'),
              ),
              if (!widget.isNew) ...[
                const Gap(8),
                OutlineButton(
                  onPressed: _busy ? null : _delete,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        LucideIcons.trash2,
                        size: 16,
                        color: AppColors.danger,
                      ),
                      Gap(8),
                      Text(
                        'Delete agent',
                        style: TextStyle(color: AppColors.danger),
                      ),
                    ],
                  ),
                ),
              ],
              const Gap(8),
              Text(
                'Saved to $agentsFolder in this project. Saving reloads the '
                "project's configuration on the server.",
              ).xSmall.muted,
            ],
          ),
        ),
      ),
    );
  }
}
