import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/util/settings_transfer.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('an export leaves out logins and what only describes this device', () async {
    SharedPreferences.setMockInitialValues({
      'loginCredentialsKey': ['secret'],
      'clientSettings': jsonEncode({
        'syncPath': r'D:\Films',
        'maxConcurrentDownloads': 3,
        'size': {'x': 1, 'y': 2}
      }),
      'videoPlayerSettings': jsonEncode({'playerOptions': 'libMDK', 'enableSpeedBoost': true}),
    });
    final preferences = await SharedPreferences.getInstance();

    final bundle = SettingsBundle.collect(preferences, device: '1.0 (Windows)');
    final encoded = bundle.encode();

    expect(encoded, isNot(contains('secret')));
    expect(encoded, isNot(contains('Films')));
    expect(encoded, isNot(contains('libMDK')));
    expect(bundle.sections[SettingsSection.app], {'maxConcurrentDownloads': 3});
    expect(bundle.sections[SettingsSection.player], {'enableSpeedBoost': true});
  });

  test('an import takes only the chosen parts and keeps this device\'s own fields', () async {
    final bundle = SettingsBundle.decode(jsonEncode({
      'format': SettingsBundle.format,
      'version': 1,
      'exportedAt': '2026-10-15T10:00:00.000',
      'device': '1.0 (Android TV)',
      'settings': {
        'clientSettings': {'maxConcurrentDownloads': 1, 'syncPath': '/sdcard/other'},
        'homeSettings': {'nextUp': false},
      },
    }));
    expect(bundle, isNotNull);
    expect(bundle!.device, '1.0 (Android TV)');

    SharedPreferences.setMockInitialValues({
      'clientSettings': jsonEncode({'syncPath': r'D:\Films', 'maxConcurrentDownloads': 3}),
      'homeSettings': jsonEncode({'nextUp': true}),
    });
    final preferences = await SharedPreferences.getInstance();

    await bundle.writeTo(preferences, {SettingsSection.app});

    final client = jsonDecode(preferences.getString('clientSettings')!);
    expect(client['maxConcurrentDownloads'], 1);
    expect(client['syncPath'], r'D:\Films');
    // Not chosen: untouched.
    expect(jsonDecode(preferences.getString('homeSettings')!)['nextUp'], isTrue);
  });

  test('sizes come only from a device of the same kind', () async {
    SharedPreferences.setMockInitialValues({
      'clientSettings': jsonEncode({'posterSize': 1.4, 'maxConcurrentDownloads': 3}),
      'subtitleSettings': jsonEncode({'fontSize': 90.0}),
    });
    final preferences = await SharedPreferences.getInstance();
    final file = SettingsBundle.collect(preferences, device: 'desk', kind: 'desktop').encode();
    const both = {SettingsSection.app, SettingsSection.subtitles};

    Future<(Object?, Object?, Object?)> takenBy(String kind, String file, {bool own = true}) async {
      SharedPreferences.setMockInitialValues({
        if (own) 'clientSettings': jsonEncode({'posterSize': 0.8, 'maxConcurrentDownloads': 1}),
        if (own) 'subtitleSettings': jsonEncode({'fontSize': 40.0}),
      });
      final here = await SharedPreferences.getInstance();
      await SettingsBundle.decode(file)!.writeTo(here, both, kind: kind);
      final app = jsonDecode(here.getString('clientSettings')!);
      return (
        app['posterSize'],
        jsonDecode(here.getString('subtitleSettings')!)['fontSize'],
        app['maxConcurrentDownloads'],
      );
    }

    expect(await takenBy('desktop', file), (1.4, 90.0, 3));
    expect(await takenBy('phone', file), (0.8, 40.0, 3));
    // Nothing of its own yet: the file's is better than none.
    expect(await takenBy('phone', file, own: false), (1.4, 90.0, 3));
    // From before files said their kind.
    final older = jsonEncode(jsonDecode(file)..remove('kind'));
    expect(await takenBy('desktop', older), (0.8, 40.0, 3));
  });

  test('anything else is not taken for an export', () {
    expect(SettingsBundle.decode('{"settings": {}}'), isNull);
    expect(SettingsBundle.decode('not json at all'), isNull);
  });
}
