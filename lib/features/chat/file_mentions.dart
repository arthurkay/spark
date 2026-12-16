import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../app/motion.dart';
import '../../core/api/providers.dart';
import '../../core/models/file_node.dart';
import '../../shared/debouncer.dart';
import '../../shared/haptics.dart';
import 'chat_provider.dart';

class MentionQuery {
  const MentionQuery(this.start, this.query);

  final int start;
  final String query;
}

MentionQuery? activeMention(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  var i = cursor - 1;
  while (i >= 0) {
    final c = text[i];
    if (c == '@') {
      if (i > 0 && text[i - 1].trim().isNotEmpty) return null;
      return MentionQuery(i, text.substring(i + 1, cursor));
    }
    if (c.trim().isEmpty) return null;
    i--;
  }
  return null;
}

TextEditingValue applyMention(
  TextEditingValue value,
  MentionQuery mention,
  String path,
) {
  final cursor = value.selection.baseOffset.clamp(0, value.text.length);
  final inserted = '@$path ';
  final text = value.text.replaceRange(mention.start, cursor, inserted);
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: mention.start + inserted.length),
  );
}

class FileMentionSuggestions extends ConsumerStatefulWidget {
  const FileMentionSuggestions({
    super.key,
    required this.controller,
    required this.sessionId,
  });

  final TextEditingController controller;
  final String sessionId;

  @override
  ConsumerState<FileMentionSuggestions> createState() =>
      _FileMentionSuggestionsState();
}

class _FileMentionSuggestionsState
    extends ConsumerState<FileMentionSuggestions> {
  static const _limit = 6;

  final _debouncer = Debouncer();
  MentionQuery? _mention;
  List<FileNode> _results = const [];
  int _request = 0;
  bool _searched = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _debouncer.dispose();
    super.dispose();
  }

  void _onChanged() {
    final value = widget.controller.value;
    final mention = value.selection.isCollapsed
        ? activeMention(value.text, value.selection.baseOffset)
        : null;
    if (mention == null) {
      if (_mention != null) {
        _request++;
        setState(() {
          _mention = null;
          _results = const [];
          _searched = false;
        });
      }
      return;
    }
    if (mention.query == _mention?.query && mention.start == _mention?.start) {
      return;
    }
    _mention = mention;
    _debouncer.run(() => _search(mention));
  }

  Future<void> _search(MentionQuery mention) async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    final request = ++_request;
    try {
      final directory = await ref.read(
        sessionDirectoryProvider(widget.sessionId).future,
      );
      final results = mention.query.isEmpty
          ? (await client.listFiles(
              '',
              directory: directory,
            )).take(_limit).toList()
          : await client.findFiles(
              mention.query,
              directory: directory,
              limit: _limit,
            );
      if (!mounted || request != _request) return;
      setState(() {
        _results = results;
        _searched = true;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _results = const [];
        _searched = true;
      });
    }
  }

  void _pick(FileNode node) {
    final mention = _mention;
    if (mention == null) return;
    Haptics.selection();
    _request++;
    widget.controller.value = applyMention(
      widget.controller.value,
      mention,
      node.path,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final show = _mention != null && _searched;
    return AnimatedSize(
      duration: Motion.base,
      curve: Motion.inOut,
      alignment: Alignment.bottomCenter,
      child: !show
          ? const SizedBox(width: double.infinity)
          : Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: scheme.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: scheme.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_results.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: const Text('No matching files').small.muted,
                    ),
                  for (final node in _results)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _pick(node),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              node.isDirectory
                                  ? LucideIcons.folder
                                  : LucideIcons.file,
                              size: 14,
                              color: scheme.mutedForeground,
                            ),
                            const Gap(10),
                            Expanded(
                              child: Text(
                                node.path,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ).small,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
