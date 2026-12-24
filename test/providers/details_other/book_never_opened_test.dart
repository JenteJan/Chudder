// A book closed before it was all here keeps the page it was read to: the
// server is not told it was closed on its first one.

import 'dart:async';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/book_viewer_provider.dart';
import 'package:chudder/providers/service_provider.dart';

class _Server implements JellyService {
  final closedAt = <int?>[];

  @override
  Future<Response> sessionsPlayingStoppedPost({required PlaybackStopInfo? body}) async {
    closedAt.add(body?.positionTicks);
    throw StateError('nothing to answer');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _Api extends JellyApi {
  _Api(this.server);
  final JellyService server;

  @override
  JellyService build() => server;
}

void main() {
  test('closed while it is still coming in, or never opened', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final server = _Server();
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(server))]);
    addTearDown(container.dispose);
    final viewer = container.read(bookViewerProvider.notifier);

    unawaited(viewer.fetchBook(BookModel.fromBaseDto(const BaseItemDto(id: 'book', name: 'Book'), null)));
    await viewer.stopPlayback();

    expect(server.closedAt, isEmpty);
  });
}
