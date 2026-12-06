part of 'generic_form.dart';

extension _GenericFormKeyboard on _GenericFormWidgetState {
  void _chooseInitialField(
    List<InputFieldDto> visible,
    List<InputFieldDto> bound,
  ) {
    if (widget.autofocus && _initialFieldKey == null) {
      for (final field in visible.where((field) => !bound.contains(field))) {
        if (switch (field.fieldType) {
          InputFieldType_Text() ||
          InputFieldType_Multiline() ||
          InputFieldType_Markdown() ||
          InputFieldType_Number() ||
          InputFieldType_Integer() ||
          InputFieldType_FilePath() ||
          InputFieldType_Url() => true,
          _ => false,
        }) {
          _initialFieldKey = field.key;
          break;
        }
      }
    }
  }

  KeyEventResult _onFormKeyEvent(FocusNode node, KeyEvent event) {
    if (primaryFocusIsInsideEmbedBody() &&
        primaryFocusIsEditableText() &&
        event.logicalKey != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    final cmd = resolveKeyboardCommand(
      ref,
      event,
      scope: KeyboardScopeDto.form,
    );
    return switch (cmd) {
      KeyboardCommandDto_FocusNext() => _focusNext(),
      KeyboardCommandDto_FocusPrevious() => _focusPrevious(),
      _ => KeyEventResult.ignored,
    };
  }

  KeyEventResult _focusNext() {
    FocusScope.of(context).nextFocus();
    return KeyEventResult.handled;
  }

  KeyEventResult _focusPrevious() {
    FocusScope.of(context).previousFocus();
    return KeyEventResult.handled;
  }
}
