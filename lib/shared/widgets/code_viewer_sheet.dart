import 'package:flutter/services.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import 'app_sheet.dart';
import 'app_toast.dart';
import 'code_highlight_view.dart';

void openCodeViewer(
  BuildContext context, {
  required String code,
  String? language,
}) {
  openAppSheet<void>(
    context: context,
    draggable: false,
    builder: (sheetContext) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.86,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.code, size: 16),
                  const Gap(8),
                  Expanded(
                    child: Text(
                      language == null || language.isEmpty ? 'Code' : language,
                    ).semiBold,
                  ),
                  IconButton.ghost(
                    size: ButtonSize.small,
                    icon: const Icon(LucideIcons.copy, size: 16),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: code));
                      if (!sheetContext.mounted) return;
                      showAppToast(sheetContext, title: 'Copied');
                    },
                  ),
                  IconButton.ghost(
                    size: ButtonSize.small,
                    icon: const Icon(LucideIcons.x, size: 16),
                    onPressed: () => closeSheet(sheetContext),
                  ),
                ],
              ),
              const Gap(10),
              Expanded(
                child: CodeHighlightView(
                  code: code,
                  language: language,
                  lineNumbers: true,
                  constraints: const BoxConstraints.expand(),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
