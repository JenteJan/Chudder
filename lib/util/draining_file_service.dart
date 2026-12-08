import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// The image caches' downloader, which lets go of the connection of a
/// response the cache will not keep.
///
/// The cache manager reads the body of a 200 and takes a 304 as it is; for
/// anything else - a 404 for a picture an item does not have, a 500 - it
/// throws without reading the body. An unread body holds its connection:
/// dart:io keeps it active, socket, buffers and all, waiting for someone to
/// read, and never takes it back into the pool. Every missing picture cost
/// one connection for as long as the app ran: a 70 minute soak ended with 122.
class DrainingFileService extends FileService {
  DrainingFileService([FileService? inner])
    : _inner = inner ?? HttpFileService();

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
