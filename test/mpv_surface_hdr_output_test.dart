import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/mpv_layer_output.dart';
import 'package:chudder/wrappers/players/mpv_surface_hdr_output.dart';

/// A phone's screen that shows HDR, or not.
class _PhoneScreen extends HdrPlatform {
  _PhoneScreen({this.hdr = true});
  final bool hdr;

  @override
  bool get mayOffer => true;

  @override
  Future<bool> supported() async => hdr;

  @override
  Future<HdrDisplayState> display() async => HdrDisplayState(hdr: hdr);
}

/// mpv's HDR on a phone: the surface tagged and 10 bits deep for an HDR film,
/// as it was for any other, and made again only when a film turns out to be
/// something else than was said.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const surface = MethodChannel('uk.jentejan.chudder/video_surface');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Map<String, String> mpv;
  late List<String> set;
  late bool canTag;
  late MpvLayerOutput layer;
  late MpvSurfaceHdrOutput output;
  late PlayerHdr film;

  Future<void> settle() async {
    for (var round = 0; round < 4; round++) {
      await film.settled;
      await pumpEventQueue();
    }
  }

  Future<void> surfaceCreated() => messenger.handlePlatformMessage(
    surface.name,
    const StandardMethodCodec().encodeMethodCall(const MethodCall('surfaceCreated', [7, 2400, 1080])),
    (_) {},
  );

  void screen({required bool hdr}) => DisplayHdr.debugUsePlatform(_PhoneScreen(hdr: hdr));

  setUp(() {
    messenger.setMockMethodCallHandler(surface, (_) async => true);
    screen(hdr: true);
    DisplayHdr.enabled.value = true;
    mpv = {};
    set = [];
    canTag = true;
    Future<void> setProperty(String name, String value) async {
      mpv[name] = value;
      set.add('$name=$value');
    }

    layer = MpvLayerOutput(
      setProperty: setProperty,
      vo: 'gpu',
      beforeOutput: () => output.applyOptions(),
      onRestarted: () async {},
    );
    output = MpvSurfaceHdrOutput(
      setProperty: setProperty,
      getProperty: (name) async => canTag && name == 'options/android-surface-colorspace' ? 'auto' : '',
      reopen: () => layer.reopen(),
    );
    film = PlayerHdr(output: () => Future.value(output))..attach();
  });

  tearDown(() async {
    film
      ..stop()
      ..detach();
    await settle();
    await layer.detach();
    DisplayHdr.debugUsePlatform(null);
    messenger.setMockMethodCallHandler(surface, null);
  });

  test('a film said to be HDR gets its surface once, tagged and 10 bits deep', () async {
    await film.expect(true);
    await layer.attach();
    await surfaceCreated();
    film
      ..content = true
      ..update();
    await settle();

    expect(layer.restarts, 1, reason: 'the first surface was right');
    expect(mpv['android-surface-colorspace'], 'bt.2020-pq');
    expect(mpv['egl-output-format'], 'rgb10_a2');
    expect(mpv['target-trc'], 'pq');
    expect(mpv['target-prim'], 'bt.2020');
    expect(set.indexOf('android-surface-colorspace=bt.2020-pq'), lessThan(set.indexOf('vo=gpu')));
    expect(DisplayHdr.active.value, isTrue);
  });

  test('an SDR film is drawn as it always was, also after an HDR one', () async {
    await layer.attach();
    await surfaceCreated();
    film.update();
    await settle();
    expect(output.hdr, isFalse);
    expect(layer.restarts, 1);
    expect(mpv['target-trc'], 'auto');

    film
      ..content = true
      ..update();
    await settle();
    expect(output.hdr, isTrue, reason: 'no word beforehand: changed once mpv knows');
    expect(layer.restarts, 2);

    // The next film: SDR, and said to be.
    await film.expect(false);
    film.update();
    await settle();
    expect(layer.restarts, 3);
    expect(mpv['android-surface-colorspace'], 'auto');
    expect(mpv['egl-output-format'], 'auto');
    expect(mpv['target-peak'], 'auto');
    expect(DisplayHdr.active.value, isFalse);
  });

  test('a film wrongly said to be HDR goes back to SDR', () async {
    await film.expect(true);
    await layer.attach();
    await surfaceCreated();
    film.update();
    await settle();
    expect(output.hdr, isFalse);
    expect(mpv['target-trc'], 'auto');
  });

  test('the HDR switch takes effect while the film plays, both ways', () async {
    await film.expect(true);
    await layer.attach();
    await surfaceCreated();
    film
      ..content = true
      ..update();
    await settle();
    DisplayHdr.enabled.value = false;
    await settle();
    expect(mpv['target-trc'], 'auto');
    expect(DisplayHdr.active.value, isFalse);
    expect(DisplayHdr.available.value, isTrue, reason: 'to switch it on again');
    DisplayHdr.enabled.value = true;
    await settle();
    expect(mpv['target-trc'], 'pq');
    expect(DisplayHdr.active.value, isTrue);
  });

  test('a screen without HDR, or a libmpv that cannot tag the surface, stays SDR', () async {
    screen(hdr: false);
    await film.expect(true);
    await layer.attach();
    await surfaceCreated();
    film
      ..content = true
      ..update();
    await settle();
    expect(mpv['target-trc'], 'auto');
    expect(DisplayHdr.active.value, isFalse);
    expect(DisplayHdr.available.value, isFalse);

    screen(hdr: true);
    canTag = false;
    set.clear();
    final old = MpvSurfaceHdrOutput(
      setProperty: (name, value) async => set.add(name),
      getProperty: (_) async => '',
      reopen: () async => set.add('reopen'),
    );
    expect(await old.setHdr(true), isFalse);
    await old.applyOptions();
    expect(set, isEmpty);
  });

  test('Android: a phone has the switch where its surface can, a television has none', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      leanBackMode = false;
    });
    const platform = AndroidHdrPlatform();
    leanBackMode = false;
    expect(platform.mayOffer, isTrue);
    expect(await platform.supported(), isTrue);
    expect((await platform.display()).hdr, isTrue);
    expect(platform.brightens, isFalse, reason: 'the phone\'s own brightness does it');
    leanBackMode = true;
    expect(platform.mayOffer, isFalse);
    expect(await platform.supported(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
