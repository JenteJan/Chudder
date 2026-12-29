// The Dutch strings are kept complete: a key added to app_en.arb without a
// Dutch line falls back to English in the middle of a Dutch screen, which is
// how the Dutch app came to show a few hundred English labels.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Keys whose Dutch line is the English one on purpose: product and protocol
/// names, units, loanwords Dutch uses as they are, and lines that are only
/// placeholders.
const _sameInDutch = {
  'arrangeChipHome',
  'tag',
  'labelSpoken',
  'arrangeGenres',
  'labelSortHomeIs',
  'labelsTitle',
  'labelsFound',
  'labelFilters',
  'filterScore',
  'filterCriticsScore',
  'audio',
  'bazarrApiKeyWhere',
  'buttonLookSpotlight',
  'cache',
  'castHelpAirplayTitle',
  'castHelpChromecastTitle',
  'castHelpWebTitle',
  'code',
  'containerLabel',
  'dashboard',
  'desktop',
  'deviceKindDesktop',
  'deviceKindTablet',
  'deviceKindTv',
  'deviceKindWeb',
  'downloadQualityHighDesc',
  'downloadsFilterFilms',
  'downloadsTitle',
  'filter',
  'formattedTime',
  'genre',
  'hdrVideoTitle',
  'home',
  'homeBannerTV',
  'incognito',
  'info',
  'interval',
  'kbps',
  'keyboardLayoutQwerty',
  'keyboardShift',
  'label',
  'links',
  'liveTV',
  'localFilesFilms',
  'localFilesKindFilm',
  'loginServerAddressHint',
  'max',
  'min',
  'minutesShort',
  'musicAlbum',
  'navigationDashboard',
  'navigationSync',
  'offline',
  'playbackTypeDirect',
  'playbackTypeOffline',
  'playbackTypeTV',
  'playerInfoBackend',
  'playerInfoContainer',
  'playerInfoRenderer',
  'playerInfoType',
  'playerVolume',
  'queueItemCount',
  'screensaverDvd',
  'screensaverLogo',
  'seerr',
  'seerrAuthJellyfin',
  'seerrHeader',
  'server',
  'settingsClientTitle',
  'settingsPlayerCrossfadeTitle',
  'settingsSectionHome',
  'start',
  'stop',
  'subtitleDownloadCount',
  'subtitleFinderBazarrFailed',
  'subtitleFinderSdh',
  'subtitleFinderSourceServer',
  'subtitleFinderViaBazarr',
  'subtitleFixWithProgress',
  'subtitleMatchMinutesLater',
  'subtitleStylePixels',
  'subtitleTagSdh',
  'subtitleTimingLaterBy',
  'subtitleTimingValue',
  'surroundVolumeChudder',
  'syncPlay',
  'syncPlayOpen',
  'syncPlayTimeOffsetLater',
  'syncPlayTimeOffsetValue',
  'tablet',
  'tags',
  'taskTriggerTypeInterval',
  'timeOut',
  'trending',
  'trickplay',
  'upscalingContentFilm',
  'url',
  'userAgent',
  'volumeIndicator',
  'web',
  'subtitleTimingSeconds',
  'subtitleTimingMinutes',
};

Map<String, dynamic> _arb(String locale) =>
    jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync()) as Map<String, dynamic>;

Iterable<String> _messages(Map<String, dynamic> arb) => arb.keys.where((key) => !key.startsWith('@'));

/// The placeholders a message uses: the ones its metadata declares, or for a
/// plain message without metadata the `{name}`s in it.
Set<String> _placeholders(Map<String, dynamic> en, String key) {
  final meta = en['@$key'];
  if (meta is Map && meta['placeholders'] is Map) return (meta['placeholders'] as Map).keys.cast<String>().toSet();
  final text = en[key] as String;
  if (text.contains(RegExp(r',\s*(plural|select)'))) return const {};
  return RegExp(r'\{(\w+)\}').allMatches(text).map((match) => match.group(1)!).toSet();
}

void main() {
  final en = _arb('en');
  final nl = _arb('nl');

  test('every English message has a Dutch line', () {
    final missing = _messages(en).where((key) => !nl.containsKey(key)).toList();
    expect(missing, isEmpty, reason: 'add these to app_nl.arb');
  });

  test('a Dutch line only repeats the English one when that is meant', () {
    final untranslated = _messages(en).where((key) => nl[key] == en[key] && !_sameInDutch.contains(key)).toList();
    expect(untranslated, isEmpty, reason: 'translate these, or add them to _sameInDutch if Dutch keeps them');
  });

  test('the Dutch lines use the English placeholders', () {
    final broken = <String>[];
    for (final key in _messages(en)) {
      final dutch = nl[key];
      if (dutch is! String) continue;
      for (final name in _placeholders(en, key)) {
        if (!RegExp('\\{$name[},]').hasMatch(dutch)) broken.add('$key: {$name}');
      }
    }
    expect(broken, isEmpty);
  });
}
