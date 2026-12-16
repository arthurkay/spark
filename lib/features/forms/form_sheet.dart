import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/motion.dart';
import '../../core/api/form_provider.dart';
import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/form.dart';
import '../../shared/haptics.dart';
import '../../shared/widgets/app_toast.dart';
import '../../shared/widgets/sheet_keyboard_padding.dart';
import '../../shared/widgets/no_focus_ring.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/motion_widgets.dart';
import '../../app/app_colors.dart';

void openFormSheet(BuildContext context, FormRequest form) {
  openAppSheet(
    context: context,
    position: OverlayPosition.bottom,
    barrierDismissible: true,
    builder: (sheetContext) => SheetKeyboardPadding(
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: FormSheetBody(
            form: form,
            onDone: () => closeSheet(sheetContext),
          ),
        ),
      ),
    ),
  );
}

/// The answer entry for one [FormRequest]: renders every field type the server
/// can send, validates, and submits or dismisses it.
class FormSheetBody extends ConsumerStatefulWidget {
  const FormSheetBody({super.key, required this.form, this.onDone});

  final FormRequest form;
  final VoidCallback? onDone;

  @override
  ConsumerState<FormSheetBody> createState() => _FormSheetBodyState();
}

class _FormSheetBodyState extends ConsumerState<FormSheetBody> {
  final Map<String, Object?> _values = {};
  final Map<String, TextEditingController> _text = {};

  /// Choice fields whose free-text "Other…" entry is the active answer.
  final Set<String> _customActive = {};
  bool _submitting = false;
  bool _showErrors = false;

  @override
  void initState() {
    super.initState();
    for (final field in widget.form.fields) {
      final initial = field.defaultValue;
      switch (field.type) {
        case 'multiselect':
          _values[field.key] = initial is List
              ? initial.map((e) => e.toString()).toList()
              : <String>[];
        case 'boolean':
          _values[field.key] = initial is bool ? initial : false;
        case 'number':
        case 'integer':
          if (initial is num) _values[field.key] = initial;
          _controllerFor(field.key, initial is num ? '$initial' : '');
        case 'string':
          if (initial is String) _values[field.key] = initial;
          if (!field.isChoice) {
            _controllerFor(field.key, initial is String ? initial : '');
          }
      }
    }
  }

  TextEditingController _controllerFor(String key, [String initial = '']) =>
      _text.putIfAbsent(key, () => TextEditingController(text: initial));

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<FormFieldSpec> get _visibleFields => [
    for (final f in widget.form.fields)
      if (f.visibleFor(_values)) f,
  ];

  Map<String, String> get _errors => {
    for (final f in _visibleFields)
      f.key: ?validateFormValue(f, _values[f.key]),
  };

  void _set(String key, Object? value) => setState(() => _values[key] = value);

  Future<void> _submit() async {
    if (_errors.isNotEmpty) {
      setState(() => _showErrors = true);
      Haptics.error();
      return;
    }
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    setState(() => _submitting = true);
    try {
      await client.replyForm(
        sessionId: widget.form.sessionID,
        formId: widget.form.id,
        answer: buildFormAnswer(widget.form, _values),
      );
      ref.read(formListenerProvider.notifier).remove(widget.form.id);
      Haptics.commit();
      widget.onDone?.call();
    } on OpencodeApiException catch (e) {
      if (mounted)
        showAppToast(context, title: 'Failed to submit: ${e.message}');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _dismiss() async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    setState(() => _submitting = true);
    try {
      await client.cancelForm(
        sessionId: widget.form.sessionID,
        formId: widget.form.id,
      );
      ref.read(formListenerProvider.notifier).remove(widget.form.id);
      widget.onDone?.call();
    } on OpencodeApiException catch (e) {
      if (mounted)
        showAppToast(context, title: 'Failed to dismiss: ${e.message}');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final form = widget.form;
    final errors = _showErrors ? _errors : const <String, String>{};
    final fields = _visibleFields;
    final title = form.isQuestion
        ? 'Question'
        : (form.title.isNotEmpty ? form.title : 'Input needed');
    return Card(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                form.isQuestion
                    ? LucideIcons.circleHelp
                    : LucideIcons.clipboardList,
              ),
              const Gap(8),
              Expanded(child: Text(title).h4),
            ],
          ),
          const Gap(12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, field) in fields.indexed) ...[
                    _FieldView(
                      field: field,
                      value: _values[field.key],
                      error: errors[field.key],
                      controller: _text[field.key],
                      customActive: _customActive.contains(field.key),
                      onChanged: (v) => _set(field.key, v),
                      onCustomToggled: (active) => setState(() {
                        if (active) {
                          _customActive.add(field.key);
                          _controllerFor(field.key);
                          if (field.type == 'string') {
                            _values[field.key] = _text[field.key]!.text;
                          }
                        } else {
                          _customActive.remove(field.key);
                          if (field.type == 'string') {
                            _values.remove(field.key);
                          } else if (_values[field.key] case final List l) {
                            final known = {
                              for (final o in field.options) o.value,
                            };
                            _values[field.key] = [
                              for (final v in l)
                                if (known.contains(v)) v,
                            ];
                          }
                        }
                      }),
                      customController: _customActive.contains(field.key)
                          ? _controllerFor(field.key)
                          : null,
                    ),
                    if (i != fields.length - 1) const Gap(16),
                  ],
                  if (fields.isEmpty)
                    const Text(
                      'Nothing to fill in — submit to continue.',
                    ).muted.small,
                ],
              ),
            ),
          ),
          const Gap(16),
          PrimaryButton(
            onPressed: _submitting ? null : _submit,
            child: Text(_submitting ? 'Sending…' : 'Submit'),
          ),
          const Gap(8),
          OutlineButton(
            onPressed: _submitting ? null : _dismiss,
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }
}

class _FieldView extends StatelessWidget {
  const _FieldView({
    required this.field,
    required this.value,
    required this.error,
    required this.controller,
    required this.customActive,
    required this.onChanged,
    required this.onCustomToggled,
    required this.customController,
  });

  final FormFieldSpec field;
  final Object? value;
  final String? error;
  final TextEditingController? controller;
  final bool customActive;
  final ValueChanged<Object?> onChanged;
  final ValueChanged<bool> onCustomToggled;
  final TextEditingController? customController;

  @override
  Widget build(BuildContext context) {
    final heading = field.title ?? field.key;
    final children = <Widget>[
      Row(
        children: [
          Flexible(child: Text(heading).semiBold),
          if (field.required) ...[const Gap(4), const Text('*').muted],
        ],
      ),
      if (field.description != null && field.description!.isNotEmpty) ...[
        const Gap(4),
        SelectableText(field.description!),
      ],
      const Gap(8),
      _input(context),
      if (error != null) ...[
        const Gap(4),
        Text(error!, style: const TextStyle(color: AppColors.danger)).xSmall,
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _input(BuildContext context) {
    switch (field.type) {
      case 'boolean':
        return Row(
          children: [
            Switch(value: value == true, onChanged: (v) => onChanged(v)),
            const Gap(8),
            Text(value == true ? 'Yes' : 'No').small,
          ],
        );
      case 'number':
      case 'integer':
        return NoFocusRing(
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.numberWithOptions(
              decimal: field.type == 'number',
              signed: true,
            ),
            placeholder: Text(_rangeHint() ?? 'Enter a number'),
            onChanged: (text) {
              final t = text.trim();
              onChanged(
                t.isEmpty
                    ? null
                    : field.type == 'integer'
                    ? (int.tryParse(t) ?? double.tryParse(t) ?? t)
                    : (double.tryParse(t) ?? t),
              );
            },
          ),
        );
      case 'multiselect':
        final selected = value is List
            ? (value as List).map((e) => e.toString()).toList()
            : <String>[];
        final optionValues = {for (final o in field.options) o.value};
        return _choices(
          context,
          isSelected: selected.contains,
          onTap: (v) => onChanged(
            selected.contains(v)
                ? [...selected.where((s) => s != v)]
                : [...selected, v],
          ),
          onCustomText: (text) => onChanged([
            ...selected.where(optionValues.contains),
            if (text.trim().isNotEmpty) text.trim(),
          ]),
        );
      case 'external':
        final url = field.url;
        final opened = value == true;
        return OutlineButton(
          onPressed: url == null
              ? null
              : () {
                  onChanged(true);
                  launchUrl(
                    Uri.parse(url),
                    mode: LaunchMode.externalApplication,
                  );
                },
          leading: Icon(
            opened ? LucideIcons.check : LucideIcons.externalLink,
            size: 16,
          ),
          child: Text(opened ? 'Opened' : 'Open'),
        );
      default:
        if (field.isChoice) {
          return _choices(
            context,
            isSelected: (v) => !customActive && value == v,
            onTap: (v) {
              if (customActive) onCustomToggled(false);
              onChanged(v);
            },
            onCustomText: (text) => onChanged(text),
          );
        }
        final multiline =
            field.format == null && (field.maxLength ?? 1000) > 200;
        final hint = field.placeholder ?? _formatHint();
        return multiline
            ? NoFocusRing(
                child: TextArea(
                  controller: controller,
                  placeholder: Text(hint ?? 'Type your answer…'),
                  minLines: 1,
                  maxLines: 6,
                  onChanged: (t) => onChanged(t),
                ),
              )
            : NoFocusRing(
                child: TextField(
                  controller: controller,
                  placeholder: Text(hint ?? 'Type your answer…'),
                  keyboardType: switch (field.format) {
                    'email' => TextInputType.emailAddress,
                    'uri' => TextInputType.url,
                    'date' || 'date-time' => TextInputType.datetime,
                    _ => TextInputType.text,
                  },
                  onChanged: (t) => onChanged(t),
                ),
              );
    }
  }

  /// Option tiles plus, when the field allows it, an "Other…" free-text entry.
  Widget _choices(
    BuildContext context, {
    required bool Function(String value) isSelected,
    required ValueChanged<String> onTap,
    required ValueChanged<String> onCustomText,
  }) {
    final customController = this.customController;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final option in field.options) ...[
          FormOptionTile(
            label: option.label,
            description: option.description,
            selected: isSelected(option.value),
            onTap: () {
              Haptics.selection();
              onTap(option.value);
            },
          ),
          const Gap(6),
        ],
        if (field.custom) ...[
          FormOptionTile(
            label: 'Other…',
            description: 'Type your own answer',
            selected: customActive,
            onTap: () => onCustomToggled(!customActive),
          ),
          AnimatedSize(
            duration: Motion.fast,
            curve: Motion.standard,
            child: customActive && customController != null
                ? Padding(
                    padding: const EdgeInsets.only(top: 6, left: 12),
                    child: NoFocusRing(
                      child: TextArea(
                        controller: customController,
                        placeholder: const Text('Type your answer…'),
                        minLines: 1,
                        maxLines: 4,
                        onChanged: onCustomText,
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ],
    );
  }

  String? _rangeHint() {
    final min = field.minimum;
    final max = field.maximum;
    if (min != null && max != null) return '$min – $max';
    if (min != null) return 'At least $min';
    if (max != null) return 'At most $max';
    return null;
  }

  String? _formatHint() => switch (field.format) {
    'email' => 'name@example.com',
    'uri' => 'https://…',
    'date' => 'YYYY-MM-DD',
    'date-time' => 'YYYY-MM-DDTHH:MM',
    _ => null,
  };
}

class FormOptionTile extends StatelessWidget {
  const FormOptionTile({
    super.key,
    required this.label,
    this.description,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? description;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.primary
        : theme.colorScheme.border;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? theme.colorScheme.primary.withAlpha(18)
              : theme.colorScheme.background,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color, width: selected ? 1.5 : 1),
        ),
        child: Row(
          children: [
            Icon(
              selected ? LucideIcons.check : LucideIcons.circle,
              size: 16,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.mutedForeground,
            ),
            const Gap(10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label).small.semiBold,
                  if (description != null && description!.isNotEmpty) ...[
                    const Gap(2),
                    Text(description!).xSmall.muted,
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pending forms for the open session, above the composer. Covers forms that
/// no tool chip points at (and gives question forms a second, always-visible
/// way in).
class FormBanner extends ConsumerWidget {
  const FormBanner({super.key, required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final forms = ref.watch(sessionFormsProvider(sessionId));
    return AnimatedSize(
      duration: Motion.base,
      curve: Motion.inOut,
      alignment: Alignment.topCenter,
      child: forms.isEmpty
          ? const SizedBox(width: double.infinity)
          : AttentionPulse(
              token: forms.length,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.muted,
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.border,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final form in forms)
                      SurfaceCard(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                form.isQuestion
                                    ? LucideIcons.circleHelp
                                    : LucideIcons.clipboardList,
                                size: 18,
                              ),
                              const Gap(8),
                              Expanded(
                                child: Text(_summary(form)).semiBold.small,
                              ),
                              const Gap(8),
                              PrimaryButton(
                                size: ButtonSize.small,
                                onPressed: () {
                                  Haptics.selection();
                                  openFormSheet(context, form);
                                },
                                child: const Text('Respond'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  static String _summary(FormRequest form) {
    if (form.isQuestion) {
      final first = form.fields.isNotEmpty ? form.fields.first : null;
      return first?.description ?? first?.title ?? 'The agent has a question';
    }
    return form.title.isNotEmpty ? form.title : 'The agent needs input';
  }
}
