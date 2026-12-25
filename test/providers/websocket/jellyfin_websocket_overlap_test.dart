import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:chudder/providers/websocket/jellyfin_websocket.dart';

/// A connection to a server that takes its time over the handshake. As the
/// real one, its close is only done once the handshake is, and never when
/// that fails.
class _Channel implements WebSocketChannel {
  final handshake = Completer<void>();
  final incoming = StreamController<dynamic>();
  final closed = Completer<void>();
  final sent = <String>[];
  void Function(String message)? onSent;

  /// The line is dead: nothing sent arrives, and nobody answers a goodbye.
  bool dead = false;
  bool closeAsked = false;

  bool get live => handshake.isCompleted && !closeAsked && !incoming.isClosed;

  void _finishClose() {
    if (dead || closed.isCompleted) return;
    closed.complete();
    incoming.close();
  }

  void says(Map<String, dynamic> message) => incoming.add(jsonEncode(message));

  @override
  Future<void> get ready => handshake.future;
  @override
  Stream<dynamic> get stream => incoming.stream;
  @override
  late final WebSocketSink sink = _Sink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sink implements WebSocketSink {
  _Sink(this.channel);
  final _Channel channel;

  @override
  void add(dynamic data) {
    channel.sent.add(data as String);
    channel.onSent?.call(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) => stream.forEach(add);
  @override
  Future<void> get done => channel.closed.future;
  @override
  Future<void> close([int? closeCode, String? closeReason]) {
    channel.closeAsked = true;
    channel.handshake.future.then((_) => channel._finishClose(), onError: (_) {});
    return channel.closed.future;
  }
}

void main() {
  late List<_Channel> channels;
  late JellyfinWebSocket socket;
  late List<Map<String, dynamic>> heard;

  setUp(() {
    channels = [];
    heard = [];
    socket = JellyfinWebSocket(
      serverUrl: 'https://jellyfin.example',
      token: 'token',
      deviceId: 'device',
      open: (uri, {headers = const {}}) {
        final channel = _Channel();
        channels.add(channel);
        return channel;
      },
    );
    socket.messages.listen(heard.add);
  });

  test('a reconnect while the first handshake is slow leaves one socket, and one of every message', () {
    fakeAsync((async) {
      socket.connect();
      async.elapse(const Duration(seconds: 1));
      socket.forceReconnect();
      async.flushMicrotasks();
      expect(channels, hasLength(2), reason: 'not held up by the handshake it gave up on');

      channels[0].handshake.complete();
      async.elapse(const Duration(seconds: 3));
      channels[1].handshake.complete();
      async.elapse(const Duration(minutes: 2));

      expect(channels, hasLength(2));
      expect(channels[0].live, isFalse);
      expect(channels[1].live, isTrue);
      expect(socket.currentState, WebSocketConnectionState.connected);
      channels[1].says({'MessageType': 'LibraryChanged'});
      async.flushMicrotasks();
      expect(heard, hasLength(1));
    });
  });

  test('asked for while waiting for the next try, it connects at once', () {
    fakeAsync((async) {
      socket.connect();
      channels[0].handshake.completeError(Exception('refused'));
      async.flushMicrotasks();
      expect(socket.currentState, WebSocketConnectionState.reconnecting);

      socket.revive();
      async.flushMicrotasks();
      expect(channels, hasLength(2));
      channels[1].handshake.complete();
      async.elapse(const Duration(minutes: 1));
      expect(socket.currentState, WebSocketConnectionState.connected);
      expect(channels, hasLength(2));
    });
  });

  test('asked for while a handshake has just begun, that one is waited for; an old one is not', () {
    fakeAsync((async) {
      socket.connect();
      async.elapse(const Duration(seconds: 1));
      socket.revive();
      async.flushMicrotasks();
      expect(channels, hasLength(1));

      async.elapse(const Duration(seconds: 3));
      socket.revive();
      async.flushMicrotasks();
      expect(channels, hasLength(2));
    });
  });

  test('a server that stays away is a warning once, and again after it was back', () {
    fakeAsync((async) {
      Logger.root.level = Level.ALL;
      final warnings = <String>[];
      final records = Logger('WebSocket').onRecord.listen((record) {
        if (record.level >= Level.WARNING) warnings.add(record.message);
      });
      void fail() {
        channels.last.handshake.completeError(Exception('refused'));
        async.elapse(const Duration(seconds: 31));
      }

      socket.connect();
      for (var i = 0; i < 5; i++) {
        fail();
      }
      expect(channels.length, greaterThan(5), reason: 'it goes on trying');
      expect(warnings, hasLength(1));

      channels.last.handshake.complete();
      async.flushMicrotasks();
      channels.last.incoming.close();
      async.elapse(const Duration(seconds: 3));
      fail();
      fail();
      expect(warnings, hasLength(2));
      records.cancel();
    });
  });

  test('a handshake nobody answers is given up on and tried again', () {
    fakeAsync((async) {
      socket.connect();
      async.elapse(kSocketHandshakeTimeout + reconnectDelay(0));
      expect(channels, hasLength(2));
      channels[1].handshake.complete();
      async.flushMicrotasks();
      expect(socket.currentState, WebSocketConnectionState.connected);
    });
  });

  test('closing it during the handshake is done at once, and it stays closed', () {
    fakeAsync((async) {
      socket.connect();
      async.flushMicrotasks();
      var disposed = false;
      socket.dispose().then((_) => disposed = true);
      async.flushMicrotasks();
      expect(disposed, isTrue);
      channels[0].handshake.complete();
      async.elapse(const Duration(minutes: 2));
      expect(channels, hasLength(1));
      expect(socket.currentState, WebSocketConnectionState.disconnected);
    });
  });

  group('a connection that says nothing any more', () {
    /// Connected, the server answering every keep-alive while [answers].
    void connected(FakeAsync async, bool Function() answers) {
      socket.connect();
      final channel = channels.last;
      channel.handshake.complete();
      async.flushMicrotasks();
      channel.says({'MessageType': 'ForceKeepAlive', 'Data': 60});
      channel.onSent = (message) {
        if (answers()) channel.says({'MessageType': 'KeepAlive'});
      };
    }

    test('is opened anew within two minutes', () {
      fakeAsync((async) {
        var answers = true;
        connected(async, () => answers);
        async.elapse(const Duration(minutes: 5));
        expect(channels, hasLength(1));

        answers = false;
        channels[0].dead = true;
        async.elapse(const Duration(seconds: 100));
        expect(channels.length, greaterThan(1));
      });
    });

    test('is kept when the server never answered a keep-alive to begin with', () {
      fakeAsync((async) {
        connected(async, () => false);
        async.elapse(const Duration(hours: 1));
        expect(channels, hasLength(1));
        expect(channels[0].sent, hasLength(120));
      });
    });

    test('is kept when the server still answers after a gap', () {
      fakeAsync((async) {
        var answers = true;
        connected(async, () => answers);
        async.elapse(const Duration(seconds: 31));
        answers = false;
        async.elapse(const Duration(seconds: 58));
        answers = true;
        async.elapse(const Duration(minutes: 5));
        expect(channels, hasLength(1));
        expect(socket.currentState, WebSocketConnectionState.connected);
      });
    });
  });

  test('a connection that drops is tried again once', () {
    fakeAsync((async) {
      socket.connect();
      channels[0].handshake.complete();
      async.flushMicrotasks();
      // As a broken connection does: the error, then the end.
      channels[0].incoming.addError(Exception('reset'));
      channels[0].incoming.close();
      async.elapse(reconnectDelay(0));
      expect(channels, hasLength(2));
    });
  });
}
