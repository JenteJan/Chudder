// Things only a browser tab can do: hand the browser a file to save, and keep
// its own context menu off the app. The real implementation only loads on the
// web build; every other platform gets the no-op stub.
export 'browser_stub.dart' if (dart.library.js_interop) 'browser_web.dart';
