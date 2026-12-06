import 'package:web_socket_channel/web_socket_channel.dart';

/// The browser's WebSocket takes no headers: the URL alone has to do.
WebSocketChannel connectWebSocket(Uri uri, {Map<String, String> headers = const {}}) => WebSocketChannel.connect(uri);
