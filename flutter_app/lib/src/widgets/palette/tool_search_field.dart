import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:upeg/src/i18n/t.dart';
import 'package:upeg/src/theme/upeg_theme.dart';

class ToolSearchField extends ConsumerWidget {
  const ToolSearchField({
    required this.controller,
    required this.onChanged,
    this.focusNode,
    this.autofocus = false,
    this.labelText,
    this.hintText,
    super.key,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? labelText;
  final String? hintText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.upeg;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(UpegSizing.radius2),
      borderSide: BorderSide(color: tokens.fieldOutline),
    );
    return TextField(
      controller: controller,
      onChanged: onChanged,
      focusNode: focusNode,
      autofocus: autofocus,
      decoration: InputDecoration(
        labelText: labelText,
        hintText: hintText,
        hintStyle: TextStyle(color: tokens.fg2),
        prefixIcon: Icon(Icons.search_outlined, color: tokens.fg2, size: 20),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: t(ref, 'tags.clear'),
                icon: const Icon(Icons.clear_rounded, size: 18),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                  focusNode?.requestFocus();
                },
              ),
        filled: true,
        fillColor: tokens.surface2,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: tokens.focusRing, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
      ),
    );
  }
}
