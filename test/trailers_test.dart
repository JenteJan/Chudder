// Trailers: which links are YouTube videos, what an item carries, and which
// of its trailers a device can open - a television only through the YouTube
// app.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/trailers.dart';

import 'dpad/dpad_fakes.dart';

/// The administrator, who can sign another account in.
class _SwitchingUser extends AdminUser {
  void signIn(AccountModel account) => state = account;
}

void main() {
  test('YouTube video ids from every shape of link', () {
    expect(youTubeVideoId('https://www.youtube.com/watch?v=abc123'), 'abc123');
    expect(youTubeVideoId('http://youtube.com/watch?v=abc123&t=10'), 'abc123');
    expect(youTubeVideoId('https://m.youtube.com/watch?v=abc123'), 'abc123');
    expect(youTubeVideoId('https://youtu.be/abc123'), 'abc123');
    expect(youTubeVideoId('https://www.youtube.com/embed/abc123'), 'abc123');
    expect(youTubeVideoId('https://www.youtube-nocookie.com/embed/abc123'), 'abc123');
    expect(youTubeVideoId('https://vimeo.com/123'), isNull);
    expect(youTubeVideoId('https://www.youtube.com/channel/xyz'), isNull);
    expect(youTubeVideoId('not a link'), isNull);
  });

  test('an item\'s trailers: its own files and its safe links only', () {
    final info = ItemTrailers.fromDto(
      const BaseItemDto(
        localTrailerCount: 1,
        remoteTrailers: [
          MediaUrl(url: 'https://www.youtube.com/watch?v=abc'),
          MediaUrl(url: 'file:///etc/passwd'),
          MediaUrl(url: null),
        ],
      ),
    );
    expect(info.hasLocal, isTrue);
    expect(info.remoteUrls, ['https://www.youtube.com/watch?v=abc']);
    expect(const ItemTrailers().isEmpty, isTrue);
  });

  group('what a device can open', () {
    const info = ItemTrailers(remoteUrls: ['https://vimeo.com/1', 'https://www.youtube.com/watch?v=abc']);
    tearDown(() => leanBackMode = false);

    test('a computer or phone: every link, YouTube first', () {
      leanBackMode = false;
      expect(openableTrailerUrls(info, canOpenLinks: true), [
        'https://www.youtube.com/watch?v=abc',
        'https://vimeo.com/1',
      ]);
    });

    test('a television with the YouTube app: the YouTube link only', () {
      leanBackMode = true;
      expect(openableTrailerUrls(info, canOpenLinks: true), ['https://www.youtube.com/watch?v=abc']);
    });

    test('a television without it: nothing, so no entry', () {
      leanBackMode = true;
      expect(openableTrailerUrls(info, canOpenLinks: false), isEmpty);
    });
  });

  test('a whole item fetched is remembered; a list item without the fields is not', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final lookup = container.read(trailerLookupProvider);
    lookup.remember(const BaseItemDto(id: 'film', type: BaseItemKind.movie, remoteTrailers: []));
    lookup.remember(const BaseItemDto(id: 'bare', type: BaseItemKind.movie));
    lookup.remember(const BaseItemDto(id: 'ep', type: BaseItemKind.episode, localTrailerCount: 1));
    expect(lookup.peek('film')?.isEmpty, isTrue);
    expect(lookup.peek('bare'), isNull);
    expect(lookup.peek('ep'), isNull);
  });

  test('what is known is forgotten when another account signs in', () {
    final user = _SwitchingUser();
    final container = ProviderContainer(overrides: [userProvider.overrideWith(() => user)]);
    addTearDown(container.dispose);
    final lookup = container.read(trailerLookupProvider);
    lookup.remember(const BaseItemDto(id: 'film', type: BaseItemKind.movie, remoteTrailers: []));
    expect(lookup.peek('film'), isNotNull);

    user.signIn(container.read(userProvider)!.copyWith(id: 'someone-else'));
    expect(container.read(trailerLookupProvider), same(lookup));
    expect(lookup.peek('film'), isNull);
  });
}
