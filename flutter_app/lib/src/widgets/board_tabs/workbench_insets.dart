import 'package:upeg/src/theme/upeg_theme.dart';

/// Match the outside edges of a centered six-column board.
double workbenchInset(double width) {
  if (width < 600) return 16;
  const boardWidth = 6 * UpegSizing.pinCellWidth + 5 * UpegSizing.pinGap;
  return ((width - boardWidth) / 2).clamp(
    UpegSizing.pegboardPadding,
    double.infinity,
  );
}
