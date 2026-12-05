import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/control_panel/control_server_provider.dart';
import 'package:chudder/providers/service_provider.dart';

/// The server's thread counts in the control panel. 0 or nothing there is the
/// server choosing by its own cores; read as 1, a save wrote that 1 back.
class _ConfigService implements JellyService {
  _ConfigService(this.config);

  final ServerConfiguration config;
  final List<ServerConfiguration> saved = [];

  @override
  Future<Response<ServerConfiguration>> systemConfigurationGet() async => Response(http.Response('', 200), config);

  @override
  Future<Response<List<LocalizationOption>>> localizationOptions() async =>
      Response(http.Response('', 200), const <LocalizationOption>[]);

  @override
  Future<void> systemConfigurationPost(ServerConfiguration serverConfig) async => saved.add(serverConfig);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Api extends JellyApi {
  _Api(this.service);
  final JellyService service;
  @override
  JellyService build() => service;
}

void main() {
  group('threadCountOrAuto', () {
    test('0 and nothing are auto; a number is that number', () {
      expect(threadCountOrAuto(null), isNull);
      expect(threadCountOrAuto(0), isNull);
      expect(threadCountOrAuto(-1), isNull);
      expect(threadCountOrAuto(4), 4);
    });
  });

  group('threadCountForServer', () {
    test('auto left as auto writes back what the server had', () {
      expect(threadCountForServer(null, 0), 0);
      expect(threadCountForServer(null, null), isNull);
    });

    test('auto over a number writes 0, the server\'s auto', () {
      expect(threadCountForServer(null, 4), 0);
    });

    test('a number is written as it is', () {
      expect(threadCountForServer(2, 0), 2);
      expect(threadCountForServer(2, null), 2);
      expect(threadCountForServer(2, 8), 2);
    });
  });

  Future<(ProviderContainer, _ConfigService)> load(ServerConfiguration config) async {
    final service = _ConfigService(config);
    final container = ProviderContainer(overrides: [jellyApiProvider.overrideWith(() => _Api(service))]);
    addTearDown(container.dispose);
    container.listen(controlServerProvider, (_, _) {});
    await container.read(controlServerProvider.notifier).fetchSettings();
    return (container, service);
  }

  test('auto on the server shows as auto, and a save of something else leaves it alone', () async {
    final (container, service) = await load(
      const ServerConfiguration(serverName: 'Home', libraryScanFanoutConcurrency: 0, parallelImageEncodingLimit: null),
    );
    final state = container.read(controlServerProvider);
    expect(state.maxConcurrentLibraryScan, isNull);
    expect(state.maxImageDecodingThreads, isNull);

    final notifier = container.read(controlServerProvider.notifier);
    await notifier.update(state.copyWith(name: 'Living room'));
    await notifier.save();

    final saved = service.saved.single;
    expect(saved.serverName, 'Living room');
    expect(saved.libraryScanFanoutConcurrency, 0);
    expect(saved.parallelImageEncodingLimit, isNull);
  });

  test('a number set by hand is saved, and cleared again is auto', () async {
    final (container, service) = await load(
      const ServerConfiguration(libraryScanFanoutConcurrency: 3, parallelImageEncodingLimit: 0),
    );
    final notifier = container.read(controlServerProvider.notifier);
    expect(container.read(controlServerProvider).maxConcurrentLibraryScan, 3);

    await notifier.update(container.read(controlServerProvider).copyWith(maxImageDecodingThreads: 6));
    await notifier.save();
    expect(service.saved.last.parallelImageEncodingLimit, 6);
    expect(service.saved.last.libraryScanFanoutConcurrency, 3);

    await notifier.update(container.read(controlServerProvider).copyWith(maxConcurrentLibraryScan: null));
    await notifier.save();
    expect(service.saved.last.libraryScanFanoutConcurrency, 0);
  });
}
