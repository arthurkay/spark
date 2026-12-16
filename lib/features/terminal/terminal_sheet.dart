import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:xterm/xterm.dart' as xterm;

import '../chat/chat_provider.dart';
import 'terminal_provider.dart';
import 'terminal_toolbar.dart';
import '../../shared/widgets/app_sheet.dart';

class TerminalSheet extends ConsumerStatefulWidget {
  const TerminalSheet({super.key, this.directory, this.sessionId});

  final String? directory;
  final String? sessionId;

  @override
  ConsumerState<TerminalSheet> createState() => _TerminalSheetState();
}

class _TerminalSheetState extends ConsumerState<TerminalSheet> {
  String? _resolvedDirectory;

  @override
  void initState() {
    super.initState();
    _resolveDirectory();
  }

  // No dispose-time kill: closing the sheet only hides the terminal. The
  // controller lives in a keep-alive provider, so reopening reattaches to the
  // same shell with its scrollback. Ending the session is the trash button.
  Future<void> _endSession() async {
    final directory = _resolvedDirectory;
    final ctrl = directory != null
        ? ref.read(terminalProvider(_target(directory)))
        : null;
    await ctrl?.kill();
    if (mounted) closeSheet(context);
  }

  TerminalTarget _target(String? directory) =>
      TerminalTarget(directory: directory, sessionId: widget.sessionId);

  Future<void> _resolveDirectory() async {
    if (widget.directory != null) {
      discardEndedTerminal(ref, _target(widget.directory));
      setState(() => _resolvedDirectory = widget.directory);
      return;
    }
    if (widget.sessionId != null) {
      final dir = await ref.read(
        sessionDirectoryProvider(widget.sessionId!).future,
      );
      if (!mounted) return;
      discardEndedTerminal(ref, _target(dir));
      setState(() => _resolvedDirectory = dir);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _resolvedDirectory != null
        ? ref.watch(terminalProvider(_target(_resolvedDirectory)))
        : null;
    final state = ctrl?.state;

    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(top: 12, bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Text(state?.session?.title ?? 'Terminal').h4,
                  const Spacer(),
                  // Ends the shell session for real; the X below only hides.
                  IconButton.ghost(
                    icon: Icon(
                      LucideIcons.trash2,
                      size: 16,
                      color: Theme.of(context).colorScheme.destructive,
                    ),
                    onPressed: _endSession,
                  ),
                  IconButton.ghost(
                    icon: const Icon(LucideIcons.x, size: 16),
                    onPressed: () => closeSheet(context),
                  ),
                ],
              ),
            ),
            const Gap(8),
            Flexible(
              child: SizedBox(
                height: MediaQuery.of(context).size.height * 0.6,
                child: _buildBody(ctrl, state),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(PtyController? ctrl, PtyConnectionState? state) {
    if (ctrl == null || state == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.connecting) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            Gap(16),
            Text('Creating terminal...'),
          ],
        ),
      );
    }

    if (state.error != null && !state.connected) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.circleAlert, size: 32),
            const Gap(12),
            Text(state.error!, textAlign: TextAlign.center),
            const Gap(12),
            PrimaryButton(
              onPressed: () => ctrl.init(),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: xterm.TerminalView(
            ctrl.terminal,
            autofocus: true,
            hardwareKeyboardOnly: false,
            textStyle: const xterm.TerminalStyle(
              fontFamily: 'packages/shadcn_flutter/GeistMono',
              fontFamilyFallback: ['monospace'],
              fontSize: 14,
            ),
          ),
        ),
        TerminalToolbar(terminal: ctrl.terminal),
      ],
    );
  }
}

void openTerminalSheet(
  BuildContext context, {
  String? directory,
  String? sessionId,
}) {
  openAppSheet(
    draggable: false,
    context: context,
    position: OverlayPosition.bottom,
    barrierDismissible: true,
    builder: (sheetContext) =>
        TerminalSheet(directory: directory, sessionId: sessionId),
  );
}
