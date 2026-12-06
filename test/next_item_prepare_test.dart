import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/playback/next_item_prepare.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

Duration _min(num minutes) => Duration(seconds: (minutes * 60).round());

void main() {
  group('nextItemIsDue', () {
    test('in the last two minutes of an episode', () {
      expect(nextItemIsDue(position: _min(40), duration: _min(42.5)), isFalse);
      expect(nextItemIsDue(position: _min(40.6), duration: _min(42.5)), isTrue);
    });

    test('from the start of the credits, where the next-up card shows', () {
      expect(
        nextItemIsDue(
          position: _min(100),
          duration: _min(110),
          creditsStart: _min(101),
        ),
        isFalse,
      );
      expect(
        nextItemIsDue(
          position: _min(101),
          duration: _min(110),
          creditsStart: _min(101),
        ),
        isTrue,
      );
    });

    test(
      'never in the first half, so a short item does not set up the next as it starts',
      () {
        expect(nextItemIsDue(position: _min(0.5), duration: _min(3)), isFalse);
        expect(nextItemIsDue(position: _min(1.6), duration: _min(3)), isTrue);
        // Credits marked in the first half are no reason either.
        expect(
          nextItemIsDue(
            position: _min(10),
            duration: _min(40),
            creditsStart: _min(5),
          ),
          isFalse,
        );
      },
    );

    test(
      'not before the player knows where it is or how long the item runs',
      () {
        expect(
          nextItemIsDue(position: Duration.zero, duration: _min(1)),
          isFalse,
        );
        expect(
          nextItemIsDue(position: _min(1), duration: Duration.zero),
          isFalse,
        );
      },
    );
  });

  group('PreparedNextItem', () {
    const key = (currentId: 'e1', nextId: 'e2', audio: 1, subtitle: -1);
    final at = DateTime(2026, 12, 7, 1);

    test(
      'is used for going on to the item it was made for, with the tracks it was made from',
      () {
        final prepared = PreparedNextItem<String>(
          key: key,
          model: Future.value('model'),
          at: at,
        );
        expect(
          prepared.takeFor(key, now: at.add(const Duration(minutes: 2))),
          isNotNull,
        );
        expect(
          prepared.takeFor((
            currentId: 'e1',
            nextId: 'e3',
            audio: 1,
            subtitle: -1,
          ), now: at),
          isNull,
        );
        // Another audio track picked since: the next item's would be picked from it.
        expect(
          prepared.takeFor((
            currentId: 'e1',
            nextId: 'e2',
            audio: 2,
            subtitle: -1,
          ), now: at),
          isNull,
        );
      },
    );

    test('goes stale after a quarter of an hour', () {
      final prepared = PreparedNextItem<String>(
        key: key,
        model: Future.value('model'),
        at: at,
      );
      expect(
        prepared.takeFor(key, now: at.add(const Duration(minutes: 16))),
        isNull,
      );
    });
  });

  group('demuxerCacheReachedEnd', () {
    test('reads mpv\'s cache state', () {
      expect(
        demuxerCacheReachedEnd(
          '{"cache-end":89.965,"reader-pts":62.6,"eof":true,"underrun":false,"idle":true,"total-bytes":47247}',
        ),
        isTrue,
      );
      expect(
        demuxerCacheReachedEnd('{"cache-end":61.8,"eof":false,"idle":false}'),
        isFalse,
      );
      expect(demuxerCacheReachedEnd(null), isFalse);
      expect(demuxerCacheReachedEnd(''), isFalse);
    });
  });
}
