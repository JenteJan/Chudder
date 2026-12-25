// A card's preview is the film as the server has it. It ends by itself, and
// stays off a connection that is not to carry such a file.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:media_kit_video/media_kit_video.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/widgets/shared/card_preview.dart';

import 'screens_render/harness/screen_app.dart' show screenAccount;

final _refProvider = Provider<Ref>((ref) => ref);

class _User extends User {
  @override
  AccountModel? build() => screenAccount();
}

class _On extends ConnectivityStatus {
  _On(this.connection, {this.named = true});
  final ConnectionState connection;
  final bool named;
  @override
  bool get onMobileData => named && connection == ConnectionState.mobile;
  @override
  ConnectionState build() => connection;
}

class _Home extends HomeSettingsNotifier {
  _Home(super.ref);
  @override
  HomeSettingsModel get state => super.state.copyWith(cardPreviews: true);
}

class _Player extends VideoPlayerSettingsProviderNotifier {
  _Player(super.ref, this.given);
  final VideoPlayerSettingsModel given;
  @override
  VideoPlayerSettingsModel get state => given;
}

class _Memory extends LowMemoryNotifier {
  @override
  LowMemoryState build() => const LowMemoryState();
}

/// A player whose film is moving as soon as it is opened.
class _Mpv extends Fake implements mpv.Player {
  final List<String> opened = [];
  @override
  mpv.PlayerState get state => const mpv.PlayerState(position: Duration(hours: 1));
  @override
  Future<void> open(mpv.Playable playable, {bool play = true}) async => opened.add((playable as mpv.Media).uri);
}

class _Video extends Fake implements VideoController {}

class _Previews extends CardPreviewController {
  _Previews(super.ref);
  final player = _Mpv();
  @override
  Future<(mpv.Player, VideoController)> ensurePlayer() async => (player, _Video());
}

void main() {
  // Tests say they run on a phone, which has no previews.
  setUp(() => leanBackMode = true);
  tearDown(() => leanBackMode = false);

  ProviderContainer container({
    ConnectionState connection = ConnectionState.wifi,
    Bitrate home = Bitrate.original,
    bool named = true,
  }) {
    final made = ProviderContainer(
      overrides: [
        userProvider.overrideWith(_User.new),
        serverUrlProvider.overrideWith((ref) => 'https://media.example.com'),
        offlineStateProvider.overrideWithValue(false),
        connectivityStatusProvider.overrideWith(() => _On(connection, named: named)),
        homeSettingsProvider.overrideWith(_Home.new),
        lowMemoryProvider.overrideWith(_Memory.new),
        videoPlayerSettingsProvider.overrideWith(
          (ref) => _Player(ref, VideoPlayerSettingsModel(maxHomeBitrate: home)),
        ),
        cardPreviewProvider.overrideWith((ref) {
          final previews = _Previews(ref);
          ref.onDispose(previews.dispose);
          return previews;
        }),
      ],
    );
    addTearDown(made.dispose);
    return made;
  }

  ItemBaseModel film(ProviderContainer container, {int megabits = 40}) => ItemBaseModel.fromBaseDto(
    BaseItemDto(
      id: 'film',
      name: 'Film',
      type: BaseItemKind.movie,
      mediaSources: [
        MediaSourceInfo(
          id: 'film',
          mediaStreams: [MediaStream(type: MediaStreamType.video, index: 0, bitRate: megabits * 1000000)],
        ),
      ],
    ),
    container.read(_refProvider),
  );

  testWidgets('a preview ends by itself, and plays again when the card is selected again', (tester) async {
    final app = container();
    final previews = app.read(cardPreviewProvider) as _Previews;
    final card = Object();
    previews.select(card, film(app));
    await tester.pump(kCardPreviewDwell);
    await tester.pump();
    expect(previews.session.value?.ready.value, isTrue);

    await tester.pump(kCardPreviewLength - const Duration(seconds: 1));
    expect(previews.session.value, isNotNull);
    await tester.pump(const Duration(seconds: 1));
    expect(previews.session.value, isNull, reason: 'the film went on playing in the card');

    previews.select(card, film(app));
    await tester.pump(kCardPreviewDwell);
    await tester.pump();
    expect(previews.session.value?.ready.value, isTrue);
    expect(previews.player.opened, hasLength(2));

    // One that ended early takes its end with it: the next has its full time.
    await tester.pump(const Duration(minutes: 1));
    previews.deselect(card);
    previews.select(card, film(app));
    await tester.pump(kCardPreviewDwell);
    await tester.pump(kCardPreviewLength - const Duration(seconds: 1));
    expect(previews.session.value, isNotNull);
    previews.stopAll();
    await tester.pump(const Duration(seconds: 1));
  });

  test('no preview over mobile data', () {
    final app = container(connection: ConnectionState.mobile);
    expect(app.read(cardPreviewProvider).canPreview(film(app)), isFalse);
  });

  test('a preview on a PC whose system names no network', () {
    final app = container(connection: ConnectionState.mobile, named: false);
    expect(app.read(cardPreviewProvider).canPreview(film(app)), isTrue);
  });

  test('no preview of a film above the quality set for the connection', () {
    final limited = container(home: Bitrate.b20Mbps);
    expect(limited.read(cardPreviewProvider).canPreview(film(limited)), isFalse);
    expect(limited.read(cardPreviewProvider).canPreview(film(limited, megabits: 8)), isTrue);
    for (final open in [Bitrate.original, Bitrate.auto]) {
      final app = container(home: open);
      expect(app.read(cardPreviewProvider).canPreview(film(app)), isTrue);
    }
  });
}
