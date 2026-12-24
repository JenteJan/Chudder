// How a television gets its film decides what a phone may do: one that is fed
// through this app stops with it, and that is said once for each television.
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fed implements FedPlayer, RemotePlayer {
  @override
  final ValueNotifier<RemoteFeed?> feed = ValueNotifier(null);

  @override
  bool get canLeavePlaying => feed.value == RemoteFeed.direct;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Cast extends CastNotifier {
  _Cast(super.ref);

  final told = <String>[];

  @override
  bool get tellsFeed => true;

  @override
  void tellFeed(String device) => told.add(device);

  void casting(_Fed player, String id) {
    state = CastState(status: CastConnectionStatus.connected, connectedDeviceId: id, connectedDeviceName: 'TV $id');
    watchFeed(player, id: id, name: 'TV $id');
  }

  final ended = <String>[];

  @override
  Future<bool> batterySaved() async => false;

  @override
  void tellEnded(String device) => ended.add(device);

  @override
  Future<void> autoJoinRunningCast() async {}

  @override
  Future<void> disconnect({bool external = false}) async => idle();

  void idle() => state = const CastState();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _Cast cast;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        castProvider.overrideWith((ref) => cast = _Cast(ref)),
      ],
    );
    addTearDown(container.dispose);
    container.read(castProvider);
  });

  test('a television that fetches the film itself needs no word, and can be left', () {
    final player = _Fed();
    cast.casting(player, 'a');
    player.feed.value = RemoteFeed.direct;
    expect(container.read(castProvider).feed, RemoteFeed.direct);
    expect(container.read(castProvider).canLeavePlaying, isTrue);
    expect(cast.told, isEmpty);
  });

  test('one fed through this phone is told about once, and the next one too', () {
    final player = _Fed();
    cast.casting(player, 'a');
    player.feed.value = RemoteFeed.direct;
    player.feed.value = RemoteFeed.throughApp;
    expect(container.read(castProvider).feed, RemoteFeed.throughApp);
    expect(container.read(castProvider).canLeavePlaying, isFalse);
    expect(cast.told, ['TV a']);

    cast.casting(_Fed()..feed.value = RemoteFeed.throughApp, 'a');
    expect(cast.told, ['TV a']);
    cast.casting(_Fed()..feed.value = RemoteFeed.throughApp, 'b');
    expect(cast.told, ['TV a', 'TV b']);
    expect(container.read(clientSettingsProvider).castFeedTold, {'a', 'b'});
  });

  test('nothing is said of a cast that is over', () {
    final player = _Fed();
    cast.casting(player, 'a');
    cast.idle();
    player.feed.value = RemoteFeed.throughApp;
    expect(cast.told, isEmpty);
    expect(container.read(castProvider).feed, isNull);
  });

  test('a device that ends the cast by itself is told about', () async {
    cast.casting(_Fed(), 'a');
    cast.handleExternalCastEnd();
    await pumpEventQueue();
    expect(cast.ended, ['TV a']);
  });

  test('one that did so in the background is told about once the app is back, and only once', () async {
    cast.casting(_Fed(), 'a');
    cast.didChangeAppLifecycleState(AppLifecycleState.paused);
    cast.handleExternalCastEnd();
    await pumpEventQueue();
    expect(cast.ended, isEmpty);
    cast.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(cast.ended, ['TV a']);
    cast.didChangeAppLifecycleState(AppLifecycleState.paused);
    cast.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(cast.ended, ['TV a']);
  });

  test('a cast that was over already says nothing', () async {
    cast.idle();
    cast.handleExternalCastEnd();
    await pumpEventQueue();
    expect(cast.ended, isEmpty);
  });
}
