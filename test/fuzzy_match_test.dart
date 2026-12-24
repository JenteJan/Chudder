import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/fuzzy_match.dart';

void main() {
  test('a substring is the server\'s job and scores highest', () {
    expect(fuzzyScore("Inglourious Basterds", "basterds"), 1);
  });

  test('a misspelling the server would miss still matches', () {
    expect(fuzzyScore("Inglourious Basterds", "inglorious"), greaterThan(0));
    expect(fuzzyScore("The Shawshank Redemption", "shawshenk"), greaterThan(0));
    expect(fuzzyScore("Interstellar", "intersteller"), greaterThan(0));
  });

  test('a transposition is one mistake, not two', () {
    expect(fuzzyScore("The Matrix", "teh matrix"), greaterThan(0));
  });

  test('a different film is not a near miss', () {
    expect(fuzzyScore("Interstellar", "gladiator"), 0);
    expect(fuzzyScore("The Godfather", "goodfellas"), 0);
    expect(fuzzyScore("Alien", "aliens vs predator"), 0);
  });

  test('one word of a long title can carry the match on its own', () {
    expect(fuzzyScore("Alien: Resurrection", "resurection"), greaterThan(0));
  });

  test('a query too short to be a typo is left to the server', () {
    expect(fuzzyScore("Interstellar", "in"), 0);
    expect(fuzzyScore("Interstellar", "j"), 0);
  });

  test('scoring is stable whichever way round the strings are', () {
    expect(fuzzyScore("Se7en", ""), 0);
    expect(fuzzyScore("", "anything"), 0);
  });

  test('giving up early on a name that is nothing like it changes no score', () {
    int distance(String a, String b) {
      final d = [for (var i = 0; i <= a.length; i++) List<int>.filled(b.length + 1, i)];
      for (var j = 0; j <= b.length; j++) {
        d[0][j] = j;
      }
      for (var i = 1; i <= a.length; i++) {
        for (var j = 1; j <= b.length; j++) {
          d[i][j] = [
            d[i - 1][j] + 1,
            d[i][j - 1] + 1,
            d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
            if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i - 2][j - 2] + 1,
          ].reduce(math.min);
        }
      }
      return d[a.length][b.length];
    }

    final random = math.Random(7);
    String word() => String.fromCharCodes([for (var i = 5 + random.nextInt(8); i > 0; i--) 97 + random.nextInt(2)]);
    var close = 0;
    for (var i = 0; i < 4000; i++) {
      final name = word(), query = word();
      final longest = math.max(name.length, query.length);
      // Lengths this far apart were never looked at any further.
      final tooFar = (name.length - query.length).abs() / longest > 1 - 0.8;
      final closeness = tooFar ? 0.0 : 1 - distance(name, query) / longest;
      final expected = name.contains(query) ? 1.0 : (closeness >= 0.8 ? closeness : 0.0);
      if (expected > 0 && expected < 1) close++;
      expect(fuzzyScore(name, query), closeTo(expected, 1e-9), reason: '$name / $query');
    }
    expect(close, greaterThan(50), reason: 'names that are just close enough are among them');
  });
}
