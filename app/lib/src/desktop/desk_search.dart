import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/app_theme.dart';
import '../providers/device_lock_provider.dart' show appLockedProvider;
import 'desktop_kit.dart';

const kNothingFound = 'Nothing found';

class DeskSearch {
  final text = TextEditingController();
  final focus = FocusNode();

  bool get isEmpty => text.text.trim().isEmpty;

  bool finds(Iterable<String> texts) {
    final all = texts.join(' ').replaceAll('\u00a0', ' ').toLowerCase();
    return text.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .every(all.contains);
  }

  void open() {
    focus.requestFocus();
    text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: text.text.length,
    );
  }

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

class DeskSearchField extends ConsumerStatefulWidget {
  const DeskSearchField({
    super.key,
    required this.search,
    required this.onChanged,
    this.hint = 'Search',
    this.autofocus = false,
  });

  final DeskSearch search;
  final VoidCallback onChanged;
  final String hint;
  final bool autofocus;

  @override
  ConsumerState<DeskSearchField> createState() => _DeskSearchFieldState();
}

class _DeskSearchFieldState extends ConsumerState<DeskSearchField> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    widget.search.focus.addListener(_refresh);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    widget.search.focus.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  bool _isOnTop() {
    BuildContext? at = context;
    while (at != null) {
      if (!(ModalRoute.of(at)?.isCurrent ?? true)) return false;
      at = at.findAncestorStateOfType<NavigatorState>()?.context;
    }
    return true;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyF ||
        !deskCommandPressed() ||
        ref.read(appLockedProvider) ||
        !_isOnTop()) {
      return false;
    }
    widget.search.open();
    return true;
  }

  void _clear() {
    widget.search.text.clear();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.desk;
    final search = widget.search;
    return CallbackShortcuts(
      bindings: {
        if (!search.isEmpty)
          const SingleActivator(LogicalKeyboardKey.escape): _clear,
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: d.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: search.focus.hasFocus ? d.brandText : d.line,
          ),
        ),
        child: Row(
          children: [
            DeskIcon(DeskIcons.search, size: 16, color: d.muted),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: search.text,
                focusNode: search.focus,
                autofocus: widget.autofocus,
                onChanged: (_) {
                  setState(() {});
                  widget.onChanged();
                },
                cursorColor: d.brandText,
                style: DesktopType.body.copyWith(color: d.ink),
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  hintText: widget.hint,
                  hintStyle: DesktopType.body.copyWith(color: d.muted),
                ),
              ),
            ),
            if (!search.isEmpty)
              DeskHover(
                semanticsLabel: 'Clear search',
                onTap: _clear,
                builder: (context, hover) => Padding(
                  padding: const EdgeInsets.all(4),
                  child: DeskIcon(
                    DeskIcons.cross,
                    size: 14,
                    color: hover ? d.ink : d.muted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
