import 'package:flutter/material.dart';

/// Keep the same signpost for a tool in the directory, search and board.
IconData toolkitIcon(String toolkit) => switch (toolkit) {
  'color' => Icons.palette_outlined,
  'convert' => Icons.swap_horiz_rounded,
  'csv' => Icons.table_chart_outlined,
  'data' => Icons.data_object_rounded,
  'devcontainer' => Icons.terminal_rounded,
  'embed' => Icons.web_asset_rounded,
  'eth' => Icons.currency_exchange_rounded,
  'hash' => Icons.fingerprint_rounded,
  'id' => Icons.badge_outlined,
  'media' => Icons.image_outlined,
  'memo' => Icons.sticky_note_2_outlined,
  'net' => Icons.language_rounded,
  'num' => Icons.numbers_rounded,
  'qr' => Icons.qr_code_rounded,
  'security' => Icons.shield_outlined,
  'text' => Icons.notes_rounded,
  'time' => Icons.schedule_rounded,
  'weather' => Icons.cloud_outlined,
  _ => Icons.extension_outlined,
};
