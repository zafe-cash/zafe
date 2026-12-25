import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/formatting/member_label.dart' show groupedAddress;

String copiedText(String selected, Iterable<String> addresses) {
  var text = selected;
  for (final address in addresses) {
    final grouped = groupedAddress(address);
    final part = text.trim();
    if (part.isNotEmpty && grouped.contains(part)) {
      return part.replaceAll(' ', '');
    }
    text = text.replaceAll(grouped, address);
  }
  return text;
}

class DeskSelectable extends StatefulWidget {
  const DeskSelectable({
    super.key,
    required this.child,
    this.addresses = const [],
  });

  final Widget child;
  final List<String> addresses;

  @override
  State<DeskSelectable> createState() => _DeskSelectableState();
}

class _DeskSelectableState extends State<DeskSelectable> {
  final _focus = FocusNode(skipTraversal: true);
  String _selected = '';

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _copy() {
    if (_selected.isEmpty) return;
    Clipboard.setData(
      ClipboardData(text: copiedText(_selected, widget.addresses)),
    );
  }

  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      CopySelectionTextIntent: CallbackAction<CopySelectionTextIntent>(
        onInvoke: (_) {
          _copy();
          return null;
        },
      ),
    },
    child: SelectionArea(
      focusNode: _focus,
      onSelectionChanged: (content) => _selected = content?.plainText ?? '',
      contextMenuBuilder: (context, region) =>
          AdaptiveTextSelectionToolbar.buttonItems(
            anchors: region.contextMenuAnchors,
            buttonItems: [
              for (final item in region.contextMenuButtonItems)
                item.type == ContextMenuButtonType.copy
                    ? item.copyWith(
                        onPressed: () {
                          _copy();
                          region.hideToolbar();
                        },
                      )
                    : item,
            ],
          ),
      child: widget.child,
    ),
  );
}
