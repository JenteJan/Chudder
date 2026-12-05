import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Saves what [url] points at, the way a link with a `download` attribute
/// does.
void downloadFile(String url) {
  final anchor = web.HTMLAnchorElement()
    ..href = url
    // Empty: the browser takes the server's file name. The URL itself carries
    // the account token and doesn't belong in a file name or the download list.
    ..download = '';
  anchor.click();
}

/// Keeps the browser's own context menu off the app, which has its own on a
/// long press or a right click.
void suppressBrowserContextMenu() {
  web.document.addEventListener(
    'contextmenu',
    ((web.Event event) => event.preventDefault()).toJS,
  );
}
