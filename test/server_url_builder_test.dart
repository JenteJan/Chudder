import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as enums;
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/image_provider.dart';

/// How every server URL was built before [ServerUrlBuilder]: all through
/// [Uri]. The builder must give the same string for anything.
String referenceUrl(String baseUrl, List<String> pathSegments, Map<String, String?>? queryParameters) {
  final trimmed = baseUrl.trim();
  if (trimmed.isEmpty) return '';
  final base = Uri.tryParse(trimmed);
  if (base == null || base.scheme.isEmpty || base.host.isEmpty) return '';
  final mergedQuery = <String, String>{};
  for (final entry in (queryParameters ?? const <String, String?>{}).entries) {
    if (entry.value != null) mergedQuery[entry.key] = entry.value!;
  }
  return Uri(
    scheme: base.scheme,
    userInfo: base.userInfo,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: [...base.pathSegments, ...pathSegments].where((s) => s.isNotEmpty).toList(),
    queryParameters: mergedQuery.isNotEmpty ? mergedQuery : null,
  ).toString();
}

const bases = [
  'https://jellyfin.example.test',
  'https://jellyfin.example.test/',
  'http://192.168.1.10:8096',
  'https://example.test/jellyfin/',
  'https://example.test/jelly fin/media',
  'HTTPS://Example.TEST:443/jf',
  'http://example.test:80',
  'http://[::1]:8096/a%20b',
  'http://user:pw@example.test:8920',
  'https://example.test/a/./b/../c',
  'https://example.test/%2E%2E/x',
  'https://example.test/jf?stale=query#frag',
  'https://bücher.example.test',
];

void main() {
  group('ServerUrlBuilder', () {
    test('gives what Uri gives, for plain and awkward segments and parameters alike', () {
      final random = Random(7);
      const pool = [
        'Items',
        'Images',
        'Primary',
        'Backdrop',
        '0',
        '17',
        '0123456789abcdef0123456789abcdef',
        '',
        '.',
        '..',
        '...',
        'a b',
        'a+b',
        'a/b',
        'é',
        '日本',
        '%41',
        'a~b.c_d-e',
        'x?y',
        'x#y',
        'x&y=z',
        ':',
        '@',
        "'",
        '(',
        '*',
      ];
      String pick() => pool[random.nextInt(pool.length)];
      for (final base in bases) {
        final builder = ServerUrlBuilder.forBase(base)!;
        for (var i = 0; i < 400; i++) {
          final segments = [for (var s = random.nextInt(6); s > 0; s--) pick()];
          final query = random.nextInt(4) == 0
              ? null
              : <String, String?>{
                  for (var q = random.nextInt(5); q > 0; q--) pick(): random.nextInt(6) == 0 ? null : pick(),
                };
          expect(builder.url(segments, query), referenceUrl(base, segments, query), reason: '$base $segments $query');
        }
      }
    });

    test('authentication parameters, with a token and without', () {
      for (final base in bases) {
        for (final token in ['0123456789abcdef', null, '', 'a token/with+marks']) {
          final query = {'static': 'true', 'mediaSourceId': 'abc', ...authQueryParameters(token)};
          expect(
            ServerUrlBuilder.forBase(base)!.url(['Videos', 'abc', 'stream'], query),
            referenceUrl(base, ['Videos', 'abc', 'stream'], query),
          );
        }
      }
    });

    test('no builder for what is not an absolute address', () {
      for (final base in ['', '   ', 'example.test', '/Items', 'http://']) {
        expect(ServerUrlBuilder.forBase(base), isNull, reason: base);
      }
      expect(ServerUrlBuilder.forBase(null), isNull);
    });
  });

  group('artwork URLs', () {
    final refProvider = Provider<Ref>((ref) => ref);

    String query(Map<String, String?> parameters) => parameters.entries
        .where((e) => e.value != null)
        .map((e) => e.value!.isEmpty ? e.key : '${e.key}=${e.value}')
        .join('&');

    test('the URLs of an item are the ones Uri built, for every server, kind and tag', () {
      const kinds = [
        enums.BaseItemKind.movie,
        enums.BaseItemKind.series,
        enums.BaseItemKind.episode,
        enums.BaseItemKind.collectionfolder,
        enums.BaseItemKind.musicalbum,
        null,
      ];
      const tagSets = <Map<String, String>?>[
        {'Primary': 'p1', 'Logo': 'l1', 'Thumb': 't1'},
        {'Primary': '0123456789abcdef0123456789abcdef'},
        {'Thumb': 't 2', 'Logo': ''},
        null,
      ];
      for (final base in bases) {
        final container = ProviderContainer(overrides: [serverUrlProvider.overrideWith((ref) => base)]);
        addTearDown(container.dispose);
        final ref = container.read(refProvider);
        final sizes = ArtworkContext.of(ref).sizes;
        for (final kind in kinds) {
          for (final tags in tagSets) {
            for (final backdrops in [
              null,
              const <String>[],
              const ['b1', 'b 2', 'b3'],
            ]) {
              for (final original in [false, true]) {
                final item = dto.BaseItemDto(
                  id: 'item1',
                  type: kind,
                  imageTags: tags,
                  backdropImageTags: backdrops,
                  imageBlurHashes: const dto.BaseItemDto$ImageBlurHashes(
                    primary: {'p1': 'LEHV6nWB2yk8pyo0adR*.7kCMdnj'},
                    backdrop: {'b1': 'L6PZfSi_.AyE_3t7t7R**0o#DgR4'},
                  ),
                );
                final images = ImagesData.fromBaseItem(item, ref, getOriginalSize: original)!;
                final primaryBox = ArtworkSizes.hasPosterPrimary(kind)
                    ? sizes.poster
                    : ArtworkSizes.hasTilePrimary(kind)
                    ? sizes.tile
                    : ArtworkSizes.otherPrimary;
                String image(String type, Map<String, String?> sized) => referenceUrl(base, [
                  'Items',
                  'item1',
                  'Images',
                  type,
                ], original ? {'tag': tags?[type]?.isNotEmpty == true ? tags![type] : null} : sized);
                if (tags?['Primary'] != null) {
                  expect(
                    images.primary!.path,
                    image('Primary', {
                      'fillHeight': '${primaryBox.height.toInt()}',
                      'fillWidth': '${primaryBox.width.toInt()}',
                      if (ArtworkSizes.hasTilePrimary(kind)) ...{'quality': '$kTileQuality', 'format': 'Webp'} else
                        'quality': '$kPosterQuality',
                      'tag': tags!['Primary'],
                    }),
                  );
                  expect(images.primary!.hash, tags['Primary'] == 'p1' ? 'LEHV6nWB2yk8pyo0adR*.7kCMdnj' : '');
                } else {
                  expect(images.primary, isNull);
                }
                if (tags?['Thumb'] != null) {
                  expect(
                    images.thumb!.path,
                    image('Thumb', {
                      'fillHeight': '${sizes.thumb.height.toInt()}',
                      'fillWidth': '${sizes.thumb.width.toInt()}',
                      'quality': '90',
                      'tag': tags!['Thumb']!.isEmpty ? null : tags['Thumb'],
                    }),
                  );
                }
                if (tags?['Logo'] != null) {
                  expect(
                    images.logo!.path,
                    image('Logo', {
                      'maxHeight': '${sizes.logo.height.toInt()}',
                      'maxWidth': '${sizes.logo.width.toInt()}',
                      'quality': '90',
                      'format': 'Webp',
                      'tag': tags!['Logo']!.isEmpty ? null : tags['Logo'],
                    }),
                  );
                }
                final backDrop = images.backDrop!;
                expect(backDrop.length, backdrops?.length ?? 0);
                for (final (index, tag) in (backdrops ?? const <String>[]).indexed) {
                  expect(
                    backDrop[index].path,
                    referenceUrl(
                      base,
                      ['Items', 'item1', 'Images', 'Backdrop', '$index'],
                      original
                          ? {'tag': tag}
                          : {
                              'tag': tag,
                              'fillHeight': '${sizes.backdrop.height.toInt()}',
                              'fillWidth': '${sizes.backdrop.width.toInt()}',
                              'quality': '${sizes.backdropQuality}',
                            },
                    ),
                  );
                  expect(backDrop[index].hash, tag == 'b1' ? 'L6PZfSi_.AyE_3t7t7R**0o#DgR4' : '');
                }
              }
            }
          }
        }
      }
    });

    test('a URL is the plain joining of its parts on an ordinary server', () {
      final container = ProviderContainer(
        overrides: [serverUrlProvider.overrideWith((ref) => 'https://jellyfin.example.test/jf')],
      );
      addTearDown(container.dispose);
      final urls = container.read(refProvider).read(imageUtilityProvider).urls;
      final parameters = {'fillHeight': '600', 'fillWidth': '400', 'quality': '80', 'tag': 'abc'};
      expect(
        urls.item('id1', maxHeight: 600, maxWidth: 400, quality: 80, tag: 'abc'),
        'https://jellyfin.example.test/jf/Items/id1/Images/Primary?${query(parameters)}',
      );
    });

    test('the context is read once for a batch, and afresh for the next', () async {
      final container = ProviderContainer(
        overrides: [serverUrlProvider.overrideWith((ref) => 'https://a.example.test')],
      );
      addTearDown(container.dispose);
      final ref = container.read(refProvider);
      expect(ArtworkContext.of(ref).urls.user('u'), 'https://a.example.test/Users/u/Images/Primary');
      expect(identical(ArtworkContext.of(ref), ArtworkContext.of(ref)), isTrue);

      container.read(serverUrlProvider.notifier).state = 'https://b.example.test';
      await pumpEventQueue();
      expect(ArtworkContext.of(ref).urls.user('u'), 'https://b.example.test/Users/u/Images/Primary');

      container.read(serverUrlProvider.notifier).state = '';
      await pumpEventQueue();
      expect(ArtworkContext.of(ref).urls.user('u'), '');

      // Another app's container, in the same batch, gets its own.
      final other = ProviderContainer(overrides: [serverUrlProvider.overrideWith((ref) => 'https://c.example.test')]);
      addTearDown(other.dispose);
      expect(
        ArtworkContext.of(other.read(refProvider)).urls.user('u'),
        'https://c.example.test/Users/u/Images/Primary',
      );
    });
  });
}
