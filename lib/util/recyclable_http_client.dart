import 'dart:async';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/util/pooled_http_client_stub.dart'
    if (dart.library.io) 'package:chudder/util/pooled_http_client_io.dart';

/// An [http.Client] whose connection pool can be thrown away.
///
/// After a network drop the pooled keep-alive sockets are dead, but the pool
/// doesn't know: the next request grabs one, writes into the void, and waits
/// out a ~20s OS timeout before anything works again — which is why the app
/// stayed unusable long after the offline banner cleared. Recycling swaps in
/// a fresh inner client (fresh pool) while every ChopperClient holding this
/// wrapper keeps working untouched.
class RecyclableHttpClient extends http.BaseClient {
  RecyclableHttpClient([http.Client Function() create = createPooledHttpClient, this._answerLimit])
    : _create = create {
    _inner = _create();
  }

  final http.Client Function() _create;
  late http.Client _inner;
  DateTime _innerSince = clock.now();

  /// How long a request may wait for its answer to begin; null for as long as
  /// it takes. Only for requests that can be sent twice: halfway, the request
  /// is sent once more on a fresh connection, beside the first, and whichever
  /// is answered first counts. The connection may be dead without anything
  /// saying so, but the server may also just be slow, and then nothing is lost.
  final Duration? Function(http.BaseRequest request)? _answerLimit;

  final Set<_WaitingRequest> _waiting = {};

  /// How long a request waits before the pool being retired, or a refresh that
  /// joins it, has it sent again.
  static const askAgainAfter = Duration(seconds: 10);

  /// Replace the inner client, dropping every pooled connection.
  ///
  /// With [abortInFlight] off the requests already under way are left to
  /// finish on the old client, and only its idle connections go. That is the
  /// one to use when the network is probably still the same - coming back to
  /// the app - where cutting them off failed the very requests the screen
  /// being returned to had just sent.
  void recycle({bool abortInFlight = true}) {
    final Object old = _inner;
    _inner = _create();
    _innerSince = clock.now();
    if (abortInFlight) {
      // Those left on a client retired earlier as well.
      for (final request in _waiting.toList()) {
        request.fail(http.ClientException('Connection closed', request.url));
      }
    } else if (_waiting.isNotEmpty) {
      Timer(askAgainAfter, askAgain);
    }
    if (!abortInFlight && old is RetirableClient) {
      old.retire();
    } else {
      (old as http.Client).close();
    }
  }

  /// Sends the requests that have waited [askAgainAfter] for an answer once
  /// more, beside the ones under way. Only those with a limit.
  void askAgain() {
    final now = clock.now();
    for (final request in _waiting.toList()) {
      if (now.difference(request.sentAt) >= askAgainAfter) _askAgain(request);
    }
  }

  void _askAgain(_WaitingRequest request) {
    if (!request.canAskAgain) return;
    // The pool's idle connections are as suspect as the one it waits on.
    final Object old = _inner;
    if (old is RetirableClient && !_innerSince.isAfter(request.sentAt)) {
      _inner = _create();
      _innerSince = clock.now();
      old.retire();
    }
    request.ask(_inner);
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final limit = _answerLimit?.call(request);
    final cutOffBySender = switch (request) {
      http.Abortable(:final abortTrigger) => abortTrigger != null,
      _ => false,
    };
    if (limit == null || request is! http.Request || cutOffBySender) return _inner.send(request);
    final waiting = _WaitingRequest(request, limit, _askAgain);
    _waiting.add(waiting);
    waiting.ask(_inner);
    return waiting.answer.whenComplete(() => _waiting.remove(waiting));
  }
}

/// A request until its answer begins, which may be under way more than once.
class _WaitingRequest {
  _WaitingRequest(this._request, Duration limit, void Function(_WaitingRequest request) askAgain) {
    // One after the other: waking from sleep past both, the second request
    // still gets its half.
    _timer = Timer(limit ~/ 2, () {
      _timer = Timer(limit ~/ 2, () => fail(TimeoutException('No answer from the server', limit)));
      askAgain(this);
    });
  }

  final http.Request _request;
  final _answer = Completer<http.StreamedResponse>();
  late Timer _timer;

  /// Cuts off each of the requests under way.
  final Set<Completer<void>> _underWay = {};

  int _asked = 0;
  late DateTime sentAt;

  static const _mostAsked = 3;

  Uri get url => _request.url;
  Future<http.StreamedResponse> get answer => _answer.future;
  bool get canAskAgain => !_answer.isCompleted && _asked < _mostAsked;

  void ask(http.Client client) {
    _asked++;
    sentAt = clock.now();
    final cut = Completer<void>();
    _underWay.add(cut);
    final request = http.AbortableRequest(_request.method, url, abortTrigger: cut.future)
      ..headers.addAll(_request.headers)
      ..followRedirects = _request.followRedirects
      ..maxRedirects = _request.maxRedirects
      ..persistentConnection = _request.persistentConnection;
    client.send(request).then(
      (response) {
        _underWay.remove(cut);
        if (_answer.isCompleted) {
          // Closed unread, or it would hold its connection.
          response.stream.listen(null, onError: (Object _) {}).cancel().ignore();
          return;
        }
        _answer.complete(response);
        _end();
      },
      onError: (Object error, StackTrace stackTrace) {
        _underWay.remove(cut);
        // Another may still be answered.
        if (_underWay.isEmpty) fail(error, stackTrace);
      },
    );
  }

  void fail(Object error, [StackTrace? stackTrace]) {
    if (_answer.isCompleted) return;
    _answer.completeError(error, stackTrace);
    _end();
  }

  void _end() {
    _timer.cancel();
    for (final cut in _underWay) {
      cut.complete();
    }
    _underWay.clear();
  }
}

/// A client that can stop taking part without failing what it has in hand.
abstract interface class RetirableClient {
  /// Closes the idle connections now and each busy one as it finishes.
  void retire();
}

/// The one instance the Jellyfin (and Seerr) API stacks are built on, so the
/// connectivity layer can recycle it on reconnect.
final recyclableHttpClient = RecyclableHttpClient(createPooledHttpClient, serverAnswerLimit);

final _accountPath = RegExp(
  r'/(Users/Me|UserViews|QuickConnect/Enabled|System/Configuration|DisplayPreferences/[^/]+)$',
);
final _listPath = RegExp(
  r'/(Items(/[^/]+)?|UserItems/Resume|Shows/NextUp|Shows/[^/]+/(Seasons|Episodes)'
  r'|Genres|Studios|Years|Movies/Recommendations)$',
);

/// How long Jellyfin may take to begin its answer to what Home, the libraries
/// and the pages of items are made of. Anything not named here has no limit:
/// what is written, and what can be slow for a good reason, such as playback
/// info, subtitles, pictures and files.
Duration? serverAnswerLimit(http.BaseRequest request) {
  if (request.method != 'GET') return null;
  final path = request.url.path;
  if (_accountPath.hasMatch(path)) return const Duration(minutes: 1);
  // A big library on a slow machine, with its disk asleep.
  if (_listPath.hasMatch(path)) return const Duration(minutes: 3);
  return null;
}
