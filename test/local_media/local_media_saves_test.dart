// Matching a library writes it once at the end, not after every file: the
// library is stored whole, and a save per match made a big one crawl.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_matcher.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/shared_provider.dart';

import '../dpad/dpad_fakes.dart';

/// Answers every library search with a film of the query's name, each one
/// only when [release] is called for it.
class _HeldApi implements LocalMatchApi {
  final _waiting = <Completer<void>>[];
  int asked = 0;

  /// Lets the oldest waiting search answer.
  void release() => _waiting.removeAt(0).complete();

  @override
  bool get canSearchRemote => false;

  @override
  Future<List<LocalEpisodeCandidate>> libraryEpisodes(String seriesId, {int? season}) async => const [];

  @override
  Future<List<LocalMatchCandidate>> searchLibrary(String query, {required bool series}) async {
    if (series) return const [];
    asked++;
    final gate = Completer<void>();
    _waiting.add(gate);
    await gate.future;
    return [LocalMatchCandidate(source: LocalMatchSource.library, id: 'id-$query', name: query, isSeries: false)];
  }

  @override
  Future<List<LocalMatchCandidate>> searchRemote(String query, {int? year, required bool series}) async => const [];
}

void main() {
  late SharedPreferences prefs;
  late _HeldApi api;
  late ProviderContainer container;

  setUp(() async {
    final entries = [
      for (final name in ['Sintel', 'Tears of Steel', 'Cosmos Laundromat'])
        LocalMediaEntry(path: '/films/$name.mkv', addedAt: DateTime(2026), folder: '/films'),
    ];
    SharedPreferences.setMockInitialValues({
      localMediaLibraryKey: jsonEncode({
        'folders': ['/films'],
        'entries': entries.map((entry) => entry.toJson()).toList(),
      }),
    });
    prefs = await SharedPreferences.getInstance();
    api = _HeldApi();
    container = ProviderContainer(
      overrides: [
        ...playerFakes,
        sharedPreferencesProvider.overrideWithValue(prefs),
        localMatchApiProvider.overrideWithValue(api),
      ],
    );
  });

  int storedMatches() => ((jsonDecode(prefs.getString(localMediaLibraryKey)!) as Map)['entries'] as List)
      .where((entry) => (entry as Map)['matches'] != null)
      .length;

  test('matches are written once matching is done, not one by one', () async {
    addTearDown(container.dispose);
    final matching = container.read(localMediaProvider.notifier).matchAll();
    await pumpEventQueue();
    expect(api.asked, 3);

    api.release();
    await pumpEventQueue();
    // In the state at once, on disk later.
    final userId = container.read(localMediaProvider).entries.first.matches.keys.single;
    expect(container.read(localMediaProvider).entries.where((e) => e.matchFor(userId) != null), hasLength(1));
    expect(storedMatches(), 0);

    api
      ..release()
      ..release();
    await matching;
    expect(storedMatches(), 3);
  });

  test('a match held back is written when the library goes away', () async {
    unawaited(container.read(localMediaProvider.notifier).matchAll());
    await pumpEventQueue();
    api.release();
    await pumpEventQueue();
    expect(storedMatches(), 0);

    container.dispose();
    expect(storedMatches(), 1);
  });
}
