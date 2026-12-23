import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/matroska_start.dart';

// The first bytes of a second of test picture as the server streams it, from
// 0:00 and begun at 19.68 s with the film's own times.
const _plain =
    'GkXfo6NChoEBQveBAULygQRC84EIQoKIbWF0cm9za2FCh4EEQoWBAhhTgGcB/////////xFNm3Sxv4RXtF2vTbuLU6uEFUmpZlOsgaFNu4tTq4'
    'QWVK5rU6yB5E27jFOrhBJUw2dTrIIBwuwBAAAAAAAAYgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUmpZr6/hKauK4kq17GDD0JATYCMTGF2ZjYyLjMuMTAwV0'
    'GMTGF2ZjYyLjMuMTAwc6SQBf6kiPAVekBnvv6QpCx7WRZUrmtA2L+E5yxO564BAAAAAAAAedeBAXPFiME2bP6BW20BnIEAIrWcg3VuZIiBAIaP'
    'Vl9NUEVHNC9JU08vQVZDg4EBI+ODhAJiWgDgkLCBQLqBJJqBAlWwhFW5gQFjoq0B9AAK/+EAGGf0AAqRmyiP8bgIgAAAAwCAAAAZB4kSywEABm'
    'jr48RIRP/4+ACuAQAAAAAAAEfXgQJzxYiy3zf66eiHuJyBACK1nIN1bmSIgQCGhUFfQUFDVqqEAWJO84OBAuGRn4EBtYhA5YiAAAAAAGJkgSBj'
    'ooUSCFblABJUw2dAkL+E3JpP23Nzn2PAgGfImUWjh0VOQ09ERVJEh4xMYXZmNjIuMy4xMDBzc7NjwItjxYjBNmz+gVttAWfIokWjh0VOQ09ERV'
    'JEh5VMYXZjNjIuMTEuMTAwIGxpYngyNjRzc69jwItjxYiy3zf66eiHuGfInkWjh0VOQ09ERVJEh5FMYXZjNjIuMTEuMTAwIGFhYx9DtnVtGL+E'
    'JyGEBOeBAKNFDoEAAIAAAAKtBgX//6ncRem95tlIt5Ys2CDZI+7veDI2NCAtIGNvcmUgMTY1IHIzMjIzIDA0ODBjYjAgLSBILjI2NC9NUEVHLT'
    'QgQVZDIGNvZGVjIC0gQ29weWxlZnQgMjAwMy0yMDI1IC0gaHR0cDovL3d3dy52aWRlb2xhbi5vcmcveDI2NC5odG1sIC0gb3B0aW9uczogY2Fi'
    'YWM9MSByZWY9MyBkZWJsb2NrPTE6MDowIGFuYWx5c2U9MHgzOjB4MTEzIG1lPWhleCBzdWJtZT03IHBzeT0xIHBzeV9yZD0xLjAwOjAuMDAgbW'
    'l4ZWRfcmVmPTEgbWVfcmFuZ2U9MTYgY2hyb21hX21lPTEgdHJlbGxpcz0xIDh4OGRjdD0xIGNxbT0wIGRlYWR6b25lPTIxLDExIGZhc3RfcHNr'
    'aXA9MSBjaHJvbWFfcXBfb2Zmc2V0PTQgdGhyZWFkcz0xIGxvb2thaGVhZF90aHJlYWRzPTEgc2xpY2VkX3RocmVhZHM9MCBucj0wIGRlY2ltYX'
    'RlPTEgaW50ZXJsYWNlZD0wIGJsdXJheV9jb21wYXQ9MCBjb25zdHJhaW5lZF9pbnRyYT0wIGJmcmFtZXM9MyBiX3B5cmFtaWQ9MiBiX2FkYXB0'
    'PTEgYl9iaWFzPTAgZGlyZWN0PTEgd2VpZ2h0Yj0xIG9wZW5fZ29wPTAgd2VpZ2h0cD0yIGtleWludD0yNTAga2V5aW50X21pbj0yNSBzY2VuZW'
    'N1dD00MCBpbnRyYV9yZWZyZXNoPTAgcmNfbG9va2FoZWFkPTQwIHJjPWNyZiBtYnRyZWU9MSBjcmY9MjMuMCBxY29tcD0wLjYwIHFwbWluPTAg'
    'cXBtYXg9NjkgcXBzdGVwPTQgaXBfcmF0aW89MS40MCBhcT0xOjEuMDAAgAAAAlVliIQA39+skkMf/m1wbQCP395u3ZWPKmLAcYA82UCMkoUXqS'
    'ilyWqExLVv7J/t5JHjOPhg02CoBBeR7TptZtovtsflf/BU6ywMXSGFzEj04rlWQYOfKmSIbewOXtIvYQDxKsQ/4dTl/8C4h284gS8CCeMLLW8w'
    'A03r8CZ9DEiD/jdapVYV';

const _film =
    'GkXfo6NChoEBQveBAULygQRC84EIQoKIbWF0cm9za2FCh4EEQoWBAhhTgGcB/////////xFNm3Sxv4RXtF2vTbuLU6uEFUmpZlOsgaFNu4tTq4'
    'QWVK5rU6yB5E27jFOrhBJUw2dTrIIBwuwBAAAAAAAAYgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAFUmpZr6/hOuit3Iq17GDD0JATYCMTGF2ZjYyLjMuMTAwV0'
    'GMTGF2ZjYyLjMuMTAwc6SQSzmKNT6aqAsUhk/9+qOK1BZUrmtA2L+ECZq/la4BAAAAAAAAedeBAXPFiB2ZzNPCg5p9nIEAIrWcg3VuZIiBAIaP'
    'Vl9NUEVHNC9JU08vQVZDg4EBI+ODhAJiWgDgkLCBQLqBJJqBAlWwhFW5gQFjoq0B9AAK/+EAGGf0AAqRmyiP8bgIgAAAAwCAAAAZB4kSywEABm'
    'jr48RIRP/4+ACuAQAAAAAAAEfXgQJzxYj31Gohg61xdZyBACK1nIN1bmSIgQCGhUFfQUFDVqqEAWJO84OBAuGRn4EBtYhA5YiAAAAAAGJkgSBj'
    'ooUSCFblABJUw2dAkL+EvrsB33Nzn2PAgGfImUWjh0VOQ09ERVJEh4xMYXZmNjIuMy4xMDBzc7NjwItjxYgdmczTwoOafWfIokWjh0VOQ09ERV'
    'JEh5VMYXZjNjIuMTEuMTAwIGxpYngyNjRzc69jwItjxYj31Gohg61xdWfInkWjh0VOQ09ERVJEh5FMYXZjNjIuMTEuMTAwIGFhYx9DtnVtGb+E'
    'hqRkEOeCTOCjRQ6BAACAAAACrQYF//+p3EXpvebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NSByMzIyMyAwNDgwY2IwIC0gSC4yNjQvTVBFRy'
    '00IEFWQyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyNSAtIGh0dHA6Ly93d3cudmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNh'
    'YmFjPTEgcmVmPTMgZGVibG9jaz0xOjA6MCBhbmFseXNlPTB4MzoweDExMyBtZT1oZXggc3VibWU9NyBwc3k9MSBwc3lfcmQ9MS4wMDowLjAwIG'
    '1peGVkX3JlZj0xIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9MSA4eDhkY3Q9MSBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0X3Bz'
    'a2lwPTEgY2hyb21hX3FwX29mZnNldD00IHRocmVhZHM9MSBsb29rYWhlYWRfdGhyZWFkcz0xIHNsaWNlZF90aHJlYWRzPTAgbnI9MCBkZWNpbW'
    'F0ZT0xIGludGVybGFjZWQ9MCBibHVyYXlfY29tcGF0PTAgY29uc3RyYWluZWRfaW50cmE9MCBiZnJhbWVzPTMgYl9weXJhbWlkPTIgYl9hZGFw'
    'dD0xIGJfYmlhcz0wIGRpcmVjdD0xIHdlaWdodGI9MSBvcGVuX2dvcD0wIHdlaWdodHA9MiBrZXlpbnQ9MjUwIGtleWludF9taW49MjUgc2Nlbm'
    'VjdXQ9NDAgaW50cmFfcmVmcmVzaD0wIHJjX2xvb2thaGVhZD00MCByYz1jcmYgbWJ0cmVlPTEgY3JmPTIzLjAgcWNvbXA9MC42MCBxcG1pbj0w'
    'IHFwbWF4PTY5IHFwc3RlcD00IGlwX3JhdGlvPTEuNDAgYXE9MToxLjAwAIAAAAJVZYiEAN/frJJDH/5tcG0Aj9/ebt2VjypiwHGAPNlAjJKFF6'
    'kopclqhMS1b+yf7eSR4zj4YNNgqAQXke06bWbaL7bH5X/wVOssDF0hhcxI9OK5VkGDnypkiG3sDl7SL2EA8SrEP+HU5f/AuIdvOIEvAgnjCy1v'
    'MANN6/AmfQxIg/43WqVW';

void main() {
  test('where a conversion begins is read from its first frame', () {
    expect(matroskaStart(base64.decode(_plain))!.inMilliseconds, lessThan(50));
    expect(matroskaStart(base64.decode(_film))!.inMilliseconds, inInclusiveRange(19650, 19700));
  });

  test('bytes that do not reach a frame, or are something else, say nothing', () {
    final head = base64.decode(_film);
    for (var length = 0; length < 200; length++) {
      expect(matroskaStart(Uint8List.sublistView(head, 0, length)), isNull);
    }
    expect(matroskaStart(Uint8List.fromList(utf8.encode('<html>not a film</html>' * 20))), isNull);
  });

  group('asked of the server', () {
    setUp(() => HttpOverrides.global = null);

    Future<String> serve(Future<void> Function(HttpResponse response) answer) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) => answer(request.response));
      return 'http://127.0.0.1:${server.port}/stream.mkv';
    }

    test('in pieces, without waiting for the rest', () async {
      final head = base64.decode(_film);
      final url = await serve((response) async {
        response.bufferOutput = false;
        response.add(head.sublist(0, 100));
        await response.flush();
        response.add(head.sublist(100));
        await response.flush();
      });
      expect((await readConversionStart(url))!.inMilliseconds, inInclusiveRange(19650, 19700));
    });

    test('one that refuses or keeps silent does not hold the cast up', () async {
      final refuses = await serve((response) async {
        response.statusCode = 500;
        await response.close();
      });
      expect(await readConversionStart(refuses), isNull);
      final silent = await serve((response) async {});
      expect(await readConversionStart(silent, limit: const Duration(milliseconds: 200)), isNull);
    });
  });
}
