import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../features/sessions/workspace_provider.dart';
import '../models/form.dart';
import '../notifications/notification_service.dart';
import 'opencode_client.dart';
import 'providers.dart';
import 'sse_client.dart';

/// Forms awaiting an answer, by form id.
final pendingFormsProvider = StateProvider<Map<String, FormRequest>>(
  (ref) => const <String, FormRequest>{},
);

/// The pending form a tool call raised, matched on the call id first (exact)
/// and then on the message id.
FormRequest? formForTool(
  Map<String, FormRequest> pending, {
  String? messageID,
  String? callID,
}) {
  FormRequest? byMessage;
  for (final form in pending.values) {
    if (callID != null && callID.isNotEmpty && form.toolCallID == callID) {
      return form;
    }
    if (messageID != null &&
        messageID.isNotEmpty &&
        form.toolMessageID == messageID) {
      byMessage ??= form;
    }
  }
  return byMessage;
}

/// Pending forms for one session, oldest first.
final sessionFormsProvider = Provider.family<List<FormRequest>, String>((
  ref,
  sessionId,
) {
  final pending = ref.watch(pendingFormsProvider);
  return [
    for (final form in pending.values)
      if (form.sessionID == sessionId) form,
  ];
});

/// Keeps [pendingFormsProvider] in step with the server: live from
/// `form.*` events, with a poll as the safety net. Forms are scoped to a
/// project location, so the poll asks each known project.
class FormListenerController extends Notifier<void> {
  @override
  void build() {
    _refresh();
    ref.listen<AsyncValue<OpencodeEvent>>(eventStreamProvider, (prev, next) {
      final event = next.value;
      if (event == null) return;
      _onEvent(event);
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _refresh());
    ref.onDispose(() => _timer?.cancel());
  }

  Timer? _timer;

  void _onEvent(OpencodeEvent event) {
    switch (event.type) {
      case 'server.reconnected':
        _refresh();
      case 'form.created':
        final raw = event.properties['form'];
        if (raw is Map<String, dynamic>) {
          final form = FormRequest.fromJson(raw);
          if (form.id.isNotEmpty) _add(form);
        }
      case 'form.replied':
      case 'form.cancelled':
        final id = event.properties['id'];
        if (id is String) remove(id);
    }
  }

  void _add(FormRequest form) {
    final map = {...ref.read(pendingFormsProvider)};
    final isNew = !map.containsKey(form.id);
    map[form.id] = form;
    ref.read(pendingFormsProvider.notifier).state = map;
    if (isNew) NotificationService.instance.showForm(form);
  }

  /// Drops a form locally — after answering it, or when the server says it
  /// was answered or cancelled.
  void remove(String formId) {
    final map = {...ref.read(pendingFormsProvider)};
    if (map.remove(formId) == null) return;
    ref.read(pendingFormsProvider.notifier).state = map;
    if (map.isEmpty) NotificationService.instance.cancelForm();
  }

  Future<void> _refresh() async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    try {
      final seen = <String, FormRequest>{};
      for (final f in await client.listForms()) {
        if (f.id.isNotEmpty) seen[f.id] = f;
      }
      final projects = await readProjectsForPolling(ref);
      for (final project in projects) {
        try {
          for (final f in await client.listForms(directory: project.worktree)) {
            if (f.id.isNotEmpty) seen.putIfAbsent(f.id, () => f);
          }
        } on OpencodeApiException {
          // Ignore per-project errors; keep other results.
        }
      }
      final existing = ref.read(pendingFormsProvider);
      final fresh = seen.values.where((f) => !existing.containsKey(f.id));
      ref.read(pendingFormsProvider.notifier).state = seen;
      if (fresh.isNotEmpty) {
        NotificationService.instance.showForm(fresh.last);
      } else if (seen.isEmpty) {
        NotificationService.instance.cancelForm();
      }
    } on OpencodeApiException {
      // Ignore transient errors; poll will retry.
    }
  }
}

final formListenerProvider = NotifierProvider<FormListenerController, void>(
  FormListenerController.new,
);
