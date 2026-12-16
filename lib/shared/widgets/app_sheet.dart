import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../haptics.dart';

OverlayCompleter<T?> openAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  OverlayPosition position = OverlayPosition.bottom,
  bool barrierDismissible = true,
  bool draggable = true,
}) {
  Haptics.tap();
  return openSheetOverlay<T>(
    context: context,
    builder: position == OverlayPosition.bottom
        ? (sheetContext) => MediaQuery.removePadding(
            context: sheetContext,
            removeTop: true,
            child: Builder(builder: builder),
          )
        : builder,
    position: position,
    barrierDismissible: barrierDismissible,
    draggable: draggable,
  );
}
