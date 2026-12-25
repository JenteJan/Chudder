import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/system_memory.dart';

class _Settings extends ClientSettingsNotifier {
  _Settings(super.ref);
  @override
  // ignore: must_call_super
  set state(ClientSettingsModel value) {}
}

void main() {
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
