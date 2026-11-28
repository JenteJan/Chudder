import 'package:flutter/material.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/language_names.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/util/subtitle_names.dart';
import 'package:chudder/util/subtitle_track_selection.dart';

/// The short values the player's buttons and the ⋯ menu show for a setting
/// (spec "Everywhere" 1): the language and no more for a track, "8 Mbps",
/// "1.25×". The pickers carry the detail.

/// A track's language by its everyday name: "English", never "ENGLISH - 5.1".
/// Before the server's list of languages has come in, the first part of the
/// server's own title for the track, which starts with the language.
String trackLanguage(BuildContext context, AudioAndSubStreamModel? stream, List<CultureDto> cultures) {
  if (stream == null || stream.index == -1) return context.localized.off;
  final code = normalizeLanguage(stream.language);
  final named = code.isEmpty ? '' : languageName(code, cultures);
  if (named.isNotEmpty && named != code.toUpperCase()) return named;
  final fromTitle = stream.displayTitle.split(' - ').first.trim();
  if (fromTitle.isNotEmpty) return fromTitle;
  if (named.isNotEmpty) return named;
  return stream.name.isNotEmpty ? stream.name : context.localized.unknown;
}

/// A subtitle track's name in a list of them: the server's title, with the
/// end of its file name when another track has the same one - two downloads
/// of one language were two identical lines.
String subtitleTrackLabel(List<SubStreamModel> all, SubStreamModel sub) {
  final twins = all.where((other) => other.displayTitle == sub.displayTitle).length > 1;
  if (!twins || !sub.isExternal || sub.fileName.isEmpty) return sub.displayTitle;
  final suffixes = distinctSubtitleSuffixes(all.map((s) => s.fileName).toList());
  final suffix = suffixes.elementAtOrNull(all.indexOf(sub)) ?? sub.fileName;
  return '${sub.displayTitle} · ${shortSubtitleName(suffix, max: 28)}';
}

/// "1×", "1.25×", "0.5×".
String speedLabel(double speed) {
  var text = speed.toStringAsFixed(2);
  text = text.replaceFirst(RegExp(r'0+$'), '');
  text = text.replaceFirst(RegExp(r'\.$'), '');
  return '$text×';
}

/// "Auto", "Original", "8 Mbps", "720 kbps" - the bitrate in words rather
/// than the enum's name.
String qualityLabel(BuildContext context, Bitrate bitrate) {
  final rate = bitrate.bitRate;
  if (rate == null || rate <= 0) return bitrate.label(context);
  if (rate < 1000000) return '${(rate / 1000).round()} kbps';
  final mbps = rate / 1000000;
  final text = mbps == mbps.roundToDouble() ? mbps.round().toString() : mbps.toStringAsFixed(1);
  return '$text Mbps';
}

/// One line under each fit in the scale picker.
String fitDescription(BuildContext context, BoxFit fit) => switch (fit) {
  BoxFit.contain => context.localized.videoScalingContainDesc,
  BoxFit.cover => context.localized.videoScalingCoverDesc,
  BoxFit.fill => context.localized.videoScalingFillDesc,
  BoxFit.fitWidth => context.localized.videoScalingFitWidthDesc,
  BoxFit.fitHeight => context.localized.videoScalingFitHeightDesc,
  BoxFit.none => context.localized.videoScalingNoneDesc,
  BoxFit.scaleDown => context.localized.videoScalingScaleDownDesc,
};

/// A codec as people know it: "Dolby Digital+", "AAC", "SubRip".
String codecName(String codec) {
  final value = codec.trim().toLowerCase();
  return switch (value) {
    '' => '',
    'aac' => 'AAC',
    'ac3' => 'Dolby Digital',
    'eac3' => 'Dolby Digital+',
    'truehd' => 'Dolby TrueHD',
    'dts' => 'DTS',
    'flac' => 'FLAC',
    'opus' => 'Opus',
    'vorbis' => 'Vorbis',
    'mp3' => 'MP3',
    'pcm_s16le' || 'pcm_s24le' => 'PCM',
    'subrip' || 'srt' => 'SubRip',
    'ass' => 'ASS',
    'ssa' => 'SSA',
    'webvtt' || 'vtt' => 'WebVTT',
    'pgssub' || 'pgs' => 'PGS',
    'dvdsub' || 'dvd_subtitle' => 'VobSub',
    'dvbsub' => 'DVB',
    'mov_text' => 'MOV text',
    _ => value.toUpperCase(),
  };
}

/// "5.1", "Stereo", "Mono".
String channelsName(AudioStreamModel stream) {
  final layout = stream.channelLayout.trim();
  if (layout.isNotEmpty) return layout.capitalize();
  return switch (stream.channels) {
    null || 0 => '',
    1 => 'Mono',
    2 => 'Stereo',
    final channels => '$channels ch',
  };
}

/// Whether the server's title for a subtitle says it carries the sounds as
/// well (SDH) or only the foreign lines (forced). The stream model keeps no
/// flags of its own for these.
bool subtitleIsSdh(SubStreamModel stream) {
  final text = '${stream.displayTitle} ${stream.title}'.toLowerCase();
  return RegExp(r'\bsdh\b|hearing|\bcc\b').hasMatch(text);
}

bool subtitleIsForced(SubStreamModel stream) =>
    '${stream.displayTitle} ${stream.title}'.toLowerCase().contains('forced');
