import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/system_memory.dart';

class _Settings extends ClientSettingsNotifier {
  _Settings(super.ref, [this.given]);
  final ClientSettingsModel? given;
  @override
  ClientSettingsModel get state => given ?? super.state;
  @override
  // ignore: must_call_super
  set state(ClientSettingsModel value) {}
}

/// A decoded picture of [mb] MB in the cache, that nothing on screen holds.
Future<Object> _cached(int mb) async {
  final key = Object();
  final recorder = ui.PictureRecorder();
  Canvas(recorder);
  final image = await recorder.endRecording().toImage(512, 512 * mb);
  PaintingBinding.instance.imageCache.putIfAbsent(
    key,
    () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image))),
  );
  return key;
}

void main() {
  for (final television in [true, false]) {
    testWidgets(
      'the player leaves the newest artwork ${television ? 'on a television' : 'on a computer nothing'}',
      (tester) async {
        final before = leanBackMode;
        leanBackMode = television;
        final cache = PaintingBinding.instance.imageCache;
        addTearDown(() {
          leanBackMode = before;
          cache.clear();
        });
        final container = ProviderContainer(
          overrides: [
            clientSettingsProvider.overrideWith(
              (ref) => _Settings(ref, ClientSettingsModel.defaultModel().copyWith(lowMemoryMode: LowMemoryMode.on)),
            ),
            isVideoPlayerRouteOpenProvider.overrideWith((ref) => false),
          ],
        );
        container.listen(lowMemoryProvider, (_, _) {});
        final old = [for (var i = 0; i < 4; i++) await tester.runAsync(() => _cached(4))];
        final page = [for (var i = 0; i < 3; i++) await tester.runAsync(() => _cached(4))];
        await tester.pump();
        expect(cache.currentSizeBytes, 28 << 20);

        container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
        await tester.pump();
        expect(cache.currentSizeBytes, television ? 16 << 20 : 0);
        for (final key in page) {
          expect(cache.containsKey(key!), television);
        }
        expect(cache.containsKey(old.first!), isFalse);
        expect(cache.maximumSizeBytes, greaterThan(16 << 20), reason: 'the limit stayed down');

        WidgetsBinding.instance.handleMemoryPressure();
        expect(cache.currentSizeBytes, 0, reason: 'the system asked for memory');
        container.dispose();
      },
    );
  }

  testWidgets('where memory cannot be read, a warning is over five minutes after the last one', (tester) async {
    LowMemoryNotifier.memoryReadable = () => false;
    addTearDown(() => LowMemoryNotifier.memoryReadable = () => SystemMemory.supported);
    final container = ProviderContainer(overrides: [
      clientSettingsProvider.overrideWith(_Settings.new),
      isVideoPlayerRouteOpenProvider.overrideWith((ref) => false),
    ]);
    bool active() => container.read(lowMemoryProvider).active;
    container.listen(lowMemoryProvider, (_, _) {});
    expect(active(), isFalse);

    void warn() => WidgetsBinding.instance.handleMemoryPressure();
    warn();
    expect(active(), isTrue);
    await tester.pump(const Duration(minutes: 3));
    warn();
    await tester.pump(const Duration(minutes: 3));
    expect(active(), isTrue, reason: 'the second warning holds as long as the first');
    await tester.pump(const Duration(minutes: 2, seconds: 2));
    expect(active(), isFalse);
    container.dispose();
  });
}
