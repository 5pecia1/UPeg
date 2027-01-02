import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:upeg/src/brand/startup_logo.dart';
import 'package:upeg/src/brand/upeg_logo_geometry.g.dart';

/// Use the same wordmark and resting angle as the installed application.
class AppBrand extends StatelessWidget {
  const AppBrand({
    required this.color,
    this.markOnly = false,
    this.small = false,
    super.key,
  });

  final Color color;
  final bool markOnly;
  final bool small;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'UPeg',
    excludeSemantics: true,
    child: markOnly
        ? CustomPaint(
            size: Size.square(small ? 26 : 34),
            painter: UpegLogoPainter(angle: 0),
          )
        : SvgPicture.asset(
            'assets/wordmark.svg',
            width: small ? 76 : 107,
            height: small ? 22 : 31,
            alignment: Alignment.centerLeft,
            colorMapper: _WordmarkColors(color),
          ),
  );
}

@immutable
class _WordmarkColors extends ColorMapper {
  const _WordmarkColors(this.ink);
  final Color ink;

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) => switch (color.toARGB32()) {
    upegLogoInkArgb => ink,
    upegLogoBoneArgb when ink.computeLuminance() > .5 => const Color(
      upegLogoInkArgb,
    ),
    _ => color,
  };

  @override
  bool operator ==(Object other) =>
      other is _WordmarkColors && other.ink == ink;
  @override
  int get hashCode => ink.hashCode;
}
