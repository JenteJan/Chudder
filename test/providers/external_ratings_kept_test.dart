import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/models/external_ratings_model.dart';
import 'package:chudder/providers/external_ratings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';

const ExternalRatingsRequest _request = (tmdbId: null, imdbId: null, isSeries: false, title: 'A film', year: 2000);

void main() {
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(preferences)]);
  });

  tearDown(() => container.dispose());

  test('a title\'s ratings go with its page and come back at once when it opens again', () async {
    final first = container.listen(externalRatingsProvider(_request), (_, _) {});
    expect(first.read().isLoading, isTrue);
    expect(await container.read(externalRatingsProvider(_request).future), ExternalRatings.empty);

    // The page closes: the provider is let go rather than kept for the session.
    first.close();
    await container.pump();
    expect(container.read(externalRatingsProvider(_request).exists), isFalse);

    // Opened again, the answer is there in the first build, not a frame later.
    final again = container.listen(externalRatingsProvider(_request), (_, _) {});
    expect(again.read().isLoading, isFalse);
    expect(again.read().value, ExternalRatings.empty);
    again.close();
  });
}
