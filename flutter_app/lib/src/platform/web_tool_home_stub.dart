import 'package:upeg/src/platform/web_tool_entry.dart';

WebToolEntry? get webToolEntry => null;
const List<WebToolEntry> publishedWebTools = [];
WebToolEntry? publicToolById(String id) => null;
String? canonicalToolUrl(String id) => null;
bool get isWebToolDirectory => false;
String? get webDocumentTitle => null;

void configureWebToolHistory() {}

void openWebToolDirectory() {}
void replaceWebToolLocationWithHome() {}

void Function() whenWebToolDirectoryRestored(void Function() onRestore) =>
    () {};

void signalWebToolReady() {}
void signalWebToolError() {}

bool get isWebHomeDocument => false;
void signalWebHomeReady() {}
void signalWebHomeError() {}
