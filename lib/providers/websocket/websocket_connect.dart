import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:chudder/providers/websocket/websocket_connect_stub.dart'
    if (dart.library.io) 'package:chudder/providers/websocket/websocket_connect_io.dart'
    as impl;

/// Opens a WebSocket that carries [headers] in its handshake where the
/// platform allows it.
///
/// A browser cannot set handshake headers, so on the web only the URL's own
/// query parameters say who is connecting. Everywhere else the headers go
/// along, which matters: Jellyfin reads the socket's device id from the
/// Authorization header and ignores a `deviceId` in the query, falling back
/// to the device the token was issued to.
WebSocketChannel connectWebSocket(Uri uri, {Map<String, String> headers = const {}}) =>
    impl.connectWebSocket(uri, headers: headers);
