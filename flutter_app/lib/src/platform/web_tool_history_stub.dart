import 'package:flutter/material.dart';
import 'package:upeg/src/rust/api/tools.dart';
import 'package:upeg/src/platform/web_tool_entry.dart';

Future<void> pushToolSurface(
  BuildContext context,
  ToolDto tool,
  Route<void> Function() buildRoute,
) => Navigator.of(context).push<void>(buildRoute());

Future<void> pushPublishedToolSurface(
  BuildContext context,
  WebToolEntry? entry,
  Route<void> Function() buildRoute,
) => Navigator.of(context).push<void>(buildRoute());
