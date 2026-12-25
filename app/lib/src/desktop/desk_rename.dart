part of '../features/home/rename_sheet.dart';

extension _DeskRename on _RenameSheetState {
  Widget _desk() {
    void close() => Navigator.of(context).pop();
    final remove = widget.removeLabel;
    return DeskDialog(
      title: widget.title,
      body: widget.body,
      grabFocus: false,
      onEscape: close,
      content: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: DeskInput(
          controller: _name,
          focusNode: _focus,
          hint: widget.hint,
          onSubmitted: (_) => _save.currentState?.run(),
          inputFormatters: [
            ?widget.formatter,
            LengthLimitingTextInputFormatter(widget.maxLength),
          ],
        ),
      ),
      actions: [
        if (remove != null && widget.current.isNotEmpty)
          DeskActionButton(
            label: remove,
            kind: DeskButtonKind.ghost,
            errorFallback: widget.errorFallback,
            onPressed: () => widget.onSave(''),
            onDone: close,
          ),
        DeskButton(
          label: 'Close',
          kind: DeskButtonKind.secondary,
          keycap: 'Esc',
          onPressed: close,
        ),
        DeskActionButton(
          key: _save,
          label: 'Save',
          errorFallback: widget.errorFallback,
          onPressed: () => widget.onSave(_name.text),
          onDone: close,
        ),
      ],
    );
  }
}
