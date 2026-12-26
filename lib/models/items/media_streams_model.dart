import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/subtitles/local_subtitles_provider.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/items/media_source_choice.dart';
import 'package:chudder/profiles/browser_video.dart';
import 'package:chudder/profiles/web_profile.dart' show browserFormats;
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/video_properties.dart';

export 'package:chudder/models/items/media_source_choice.dart';

class MediaStreamsModel {
  final int? versionStreamIndex;
  final int? defaultAudioStreamIndex;
  final int? defaultSubStreamIndex;
  final List<VersionStreamModel> versionStreams;

  /// Whether the default tracks are the ones the language preferences asked
  /// for, rather than the server's or a pick made by hand.
  final bool fromPreference;

  /// Whether the default tracks were picked by hand, on a page, before
  /// playing: a choice remembered for a collection does not go over that.
  final bool pickedByHand;
  MediaStreamsModel({
    this.versionStreamIndex,
    this.defaultAudioStreamIndex,
    this.defaultSubStreamIndex,
    required this.versionStreams,
    this.fromPreference = false,
    this.pickedByHand = false,
  });

  VersionStreamModel? get currentVersionStream => versionStreams.elementAtOrNull(versionStreamIndex ?? 0);

  List<VideoStreamModel> get videoStreams => currentVersionStream?.videoStreams ?? [];
  List<AudioStreamModel> get audioStreams => currentVersionStream?.audioStreams ?? [];
  List<SubStreamModel> get subStreams => currentVersionStream?.subStreams ?? [];

  /// The one a player that is left to itself starts the file with, whatever
  /// was picked. The server has to be told of it: in a file whose tracks are
  /// none of them marked as the default it does not look at the sound at all,
  /// and says that a film plays whose sound does not.
  AudioStreamModel? get fileAudioStream =>
      audioStreams.firstWhereOrNull((stream) => stream.isDefault) ?? audioStreams.firstOrNull;

  /// Only -1 means somebody turned the audio off. No index at all means the
  /// server never said which track is the default - a film whose tracks carry
  /// no default flag and no language the account asks for - and that is the
  /// first track, not silence. Read as "off", it travelled through a reload
  /// as a remembered selection and muted the film.
  AudioStreamModel? get currentAudioStream {
    if (defaultAudioStreamIndex == -1) {
      return AudioStreamModel.no();
    }
    return audioStreams.firstWhereOrNull((element) => element.index == defaultAudioStreamIndex) ??
        audioStreams.firstOrNull;
  }

  SubStreamModel? get currentSubStream {
    if (defaultSubStreamIndex == -1 || defaultSubStreamIndex == null) {
      return SubStreamModel.no();
    }
    return subStreams.firstWhereOrNull((element) => element.index == defaultSubStreamIndex) ?? subStreams.firstOrNull;
  }

  DisplayProfile? get displayProfile {
    return DisplayProfile.fromVideoStreams(videoStreams);
  }

  Resolution? get resolution {
    return Resolution.fromVideoStream(videoStreams.firstOrNull);
  }

  String? get resolutionText {
    final stream = videoStreams.firstOrNull;
    if (stream == null) return null;
    return "${stream.width}x${stream.height}";
  }

  /// "4K SDR" of the version in use, or null when neither is known.
  String? get qualityLabel => videoQualityLabel(resolution, displayProfile);

  Widget? audioIcon(
    BuildContext context,
    Function()? onTap,
  ) {
    final audioStream = audioStreams.firstWhereOrNull((element) => element.isDefault) ?? audioStreams.firstOrNull;
    if (audioStream == null) return null;
    return DefaultVideoInformationBox(
      onTap: onTap,
      child: Text(
        audioStream.title,
      ),
    );
  }

  Widget subtitleIcon(
    BuildContext context,
    Function()? onTap,
  ) {
    return DefaultVideoInformationBox(
      onTap: onTap,
      child: Icon(
        subStreams.isNotEmpty ? Icons.subtitles_rounded : Icons.subtitles_off_outlined,
      ),
    );
  }

  /// The versions in [mediaSource], with the one called [mediaSourceId] as
  /// the current version and its default tracks as the defaults. Without an
  /// id, or with one the list does not hold, that is the first version.
  static MediaStreamsModel fromMediaStreamsList(
    List<dto.MediaSourceInfo>? mediaSource,
    Ref ref, {
    String? mediaSourceId,
  }) {
    final chosen = mediaSource.sourceFor(mediaSourceId);
    final chosenIndex = chosen == null ? -1 : mediaSource!.indexOf(chosen);
    return MediaStreamsModel(
        versionStreamIndex: chosenIndex > 0 ? chosenIndex : null,
        defaultAudioStreamIndex: chosen?.defaultAudioStreamIndex,
        defaultSubStreamIndex: chosen?.defaultSubtitleStreamIndex,
        versionStreams: mediaSource?.mapIndexed(
              (index, element) {
                final streams = element.mediaStreams ?? [];
                return VersionStreamModel(
                    name: element.name ?? "",
                    index: index,
                    id: element.id,
                    browser: kIsWeb ? browserFormats(element) : null,
                    defaultAudioStreamIndex: element.defaultAudioStreamIndex,
                    defaultSubStreamIndex: element.defaultSubtitleStreamIndex,
                    videoStreams: streams
                        .where((element) => element.type == dto.MediaStreamType.video)
                        .map(
                          (e) => VideoStreamModel.fromMediaStream(e),
                        )
                        .sortByExternal(),
                    audioStreams: streams
                        .where((element) => element.type == dto.MediaStreamType.audio)
                        .map(
                          (e) => AudioStreamModel.fromMediaStream(e),
                        )
                        .sortByExternal(),
                    subStreams: [
                      ...streams
                          .where((element) => element.type == dto.MediaStreamType.subtitle)
                          .map(
                            (sub) => SubStreamModel.fromMediaStream(sub, ref),
                          )
                          .sortByExternal(),
                      // Files kept on this device for this video, after the
                      // server's own.
                      ...ref.read(localSubtitlesProvider.notifier).forSource(element.id).map((s) => s.toStream()),
                    ]);
              },
            ).toList() ??
            []);
  }

  /// A copy without the subtitle stream at [index] — used to optimistically
  /// drop a just-deleted external subtitle from the pickers, because the
  /// server's PlaybackInfo can keep listing it until its metadata refresh
  /// lands.
  MediaStreamsModel removeSubtitleStream(int index) {
    return copyWith(
      versionStreams: versionStreams
          .map((v) => VersionStreamModel(
                name: v.name,
                index: v.index,
                id: v.id,
                browser: v.browser,
                defaultAudioStreamIndex: v.defaultAudioStreamIndex,
                defaultSubStreamIndex: v.defaultSubStreamIndex,
                videoStreams: v.videoStreams,
                audioStreams: v.audioStreams,
                subStreams: v.subStreams.where((s) => s.index != index).toList(),
              ))
          .toList(),
    );
  }

  /// A copy whose current version carries [subStreams] instead of its own —
  /// used after the server re-listed an item's subtitle files (a download or
  /// a refresh), so the pickers show the new list while playback continues.
  MediaStreamsModel replaceSubtitleStreams(List<SubStreamModel> subStreams) {
    final currentIndex = versionStreamIndex ?? 0;
    return copyWith(
      versionStreams: versionStreams
          .mapIndexed((index, v) => index != currentIndex
              ? v
              : VersionStreamModel(
                  name: v.name,
                  index: v.index,
                  id: v.id,
                  browser: v.browser,
                  defaultAudioStreamIndex: v.defaultAudioStreamIndex,
                  defaultSubStreamIndex: v.defaultSubStreamIndex,
                  videoStreams: v.videoStreams,
                  audioStreams: v.audioStreams,
                  subStreams: subStreams,
                ))
          .toList(),
    );
  }

  MediaStreamsModel copyWith({
    int? versionStreamIndex,
    int? defaultAudioStreamIndex,
    int? defaultSubStreamIndex,
    List<VersionStreamModel>? versionStreams,
    bool? fromPreference,
    bool? pickedByHand,
  }) {
    final streamIndexChanged = versionStreamIndex != this.versionStreamIndex && versionStreamIndex != null;
    final currentVersionStreams = versionStreams ?? this.versionStreams;
    // A track set by hand is no longer the preferences' doing.
    final picked = defaultAudioStreamIndex != null || defaultSubStreamIndex != null || streamIndexChanged;
    return MediaStreamsModel(
      fromPreference: fromPreference ?? (picked ? false : this.fromPreference),
      pickedByHand: pickedByHand ?? this.pickedByHand,
      versionStreamIndex: versionStreamIndex ?? this.versionStreamIndex,
      defaultAudioStreamIndex: streamIndexChanged
          ? currentVersionStreams.elementAtOrNull(versionStreamIndex)?.defaultAudioStreamIndex
          : defaultAudioStreamIndex ?? this.defaultAudioStreamIndex,
      defaultSubStreamIndex: streamIndexChanged
          ? currentVersionStreams.elementAtOrNull(versionStreamIndex)?.defaultSubStreamIndex
          : defaultSubStreamIndex ?? this.defaultSubStreamIndex,
      versionStreams: versionStreams ?? this.versionStreams,
    );
  }

  /// These tracks with the ones picked by hand in [earlier] - the same item,
  /// read again - wherever this copy still has them. Unchanged when nothing
  /// was picked by hand.
  MediaStreamsModel keepingPickOf(MediaStreamsModel? earlier) {
    if (earlier == null || !earlier.pickedByHand) return this;
    var kept = this;
    final version = earlier.versionStreamIndex;
    if (version != null && version != versionStreamIndex && version < versionStreams.length) {
      kept = kept.copyWith(versionStreamIndex: version);
    }
    final audio = earlier.defaultAudioStreamIndex;
    final sub = earlier.defaultSubStreamIndex;
    return kept.copyWith(
      defaultAudioStreamIndex: audio == -1 || kept.audioStreams.any((stream) => stream.index == audio) ? audio : null,
      defaultSubStreamIndex: sub == -1 || kept.subStreams.any((stream) => stream.index == sub) ? sub : null,
      pickedByHand: true,
    );
  }

  @override
  String toString() {
    return 'MediaStreamsModel(defaultAudioStreamIndex: $defaultAudioStreamIndex, defaultSubStreamIndex: $defaultSubStreamIndex, videoStreams: $videoStreams, audioStreams: $audioStreams, subStreams: $subStreams)';
  }
}

class StreamModel {
  final String name;
  final String codec;
  final bool isDefault;
  final bool isExternal;
  final int index;
  StreamModel({
    required this.name,
    required this.codec,
    required this.isDefault,
    required this.isExternal,
    required this.index,
  });
}

class AudioAndSubStreamModel extends StreamModel {
  final String language;
  final String displayTitle;
  AudioAndSubStreamModel({
    required this.displayTitle,
    required super.name,
    required super.codec,
    required super.isDefault,
    required super.isExternal,
    required super.index,
    required this.language,
  });
}

class VersionStreamModel {
  final BrowserFormats? browser;
  final String name;
  final int index;
  final String? id;
  final int? defaultAudioStreamIndex;
  final int? defaultSubStreamIndex;
  final List<VideoStreamModel> videoStreams;
  final List<AudioStreamModel> audioStreams;
  final List<SubStreamModel> subStreams;

  String get detailedResolutionLabel {
    final stream = videoStreams.firstOrNull;
    if (stream == null) return "Unknown";
    return videoQualityLabel(Resolution.fromVideoStream(stream), DisplayProfile.fromVideoStream(stream)) ?? "Unknown";
  }

  VersionStreamModel({
    this.browser,
    required this.name,
    required this.index,
    this.id,
    required this.defaultAudioStreamIndex,
    required this.defaultSubStreamIndex,
    required this.videoStreams,
    required this.audioStreams,
    required this.subStreams,
  });
}

class VideoStreamModel extends StreamModel {
  final int width;
  final int height;
  final int? bitRate;
  final double frameRate;
  final bool isInterlaced;
  final String? videoDoViTitle;
  final VideoRangeType? videoRangeType;
  VideoStreamModel({
    required super.name,
    required super.codec,
    required super.isDefault,
    required super.isExternal,
    required super.index,
    required this.videoDoViTitle,
    required this.videoRangeType,
    required this.bitRate,
    required this.width,
    required this.height,
    required this.frameRate,
    this.isInterlaced = false,
  });

  factory VideoStreamModel.fromMediaStream(dto.MediaStream stream) {
    return VideoStreamModel(
      name: stream.title ?? "",
      isDefault: stream.isDefault ?? false,
      codec: stream.codec ?? "",
      videoDoViTitle: stream.videoDoViTitle,
      bitRate: stream.bitRate,
      videoRangeType: stream.videoRangeType,
      width: stream.width ?? 0,
      height: stream.height ?? 0,
      frameRate: stream.realFrameRate ?? 24,
      isInterlaced: stream.isInterlaced ?? false,
      isExternal: stream.isExternal ?? false,
      index: stream.index ?? -1,
    );
  }

  /// Whether the server says the picture is HDR, Dolby Vision included.
  bool get isHdr => switch (videoRangeType) {
    null || VideoRangeType.swaggerGeneratedUnknown || VideoRangeType.unknown || VideoRangeType.sdr => false,
    _ => true,
  };

  String get prettyName {
    return "${Resolution.fromVideoStream(this)?.value} - ${DisplayProfile.fromVideoStream(this).value} - (${codec.toUpperCase()})";
  }

  @override
  String toString() {
    return 'VideoStreamModel(width: $width, height: $height, frameRate: $frameRate, videoDoViTitle: $videoDoViTitle, videoRangeType: $videoRangeType)';
  }
}

//Instead of using sortBy(a.isExternal etc..) this one seems to be more consistent for some reason
extension SortByExternalExtension<T extends StreamModel> on Iterable<T> {
  List<T> sortByExternal() {
    return [...where((element) => !element.isExternal), ...where((element) => element.isExternal)];
  }
}

class AudioStreamModel extends AudioAndSubStreamModel {
  final String channelLayout;
  final int? sampleRate;
  final int? channels;
  final int? bitRate;
  final int? bitDepth;
  final String? profile;
  final dto.AudioSpatialFormat? spatialFormat;

  AudioStreamModel({
    required super.displayTitle,
    required super.name,
    required super.codec,
    required super.isDefault,
    required super.isExternal,
    required super.index,
    required super.language,
    required this.channelLayout,
    required this.sampleRate,
    required this.channels,
    required this.bitRate,
    required this.bitDepth,
    required this.profile,
    required this.spatialFormat,
  });

  factory AudioStreamModel.fromMediaStream(dto.MediaStream stream) {
    return AudioStreamModel(
      displayTitle: stream.displayTitle ?? "",
      name: stream.title ?? "",
      isDefault: stream.isDefault ?? false,
      codec: stream.codec ?? "",
      language: stream.language ?? "Unknown",
      channelLayout: stream.channelLayout ?? "",
      sampleRate: stream.sampleRate,
      channels: stream.channels,
      bitRate: stream.bitRate,
      bitDepth: stream.bitDepth,
      profile: stream.profile,
      spatialFormat: stream.audioSpatialFormat,
      isExternal: stream.isExternal ?? false,
      index: stream.index ?? -1,
    );
  }

  String label(BuildContext context) {
    if (index == -1) {
      return context.localized.off;
    } else {
      return displayTitle;
    }
  }

  String get title =>
      [name, language, codec, channelLayout].nonNulls.where((element) => element.isNotEmpty).join(' - ');

  String get shortTitle {
    final parts = [language, channelLayout].nonNulls.where((element) => element.isNotEmpty).toList();
    if (parts.isEmpty) {
      return displayTitle;
    } else {
      return parts.nonNulls.where((element) => element.isNotEmpty).join(' - ').toUpperCase();
    }
  }

  AudioStreamModel.no({
    super.name = 'Off',
    super.displayTitle = 'Off',
    super.language = '',
    super.codec = '',
    this.channelLayout = '',
    this.sampleRate,
    this.channels,
    this.bitRate,
    this.bitDepth,
    this.profile,
    this.spatialFormat,
    super.isDefault = false,
    super.isExternal = false,
    super.index = -1,
  });
}

/// The server's address for a subtitle it hands out as a file of its own,
/// relative to the server.
///
/// The server names the file after the format the profile asked for, and
/// converts a text track to any text format when asked: the SubRip copy is
/// what mpv is given, and what the app reads for a browser (see
/// BrowserSubtitles). ASS and SSA come as they are.
///
/// In a browser, null when the server gave no address: the track is inside
/// the stream or drawn into the picture. Elsewhere such a track keeps the
/// empty address it always had.
String? subtitleDeliveryPath(String? deliveryUrl, {bool browser = kIsWeb}) {
  final uri = Uri.tryParse(deliveryUrl ?? '');
  if (browser && (uri == null || uri.path.isEmpty)) return null;
  return uri?.replace(path: uri.path.replaceAll('.vtt', '.srt')).toString();
}

class SubStreamModel extends AudioAndSubStreamModel {
  String id;
  String title;
  String? url;

  /// Where the file sits on the server, for external subtitles only.
  ///
  /// Two downloads of the same language are the same line in a picker and
  /// carry the same display title, so the file name is the only thing that
  /// tells them apart - and the only thing that finds one again after the
  /// server has renumbered the streams.
  String? path;
  bool supportsExternalStream;
  SubStreamModel({
    required super.name,
    required this.id,
    required this.title,
    required super.displayTitle,
    required super.language,
    this.url,
    this.path,
    required super.codec,
    required super.isDefault,
    required super.isExternal,
    required super.index,
    this.supportsExternalStream = false,
  });

  SubStreamModel.no({
    super.name = 'Off',
    this.id = 'Off',
    this.title = 'Off',
    super.displayTitle = 'Off',
    super.language = '',
    this.url = '',
    this.path,
    super.codec = '',
    super.isDefault = false,
    super.isExternal = false,
    super.index = -1,
    this.supportsExternalStream = false,
  });

  String label(BuildContext context) {
    if (index == -1) {
      return context.localized.off;
    } else {
      return displayTitle;
    }
  }

  /// [url] where it is a file's: a track the server gives no address has the
  /// server's own (see [subtitleDeliveryPath]).
  String? get fileUrl {
    final url = this.url;
    if (url == null || !url.startsWith('http')) return url;
    return Uri.tryParse(url)?.pathSegments.lastOrNull?.contains('.') == true ? url : null;
  }

  /// The file this subtitle was read from, or nothing for a track that lives
  /// inside the media container.
  String get fileName {
    final value = path;
    if (value == null || value.isEmpty) return '';
    final separator = value.lastIndexOf(RegExp(r'[\\/]'));
    return separator == -1 ? value : value.substring(separator + 1);
  }

  String get shortTitle {
    final parts = [language].nonNulls.where((element) => element.isNotEmpty).toList();
    if (parts.isEmpty) {
      return displayTitle;
    } else {
      return parts.nonNulls.where((element) => element.isNotEmpty).join(' - ').toUpperCase();
    }
  }

  factory SubStreamModel.fromMediaStream(dto.MediaStream stream, Ref ref) {
    final relativeUrl = subtitleDeliveryPath(stream.deliveryUrl);
    final subStreamUrl = relativeUrl == null ? null : buildServerUrl(ref, relativeUrl: relativeUrl);

    return SubStreamModel(
      name: stream.title ?? "",
      title: stream.title ?? "",
      displayTitle: stream.displayTitle ?? "",
      language: stream.language ?? "Unknown",
      isDefault: stream.isDefault ?? false,
      codec: stream.codec ?? "",
      path: stream.path,
      id: stream.hashCode.toString(),
      supportsExternalStream: stream.supportsExternalStream ?? false,
      url: subStreamUrl,
      isExternal: stream.isExternal ?? false,
      index: stream.index ?? -1,
    );
  }

  SubStreamModel copyWith({
    String? name,
    String? id,
    String? title,
    String? displayTitle,
    String? language,
    ValueGetter<String?>? url,
    ValueGetter<String?>? path,
    String? codec,
    bool? isDefault,
    bool? isExternal,
    int? index,
    bool? supportsExternalStream,
  }) {
    return SubStreamModel(
      name: name ?? this.name,
      id: id ?? this.id,
      title: title ?? this.title,
      displayTitle: displayTitle ?? this.displayTitle,
      language: language ?? this.language,
      url: url != null ? url() : this.url,
      path: path != null ? path() : this.path,
      supportsExternalStream: supportsExternalStream ?? this.supportsExternalStream,
      codec: codec ?? this.codec,
      isDefault: isDefault ?? this.isDefault,
      isExternal: isExternal ?? this.isExternal,
      index: index ?? this.index,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'name': name,
      'id': id,
      'title': title,
      'displayTitle': displayTitle,
      'language': language,
      'url': url,
      'path': path,
      'supportsExternalStream': supportsExternalStream,
      'codec': codec,
      'isExternal': isExternal,
      'isDefault': isDefault,
      'index': index,
    };
  }

  factory SubStreamModel.fromMap(Map<String, dynamic> map) {
    return SubStreamModel(
      name: map['name'] ?? '',
      id: map['id'] ?? '',
      title: map['title'] ?? '',
      displayTitle: map['displayTitle'] ?? '',
      language: map['language'] ?? '',
      url: map['url'],
      path: map['path'],
      supportsExternalStream: map['supportsExternalStream'] ?? false,
      codec: map['codec'] ?? '',
      isDefault: map['isDefault'] ?? false,
      isExternal: map['isExternal'] ?? false,
      index: map['index'] ?? -1,
    );
  }

  String toJson() => json.encode(toMap());

  factory SubStreamModel.fromJson(String source) => SubStreamModel.fromMap(json.decode(source));

  @override
  String toString() {
    return 'SubFile(title: $title, displayTitle: $displayTitle, language: $language, url: $url, isExternal: $isExternal)';
  }
}
