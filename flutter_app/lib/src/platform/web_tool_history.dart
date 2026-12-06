// Browser history is only shared by the user-facing tool surface helpers.
export 'web_tool_history_stub.dart'
    if (dart.library.js_interop) 'web_tool_history_web.dart';
