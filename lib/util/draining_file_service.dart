import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'package:chudder/util/recyclable_http_client.dart';

/// The image caches' downloader, which lets go of the connection of a
/// response the cache will not keep.
///
/// The cache manager reads the body of a 200 and takes a 304 as it is; for
/// anything else - a 404 for a picture an item does not have, a 500 - it
/// throws without reading the body. An unread body holds its connection:
/// dart:io keeps it active, socket, buffers and all, waiting for someone to
/// read, and never takes it back into the pool. Every missing picture cost
/// one connection for as long as the app ran: a 70 minute soak ended with 122.
///
/// It downloads over the API's connection pool. Each image cache used to have
/// a client of its own, with dart:io's 15 s idle timeout: a poster burst
/// opened its own ten-odd connections next to the ones the page's requests
/// had just finished with, and the next row a quarter of a minute later
/// opened them all again - a name lookup, a TCP and a TLS handshake each.
/// On the shared pool the posters ride on the page's connections, those stay
/// a minute, and a change of network recycles them with the rest.
class DrainingFileService extends FileService {
  DrainingFileService([FileService? inner])
    : _inner = inner ?? HttpFileService(httpClient: recyclableHttpClient);

  final FileService _inner;

  /// The answers the cache manager reads, or that come without a body.
  static const Set<int> _read = {
    HttpStatus.ok,
    HttpStatus.accepted,
    HttpStatus.notModified,
  };

  @override
  int get concurrentFetches => _inner.concurrentFetches;

  @override
  set concurrentFetches(int value) => _inner.concurrentFetches = value;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final response = await _inner.get(url, headers: headers);
    if (!_read.contains(response.statusCode)) {
      // Read to the end and thrown away: the connection goes back to the
      // pool. An error on the way closes it, which is as good.
      unawaited(response.content.drain<void>().catchError((Object _) {}));
    }
    return response;
  }
}
