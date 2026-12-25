import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/remote_stream.dart';
import 'package:chudder/wrappers/players/local_media_proxy.dart';

void main() {
  group('a conversion as a playlist:', () {
    const url =
        'http://server/videos/1/stream.mkv?VideoCodec=h264,hevc&AudioCodec=aac,mp3&PlaySessionId=p&StartTimeTicks=600&ApiKey=k';

    test('of the whole film, with the picture as it is', () {
      final playlist = Uri.parse(conversionPlaylist(url, videoCodec: 'HEVC', videoLevel: 153)!);
      expect(playlist.path, '/videos/1/master.m3u8');
      expect(playlist.queryParameters, {
        'PlaySessionId': 'p',
        'ApiKey': 'k',
        'VideoCodec': 'hevc',
        'AudioCodec': 'aac',
        'SegmentContainer': 'mp4',
        'MinSegments': '1',
      });
    });

    test('is not for what a Chromecast only plays in a file', () {
      expect(conversionPlaylist(url, videoCodec: 'h264', videoLevel: 42), isNotNull);
      expect(conversionPlaylist(url, videoCodec: 'h264', videoLevel: 51), isNull);
      expect(conversionPlaylist(url, videoCodec: 'vp9'), isNull);
      expect(conversionPlaylist(url, videoCodec: null), isNull);
      final dolby = url.replaceFirst('aac,mp3', 'eac3,ac3,aac');
      expect(conversionPlaylist(dolby, videoCodec: 'hevc'), isNull);
      final other = url.replaceFirst('stream.mkv', 'stream.mp4');
      expect(conversionPlaylist(other, videoCodec: 'hevc'), isNull);
    });
  });

  test('a playlist read elsewhere names the pieces by their full address', () {
    final text = LocalMediaProxy.playlistFrom(
      '#EXTM3U\r\n#EXT-X-MAP:URI="hls1/main/-1.mp4?ApiKey=k",X=1\r\n#EXTINF:6,\r\nhls1/main/0.mp4?ApiKey=k\r\n',
      Uri.parse('https://server/base/videos/1/main.m3u8?ApiKey=k'),
      inner: 'main.m3u8?t=1',
    );
    expect(
      text,
      '#EXTM3U\n#EXT-X-MAP:URI="https://server/base/videos/1/hls1/main/-1.mp4?ApiKey=k",X=1\n#EXTINF:6,\n'
      'https://server/base/videos/1/hls1/main/0.mp4?ApiKey=k\n',
    );
    final master = LocalMediaProxy.playlistFrom(
      '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?ApiKey=k',
      Uri.parse('https://server/videos/1/master.m3u8'),
      inner: 'main.m3u8?t=1',
    );
    expect(master, isNot(contains('ApiKey')));
    expect(master, endsWith('main.m3u8?t=1'));
  });

  group('the playlist is given', () {
    late HttpServer server;
    late LocalMediaProxy proxy;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.write(
          switch (request.uri.pathSegments.last) {
            'master.m3u8' => '#EXTM3U\nmain.m3u8?ApiKey=k\n',
            'main.m3u8' => '#EXTM3U\nhls1/main/0.mp4?a=1&ApiKey=k\n',
            _ => 'piece of ${request.uri}',
          },
        );
        await request.response.close();
      });
      proxy = LocalMediaProxy();
      addTearDown(() async {
        await proxy.stop();
        await server.close(force: true);
      });
    });

    Future<(int, String)> ask(String url) async {
      final request = await HttpClient().getUrl(Uri.parse(url).replace(host: '127.0.0.1'));
      final answer = await request.close();
      return (answer.statusCode, await utf8.decodeStream(answer));
    }

    Future<String> hand({String? renderer, bool fromServer = true}) async {
      final film = 'http://127.0.0.1:${server.port}/master.m3u8?ApiKey=k';
      final served = Uri.parse((await proxy.start(film))!);
      proxy.playlistUpstreamUrl = film;
      return proxy.playlistUrlFor(served, renderer: renderer, fromServer: fromServer);
    }

    test('to the television it is for, piece by piece from the server', () async {
      final url = await hand(renderer: '127.0.0.1');
      expect(url, isNot(contains('ApiKey')));
      final (status, master) = await ask(url);
      expect((status, master.contains('ApiKey')), (200, false));
      final (_, film) = await ask(Uri.parse(url).resolve(LineSplitter.split(master).last).toString());
      expect(film, contains('http://127.0.0.1:${server.port}/hls1/main/0.mp4?a=1&ApiKey=k'));
      expect(proxy.playlistGiven, isTrue);
    });

    test('with its pieces through here, and the sign-in in none of it', () async {
      final url = await hand(fromServer: false);
      final (_, master) = await ask(url);
      final main = Uri.parse(url).resolve(LineSplitter.split(master).last);
      final (_, film) = await ask('$main');
      final piece = LineSplitter.split(film).last;
      expect('$master$film', isNot(contains('ApiKey')));
      expect(film, isNot(contains('${server.port}')));
      expect(await ask('${main.resolve(piece)}'), (200, 'piece of /hls1/main/0.mp4?a=1&ApiKey=k'));
      expect(proxy.delivered, isTrue);
      for (final other in ['../users', '/Users/Me', 'hls1/../../users', 'http://127.0.0.1:1/hls1/x', 'main.m3u8']) {
        final asked = main.resolve('piece?of=${Uri.encodeQueryComponent(other)}');
        expect((await ask('$asked')).$1, 404, reason: other);
      }
    });

    test('and to nobody else who learned its address', () async {
      final (status, text) = await ask(await hand(renderer: '10.0.0.7'));
      expect((status, text), (404, ''));
      expect(proxy.playlistGiven, isFalse);
    });

    test('nor for the film after it', () async {
      final url = await hand();
      await proxy.start('http://127.0.0.1:${server.port}/other.mkv');
      expect((await ask(url)).$1, 404);
    });
  });
}
