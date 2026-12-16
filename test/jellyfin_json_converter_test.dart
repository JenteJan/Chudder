import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:chopper/chopper.dart' as chopper;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/jellyfin/client_mapping.dart';
import 'package:chudder/jellyfin/item_summary.dart';
import 'package:chudder/jellyfin/jellyfin_json_converter.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';

const _json = {'content-type': 'application/json; charset=utf-8'};

/// The generated client over [handler], as the app builds it.
JellyfinOpenApi _api(Future<http.Response> Function(http.Request request) handler) => JellyfinOpenApi.create(
  httpClient: MockClient(handler),
  converter: const FladderJsonConverter(),
  baseUrl: Uri.parse('https://jellyfin.example.test'),
);

http.Response _bytes(List<int> body, {int status = 200, Map<String, String> headers = _json}) =>
    http.Response.bytes(body, status, headers: headers);

String _items(List<Object?> items) => jsonEncode({'Items': items, 'TotalRecordCount': items.length});

void main() {
  setUpAll(() {
    generatedMapping.putIfAbsent(BaseItemDtoQueryResult, () => BaseItemDtoQueryResult.fromJsonFactory);
    generatedMapping.putIfAbsent(BaseItemDto, () => BaseItemDto.fromJsonFactory);
  });

  group('FladderJsonConverter', () {
    test('parses UTF-8 bodies from the bytes, whatever the charset says', () async {
      for (final headers in [
        _json,
        {'content-type': 'application/json'},
        {'content-type': 'text/plain'},
      ]) {
        final api = _api(
          (_) async => _bytes(
            utf8.encode(
              _items([
                {'Id': 'a', 'Name': 'Amélie – 日本'},
              ]),
            ),
            headers: headers,
          ),
        );
        final response = await api.usersUserIdItemsGet(userId: 'u');
        expect(response.body!.items!.single.name, 'Amélie – 日本', reason: '$headers');
      }
    });

    test('a large body is parsed off the UI thread and reads the same', () async {
      final items = [
        for (var i = 0; i < 2000; i++) {'Id': 'id$i', 'Name': 'Film $i – 日本', 'Overview': 'x' * 120},
      ];
      final body = utf8.encode(_items(items));
      expect(body.length, greaterThan(kJsonOffThreadBytes));
      final api = _api((_) async => _bytes(body));
      final response = await api.usersUserIdItemsGet(userId: 'u');
      expect(response.body!.items, hasLength(2000));
      expect(response.body!.items![1999].name, 'Film 1999 – 日本');
    });

    test('a large body that is not JSON comes back as its text', () async {
      final text = 'not json ' * 40000;
      final response = chopper.Response<String>(http.Response(text, 200), text);
      expect(await decodeJsonBodyOffThread(response), text);
    });

    test('a body that is not UTF-8 is read by the charset it declares', () async {
      final api = _api(
        (_) async => _bytes(
          latin1.encode(
            _items([
              {'Id': 'a', 'Name': 'Amélie'},
            ]),
          ),
          headers: {'content-type': 'application/json; charset=iso-8859-1'},
        ),
      );
      final response = await api.usersUserIdItemsGet(userId: 'u');
      expect(response.body!.items!.single.name, 'Amélie');
    });

    test('an empty body is no body, not an error', () async {
      final api = _api((_) async => _bytes(const [], status: 204));
      final response = await api.usersUserIdItemsGet(userId: 'u');
      expect(response.isSuccessful, isTrue);
      expect(response.body, isNull);
    });

    test('a failure keeps what the server said', () async {
      final api = _api((_) async => _bytes(utf8.encode('Item not found'), status: 404));
      final response = await api.usersUserIdItemsGet(userId: 'u');
      expect(response.isSuccessful, isFalse);
      expect(response.error, 'Item not found');
      expect(response.body, isNull);
    });

    test('text is handed on as text, and JSON that is not a model as JSON', () {
      final response = chopper.Response(_bytes(utf8.encode('not json')), 'not json');
      expect(decodeJsonBody(response), 'not json');
      expect(decodeJsonBody(chopper.Response(_bytes(utf8.encode('[1,2]')), '[1,2]')), [1, 2]);
    });
  });

  group('withRawBody', () {
    test('hands back the bytes of the one response, undecoded', () async {
      final body = _items([
        {'Id': 'a', 'Name': 'One', 'Type': 'Movie'},
      ]);
      final api = _api((_) async => _bytes(utf8.encode(body)));
      final (response, bytes) = await withRawBody(() => api.usersUserIdItemsGet(userId: 'u'));
      expect(response.isSuccessful, isTrue);
      expect(response.body, isNull);
      expect(utf8.decode(bytes!), body);

      // Outside it, the same client decodes as ever.
      expect((await api.usersUserIdItemsGet(userId: 'u')).body!.items!.single.name, 'One');
    });

    test('a failure comes back converted, with no bytes', () async {
      final api = _api((_) async => _bytes(utf8.encode('{"error":"boom"}'), status: 500));
      final (response, bytes) = await withRawBody(() => api.usersUserIdItemsGet(userId: 'u'));
      expect(bytes, isNull);
      expect(response.isSuccessful, isFalse);
      expect(() => response.bodyOrThrow, throwsA(anything));
    });
  });

  group('parseItemSummaries', () {
    final body = Uint8List.fromList(
      utf8.encode(
        _items([
          {'Id': 'm1', 'Name': 'Amélie', 'Type': 'Movie', 'RunTimeTicks': 1},
          {'Id': 's1', 'Name': 'A Show', 'Type': 'Series'},
          {'Id': 'x1', 'Name': null, 'Type': 'SomethingNew'},
          {'Name': 'No id'},
          {'Id': '', 'Name': 'Empty id'},
          'not an item',
        ]),
      ),
    );

    const expected = [
      ItemSummary(id: 'm1', name: 'Amélie', type: BaseItemKind.movie),
      ItemSummary(id: 's1', name: 'A Show', type: BaseItemKind.series),
      ItemSummary(id: 'x1', name: ''),
    ];

    test('reads the id, name and kind of each item', () {
      expect(parseItemSummaries(body), expected);
    });

    test('on a background isolate, the same', () async {
      expect(await compute(parseItemSummaries, body), expected);
    });

    test('what the generated client makes of the same body, read the same way', () {
      // Without the entry that is not an item, which the generated client cannot read at all.
      final map = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      final dto = BaseItemDtoQueryResult.fromJson({...map, 'Items': (map['Items'] as List).whereType<Map>().toList()});
      expect(dto.items!.where((item) => item.id?.isNotEmpty == true).map(ItemSummary.fromDto).toList(), expected);
    });

    test('anything else is no items', () {
      expect(parseItemSummaries(Uint8List.fromList(utf8.encode('[]'))), isEmpty);
      expect(parseItemSummaries(Uint8List.fromList(utf8.encode('{"Items":3}'))), isEmpty);
    });

    test('malformed UTF-8 is read as far as it goes', () {
      final bytes = Uint8List.fromList([...utf8.encode('{"Items":[{"Id":"a","Name":"x'), 0xff, ...utf8.encode('"}]}')]);
      expect(parseItemSummaries(bytes), const [ItemSummary(id: 'a', name: 'x�')]);
    });
  });
}
