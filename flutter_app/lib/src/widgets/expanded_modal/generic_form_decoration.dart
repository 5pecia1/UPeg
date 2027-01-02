part of 'generic_form.dart';

/// The expanded tool retains full field guidance. Each board field has
/// one line, so built-ins can supply a shorter localized prompt.
extension _FormDecoration on _GenericFormWidgetState {
  InputDecoration _decoration(InputFieldDto field, {Widget? suffixIcon}) {
    final tokens = context.upeg;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(UpegSizing.radius2),
      borderSide: BorderSide(color: tokens.fieldOutline),
    );
    if (!_compact) {
      return InputDecoration(
        labelText: _decoratedLabel(field),
        hintText: field.constraints?.string?.placeholder,
        helperText: _helperTextFor(field),
        helperMaxLines: _helperMaxLines,
        alignLabelWithHint: true,
        filled: true,
        fillColor: tokens.surface2,
        helperStyle: Theme.of(context).textTheme.bodySmall,
        enabledBorder: border,
        errorText: _errorTextFor(field),
        suffixIcon: suffixIcon,
      );
    }
    final textTheme = Theme.of(context).textTheme;
    const faceBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide.none,
    );
    final inputUnit = widget.compactInputUnit;
    final minHeight = switch (widget.compactTextLines) {
      3 => 80.0,
      2 => 63.0,
      _ => 40.0,
    };
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: tokens.surface2,
      constraints: widget.compactMinimalHints
          ? BoxConstraints(minHeight: minHeight)
          : null,
      hint: field.fieldType is InputFieldType_Select
          ? null
          : _compactHint(field),
      border: faceBorder,
      enabledBorder: faceBorder,
      focusedBorder: faceBorder.copyWith(
        borderSide: BorderSide(color: tokens.accent, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      errorText: _errorTextFor(field),
      errorStyle: textTheme.labelSmall?.copyWith(color: context.upeg.warn),
      suffixIcon:
          suffixIcon ??
          (inputUnit == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 6, right: 11),
                  child: Text(
                    inputUnit,
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.fg3,
                      fontSize: 12,
                      fontFamily: upegMonoFontFamily,
                      fontFamilyFallback: upegMonoFontFamilyFallback,
                    ),
                  ),
                )),
      suffixIconConstraints: inputUnit == null ? null : const BoxConstraints(),
    );
  }

  Widget _compactHint(InputFieldDto field) => CompactFieldHint(
    text: tMetadata(
      ref,
      'tool.${widget.tool.id}.input.${field.key}.hint',
      _GenericFormWidgetState._nonEmpty(_fieldDescription(field)) ??
          _fieldLabel(field),
    ),
    isRequired: field.required_,
    showRequiredMarker: !widget.compactMinimalHints,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.upeg.fg3),
  );
}
