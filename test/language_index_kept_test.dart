// The language index on disk: a look that finds nothing changed writes when it
// looked, not every title again.

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/language_index_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class _OpenApi implements JellyfinOpenApi {
  /// What the server says changed since the last look.
  List<BaseItemDto> changed = const [];

  /// A show whose episode cannot be read.
  String? broken;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #usersUserIdItemsGet) return super.noSuchMethod(invocation);
    final ids = invocation.namedArguments[#ids] as List<String>?;
    final show = invocation.namedArguments[#parentId] as String?;
    if (show != null && show == broken) throw Exception('away');
    final items = show != null
        ? [_film('$show-1', 'eng')]
        : ids == null
        ? changed
        : [for (final id in ids) _film(id, 'eng')];
    return Future<Response<BaseItemDtoQueryResult>>.value(
      Response(http.Response('', 200), BaseItemDtoQueryResult(items: items)),
    );
  }
}

BaseItemDto _film(String id, String language) => BaseItemDto(
  id: id,
  type: BaseItemKind.movie,
  mediaStreams: [MediaStream(type: MediaStreamType.audio, language: language)],
);

class _Service implements JellyService {
  _Service(this.api);

  @override
  final JellyfinOpenApi api;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends JellyApi {
  _Api(this.api);
  final JellyfinOpenApi api;
  @override
  JellyService build() => _Service(api);
}

class _SignedIn extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'someone',
    id: 'user',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late _OpenApi api;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('language_index_test');
    api = _OpenApi();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });

  tearDown(() => folder.delete(recursive: true));

  /// The index as a new session has it.
  ProviderContainer session() {
    final container = ProviderContainer(
      overrides: [
        jellyApiProvider.overrideWith(() => _Api(api)),
        userProvider.overrideWith(_SignedIn.new),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  File titles() => folder.listSync().whereType<File>().singleWhere((file) => file.path.endsWith('.json'));

  test('nothing changed: the titles are not written again, and the next session still knows when it looked', () async {
    final first = session();
    final index = first.read(languageIndexProvider.notifier);
    await index.ensure([(id: 'film', series: false)]);
    final written = titles().readAsStringSync();
    final held = first.read(languageIndexProvider);

    await index.refresh(force: true);
    expect(titles().readAsStringSync(), written);
    final looked = first.read(languageIndexProvider);
    expect(looked.builtAt!.isBefore(held.builtAt!), isFalse);
    expect(identical(looked.items, held.items), isTrue, reason: 'nothing to work out again');

    final second = session();
    await second.read(languageIndexProvider.notifier).refresh();
    expect(second.read(languageIndexProvider).entryFor('film')?.original, 'en');
    expect(second.read(languageIndexProvider).builtAt!.isBefore(looked.builtAt!), isFalse);
  });

  test('a title that changed is written', () async {
    final index = session().read(languageIndexProvider.notifier);
    await index.ensure([(id: 'film', series: false)]);
    api.changed = [_film('film', 'jpn')];
    await index.refresh(force: true);
    expect(LanguageIndex.decode(titles().readAsStringSync()).entryFor('film')?.original, 'ja');
  });

  test('many shows are taken in together, not one by one', () async {
    final container = session();
    final shows = [for (var i = 0; i < 300; i++) 'show$i'];
    var changes = 0;
    container.listen(languageIndexProvider.select((index) => index.series), (_, _) => changes++);
    await container.read(languageIndexProvider.notifier).ensure([for (final id in shows) (id: id, series: true)]);

    final index = container.read(languageIndexProvider);
    expect(index.countsFor(shows).audio, {'en': 300});
    expect(changes, lessThan(20));
    expect(LanguageIndex.decode(titles().readAsStringSync()).series, hasLength(300));
  });

  test('what was read before a request failed is there', () async {
    final container = session();
    api.broken = 'show2';
    await container.read(languageIndexProvider.notifier).ensure([
      for (final id in ['show0', 'show1', 'show2']) (id: id, series: true),
    ]);
    expect(container.read(languageIndexProvider).series, {'show0', 'show1'});
  });

  test('the counts of a list are worked out once', () {
    final index = LanguageIndex(items: const {'film': LanguageEntry(original: 'fr', audio: {'fr'})});
    final ids = ['film'];
    final counts = index.countsFor(ids);
    expect(counts.audio, {'fr': 1});
    expect(identical(index.countsFor(ids).audio, counts.audio), isTrue);
    expect(identical(index.checkedAt(DateTime(2026)).countsFor(ids).audio, counts.audio), isTrue);
    expect(index.countsFor(['other']).audio, isEmpty);
  });
}
