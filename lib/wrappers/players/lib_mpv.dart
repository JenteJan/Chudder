import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:audio_session/audio_session.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart' as logging;
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:media_kit_video/media_kit_video.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/audio_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/subtitles/subtitle_cues.dart';
import 'package:chudder/models/subtitles/subtitle_time_map.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_recovery.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/subtitle_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/util/adaptive_quality.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/util/gpu_memory.dart';
import 'package:chudder/util/system_memory.dart';
import 'package:chudder/wrappers/players/airplay_output.dart';
import 'package:chudder/wrappers/players/video_surface.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/screens/video_player/video_player_route.dart';
import 'package:chudder/util/subtitle_font.dart';
import 'package:chudder/util/subtitle_position_calculator.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/browser_conversion_open.dart'
    if (dart.library.js_interop) 'package:chudder/wrappers/players/browser_conversion_open_web.dart';
import 'package:chudder/wrappers/players/browser_subtitles.dart';
import 'package:chudder/wrappers/players/frame_rate_request.dart';
import 'package:chudder/wrappers/players/mpv_properties.dart'
    if (dart.library.html) 'package:chudder/stubs/web/mpv_properties_web.dart';
import 'package:chudder/wrappers/players/player_states.dart';
import 'package:chudder/wrappers/players/scrub_seeker.dart';
import 'package:chudder/wrappers/players/seek_stall_judge.dart';
import 'package:chudder/wrappers/players/stream_break.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/mpv_colour_space_hdr_output.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';
import 'package:chudder/wrappers/players/video_texture_size.dart';
import 'package:chudder/wrappers/players/mpv_layer_output.dart';
import 'package:chudder/wrappers/players/mpv_audio_return.dart';
import 'package:chudder/wrappers/players/mpv_contexts.dart';
import 'package:chudder/wrappers/players/mpv_deband.dart';
import 'package:chudder/wrappers/players/mpv_file_opening.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';
import 'package:chudder/wrappers/players/mpv_conversion_open.dart';
import 'package:chudder/wrappers/players/mpv_resume.dart';
import 'package:chudder/wrappers/players/mpv_deinterlace.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';
import 'package:chudder/wrappers/players/mpv_surface_hdr_output.dart';
import 'package:chudder/wrappers/players/mpv_shader_cache.dart';
import 'package:chudder/wrappers/players/playback_diagnostics.dart';
import 'package:chudder/wrappers/players/mpv_sound.dart';
import 'package:chudder/wrappers/players/upscaling_guard.dart';
import 'package:chudder/wrappers/players/mpv_start_tracks.dart';
import 'package:chudder/wrappers/players/passthrough_volume.dart';
import 'package:chudder/wrappers/players/subtitle_server_copy.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/video_hole.dart';

// Lands in cast_log.txt, where the subtitle picker's choices can be read
// back after a session.
final _log = logging.Logger('Playback');

/// Subtitle formats that are pictures rather than text: PGS from Blu-rays,
/// VobSub and DVB from DVDs and broadcasts.
///
/// Both vocabularies are listed. The server names a DVD track `dvdsub` and
/// mpv names the same track `dvd_subtitle`, and the name that arrives here is
/// whichever side the track came from - so a list holding only one of the two
/// made a picture track look like text every time mpv answered.
const _bitmapSubtitleCodecs = {
  'pgssub',
  'pgs',
  'hdmv_pgs_subtitle',
  'dvdsub',
  'vobsub',
  'dvd_subtitle',
  'dvbsub',
  'dvb_subtitle',
  'xsub',
};

bool isBitmapSubtitleCodec(String codec) => _bitmapSubtitleCodecs.contains(codec.toLowerCase());

/// Whether the app has to draw a DVD's picture subtitles itself (see
/// PgsSubtitlesNotifier): where mpv does not draw the picture ([plan]), and
/// in a browser, whose video element shows no picture subtitle - the server
/// hands PGS and DVD tracks to a browser as files of their own, and nothing
/// else would draw them.
bool appDrawsPictureSubtitles({required bool browser, required VideoOutputPlan plan}) =>
    browser || !plan.mpvDraws;

/// Whether a browser reads [stream] as a text file of its own (see
/// BrowserSubtitles): not a picture track, which the app draws instead.
bool browserReadsSubtitleFile(SubStreamModel stream) {
  final url = stream.url;
  return url != null && url.isNotEmpty && !isBitmapSubtitleCodec(stream.codec);
}

/// The picture subtitles that were drawn for a television: a few hundred
/// pixels wide, blocky once a window stretches them. A Blu-ray's PGS is not
/// one of them - it is sharp at full size and blurring it only softens it.
const _lowResolutionSubtitleCodecs = {'dvdsub', 'vobsub', 'dvd_subtitle', 'dvbsub', 'dvb_subtitle', 'xsub'};

/// How much of a blur softens a low resolution subtitle, on mpv's 0 to 3
/// scale - roughly what the same subtitle looked like on a television.
const _pictureSubtitleBlur = 1.0;

/// Whether an ASS track's header shows a plain one: a single style and no
/// fonts of its own, which is what a converted SRT looks like. Those carry
/// nothing libass would add but the author's size, drawn into the video's own
/// resolution - on a standard-definition episode a large, soft line - so the
/// app draws them in the subtitle settings' look instead. Styled tracks, with
/// signs, karaoke or several speakers' styles, stay with libass.
bool isPlainAssHeader(String header) {
  final lines = header.split('\n').map((line) => line.trim());
  if (lines.any((line) => line.toLowerCase() == '[fonts]')) return false;
  return lines.where((line) => line.startsWith('Style:')).length <= 1;
}

/// Whether this build's mpv can pass surround sound through as it is.
///
/// On Android this takes Chudder's own libmpv, which the media_kit fork
/// ships: media-kit's stock build has no spdif muxer, so mpv's passthrough
/// decoder failed without a word and the film never started, and its audio
/// output squeezed every format into 48 kHz stereo.
bool get passthroughSupported => !kIsWeb && defaultTargetPlatform != TargetPlatform.iOS;

/// The subtitle settings as mpv's options, for the text mpv draws when
/// libass is on: text tracks (SRT, WebVTT) that mpv turns into its own plain
/// style. A styled ASS track keeps its author's look; a plain one is drawn
/// by the app (see [isPlainAssHeader]).
///
/// mpv measures in pixels of a 720-line window and grows them with the
/// window's height; the app draws [SubtitleSettingsModel.fontSize] at a
/// 1080-line one, so lengths are two thirds. The outline is half the stroke
/// the app draws (that one straddles the letter's edge), and the shadow sits
/// where the app's falls. A background box takes the outline's place, as it
/// does in libass.
///
/// With [fontsDir] - the folder of the app's own subtitle font, where mpv can
/// read it - the letters are the app's Open Sans. libass sizes a font by its
/// whole height, top of the tallest letter to the foot of the lowest, where
/// Flutter sizes it by the em; for Open Sans that height is 1.44 em, so the
/// size is that much larger for the letters to come out the same.
///
/// The text's foot is put where the app puts it for one line: the position
/// setting is where the middle of the app's text sits, so the margin is that
/// less half a line, and the app's 16 px from the edge.
///
/// What still differs: the app grows its text with the square root of the
/// window's area and never past 1080p's size, mpv with the height only and
/// without a ceiling, so on a big monitor in a window mpv's text is larger;
/// libass grows several lines upwards from the foot where the app centres
/// them on the position; libass's shadow is a hard copy where the app's is
/// blurred, and its box has square corners; and the app lifts its text over
/// the player's controls, which mpv does not know about.
Map<String, String> mpvTextSubtitleStyle(SubtitleSettingsModel style, {String? fontsDir}) {
  const scale = 720 / 1080;
  String color(Color color) =>
      '#${[color.a, color.r, color.g, color.b].map((c) => (c * 255).round().toRadixString(16).padLeft(2, '0')).join()}'
          .toUpperCase();
  final box = style.backGroundColor.a > 0.01;
  final ownFont = fontsDir != null;
  // The app's text, one line of it at 1.4 lines' height, centred on the
  // position, inside 16 px from the edges of a 1080-line window.
  const inset = 16.0;
  final foot = inset + (1080 - 2 * inset) * style.verticalOffset - style.fontSize * 1.4 / 2;
  return {
    'sub-font-size': (style.fontSize * (ownFont ? _openSansAssHeight : 1)).times(scale),
    'sub-bold': style.fontWeight.value >= 600 ? 'yes' : 'no',
    'sub-color': color(style.color),
    'sub-border-style': box ? 'opaque-box' : 'outline-and-shadow',
    'sub-border-color': color(box ? style.backGroundColor : style.outlineColor),
    'sub-border-size': (box ? style.fontSize / 6 : style.outlineSize * style.fontSize / 60).times(scale),
    'sub-shadow-offset': (style.shadow > 0.01 ? style.fontSize / 40 : 0.0).times(scale),
    'sub-back-color': color(Colors.black.withValues(alpha: style.shadow.clamp(0.0, 1.0))),
    // Sized and placed against the window, as the app's text is, not the
    // picture: into the black bars when there are some.
    'sub-scale-with-window': 'yes',
    'sub-use-margins': 'yes',
    // Whole numbers: mpv's margins are integers, and it refused "52.5", which
    // left the text on mpv's default margins instead.
    'sub-margin-y': math.max(0.0, foot).timesWhole(scale),
    'sub-margin-x': (inset + 16).timesWhole(scale),
    // A picture subtitle (PGS) moves by this; text sits on its margin, which
    // is always above where this would put it.
    'sub-pos': '${SubtitlePositionCalculator.mpvSubtitlePosition(style.verticalOffset)}',
    if (ownFont) ...{
      'sub-fonts-dir': fontsDir,
      'sub-font': 'Open Sans',
    },
  };
}

/// Open Sans's whole height (Windows ascent plus descent) in ems: what libass
/// sizes a font by. See [mpvTextSubtitleStyle].
const _openSansAssHeight = (2302 + 651) / 2048;

extension on double {
  String times(double factor) => (this * factor).toStringAsFixed(1);
  String timesWhole(double factor) => '${(this * factor).round()}';
}

/// Whether passing sound through takes the sound device for mpv alone, on
/// [platform]: on Windows and macOS mpv opens the device exclusively for
/// every format it does not decode (WASAPI exclusive mode; CoreAudio's
/// exclusive output), whatever audio-exclusive says. Nothing else plays sound
/// while such a track does.
bool passthroughTakesDevice([TargetPlatform? platform]) => switch (platform ?? defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.macOS => true,
      _ => false,
    };

/// The mpv options for passing [formats] through to the receiver on
/// [platform] (none: everything decoded).
///
/// mpv keeps one audio output open from track to track and file to file
/// (gapless-audio=yes) and converts every track into its format, which saves
/// reopening the device when a 5.1 track follows a stereo one. A passed
/// through track cannot be converted into anything, nor anything into it: with
/// passthrough on, a switch between a passed through and a decoded track, in
/// a film or from one file to the next, left mpv with no audio at all. "weak"
/// reopens the output when the format changes and keeps it otherwise.
Map<String, String> mpvPassthroughOptions(List<String> formats, TargetPlatform platform) => {
      'audio-spdif': formats.join(','),
      'gapless-audio': formats.isEmpty ? 'yes' : 'weak',
      // Decoded sound shares the device with other apps: mpv takes it only
      // for a passed through track, by itself (see [passthroughTakesDevice]).
      // With audio-exclusive=yes every film had the device to itself, a
      // stereo one too, once TrueHD or DTS-HD was among the formats.
      if (passthroughTakesDevice(platform)) 'audio-exclusive': 'no',
    };

/// An unknown Android output cannot confirm the IEC carrier. A rejected
/// carrier can hang AudioTrack before mpv gets a chance to decode locally.
@visibleForTesting
Future<List<String>> androidPassthroughFormats(
  List<String> requested,
  Future<List<String>?> Function() probe,
  void Function(Object) onError,
) async {
  if (requested.isEmpty) return const [];
  try {
    final supported = await probe();
    return supported == null ? const [] : requested.where(supported.contains).toList();
  } catch (error) {
    onError(error);
    return const [];
  }
}

/// Whether mpv draws the picture with [settings]: not where a television
/// hands the decoded frames straight to the screen (vo=mediacodec_embed,
/// below), and there debanding and libass, which work on mpv's drawing,
/// change nothing.
bool mpvDrawsPicture(VideoPlayerSettingsModel settings) =>
    VideoOutputPlan.here(hardwareAccel: settings.hardwareAccel, layerActive: false).mpvDraws;

/// Whether mpv draws the picture on the graphics card with [settings]:
/// debanding, upscaling, HDR and the choice of renderer only do something
/// there. On Windows it falls back to the processor by itself too, on a
/// machine whose graphics card will not do.
bool mpvDrawsOnGpu(VideoPlayerSettingsModel settings) =>
    mpvDrawsPicture(settings) &&
    !VideoOutputPlan.here(hardwareAccel: settings.hardwareAccel, layerActive: false).software &&
    mpvRendererInUse.value != 'sw';

/// Whether libass draws the subtitles with [settings]. Where mpv does not
/// draw the picture the setting is hidden, but a stored "on" would still
/// hand styled ASS to a libass nobody sees, and the track vanished; there
/// the app's own subtitle drawing takes it instead.
bool libassDraws(VideoPlayerSettingsModel settings) =>
    !kIsWeb && settings.useLibass && mpvDrawsPicture(settings);

/// mpv's id for the subtitle track titled [title], read from its `track-list`
/// through [property]; null when there is none.
@visibleForTesting
Future<String?> subtitleTrackIdByTitle(Future<String> Function(String name) property, String title) async {
  final count = int.tryParse(await property('track-list/count')) ?? 0;
  for (var i = count - 1; i >= 0; i--) {
    if (await property('track-list/$i/type') != 'sub') continue;
    if (await property('track-list/$i/title') != title) continue;
    final id = await property('track-list/$i/id');
    return id.isEmpty ? null : id;
  }
  return null;
}

/// How many megabytes of film mpv keeps ahead of the picture and behind it,
/// for a machine with [totalBytes] of memory (null where that cannot be read)
/// and the buffer setting [bufferSizeMb].
///
/// Ahead: 150 MB where the machine can spare it. On a 1.4 GB television box
/// that much of a remux, on top of the app, is what sends it into swap, so a
/// fortieth of the memory there - never below the buffer setting, which may
/// itself be set above 150.
///
/// Behind: the buffer setting (what media_kit gave it), but no more than an
/// eightieth of the memory, and 16 MB at least. Seeking back a little stays
/// in memory everywhere; a television no longer keeps as much behind the
/// picture as ahead of it, nor a buffer setting of 256 MB in both directions.
({int ahead, int back}) demuxerCacheMegabytes({required int? totalBytes, required int bufferSizeMb}) {
  if (totalBytes == null || totalBytes <= 0) return (ahead: 150, back: bufferSizeMb);
  final totalMb = totalBytes >> 20;
  final ahead = math.max(bufferSizeMb, math.min(totalMb ~/ 40, 150));
  final back = math.min(bufferSizeMb, math.max(totalMb ~/ 80, 16));
  return (ahead: ahead, back: back);
}

/// Options only some libmpv builds know, set with any error ignored so a
/// libmpv without them (the stock Windows DLL) plays as before.
///
/// `demuxer-cache-unselected-audio` (chudder-lab's mpv-audio-switch patch,
/// in the Android libmpv) keeps the other audio tracks' packets in the
/// cache, so switching audio tracks continues from memory instead of a
/// refresh seek that reads the file again over the network.
///
/// `target-contrast=inf` keeps black black under gpu-next. Its `auto`
/// takes a target that is not PQ or HLG - Windows' linear scRGB texture -
/// for a 1000:1 panel, and lifts the film's black to target-peak / 1000:
/// 1 nit at a target-peak of 1000, which greys out dark scenes. With `inf`
/// black stays 0, shadows match the compatibility renderer (which ignores
/// the option), and mid-tones and highlights are unchanged. Measured with
/// PQ steps through the shipped libmpv.
const mpvOptionalOptions = {'demuxer-cache-unselected-audio': 'yes', 'target-contrast': 'inf'};

/// Sets each of [options] through [setProperty], carrying on past one the
/// libmpv refuses.
@visibleForTesting
Future<void> setOptionalMpvOptions(
  Map<String, String> options,
  Future<void> Function(String name, String value) setProperty,
) async {
  for (final MapEntry(:key, :value) in options.entries) {
    try {
      await setProperty(key, value);
    } catch (_) {}
  }
}

/// Whether mpv's `demuxer-cache-state` ([state], as mpv writes it out) says
/// the read-ahead has reached the end of the file.
@visibleForTesting
bool demuxerCacheReachedEnd(String? state) => state != null && RegExp(r'"eof"\s*:\s*true').hasMatch(state);

/// What a load that has not come in after a while does next.
enum LoadRetry { giveUp, keepWaiting, reopen }

/// The next step for a load still waiting: give up once [pastCap] (a minute
/// of tries), wait on while mpv has the file open ([idleActive] `no`: a
/// transcode the server is slow to start, which an open from scratch put
/// back at the start of that wait every five seconds, so it never started),
/// else open it again - mpv has nothing open, the open failed.
@visibleForTesting
LoadRetry nextLoadRetry({required bool pastCap, required String? idleActive}) {
  if (pastCap) return LoadRetry.giveUp;
  if (idleActive == 'no') return LoadRetry.keepWaiting;
  return LoadRetry.reopen;
}

/// Test builds: the mpv renderer from CHUDDER_MPV_RENDERER (gpu or
/// gpu-next), ahead of the setting; null when unset.
String? get mpvRendererOverride {
  if (kIsWeb) return null;
  return Platform.environment['CHUDDER_MPV_RENDERER'];
}

class LibMPV extends BasePlayer implements SaysVolumeControl {
  /// Test probes: the native mpv player and the video controller.
  @visibleForTesting
  dynamic get debugNative => _player?.platform;

  /// Puts [player] behind this one as it is, without [init]: for tests that
  /// follow what mpv is told.
  @visibleForTesting
  set debugMpv(mpv.Player player) => _player = player;
  @visibleForTesting
  VideoController? get debugController => _controller;

  /// [mayUseLayer]: the film player, whose picture may go to the layer under
  /// the app (see VideoSurface). There is one layer: the photo
  /// viewer's clips and the music queue keep to the texture.
  LibMPV({this.mayUseLayer = false});

  final bool mayUseLayer;

  /// Where a text track inside the film can be had as a file, for a switch
  /// that does not hold the film up (see [pickSubtitleServerCopy]).
  SubtitleCopyAddress? subtitleCopyAddress;

  mpv.Player? _player;
  VideoController? _controller;

  /// How the picture reaches the screen, worked out at [init].
  VideoOutputPlan _plan = VideoOutputPlan.plain;

  /// The file went back to [VideoOutputPlan.hwdecFallback] (see [_checkHwdec]).
  bool _hwdecFellBack = false;
  Timer? _hwdecCheck;

  /// mpv in the layer under the app, while the plan has one ([_plan.layer]).
  MpvLayerOutput? _layer;
  /// The texture sized to the window rather than the film, where media_kit
  /// lets it be (see VideoTextureSize).
  VideoTextureSize? _textureSize;

  /// What [setVideoOutputEnabled] last asked for.
  bool _videoOutputWanted = true;

  /// The picture's size, for placing the surface; null until it is known.
  final ValueNotifier<Size?> _videoSize = ValueNotifier(null);

  @override
  ValueListenable<Size?> get shownVideoSize => _videoSize;

  @override
  bool get pictureInLayer => _plan.layer;

  /// A television's direct MediaCodec output (vo=mediacodec_embed) hands
  /// the decoded frames straight to the screen, past mpv's drawing and its
  /// subtitles. The plan holds for the whole session: there is no fallback
  /// to another output mid-file there, and everywhere else mpv draws. A
  /// browser draws no picture subtitle at all (see [appDrawsPictureSubtitles]).
  @override
  bool get needsBitmapOverlay => appDrawsPictureSubtitles(browser: kIsWeb, plan: _plan);

  /// In a browser only: everywhere else mpv has the track in the video it
  /// plays, which is left as it was.
  @override
  bool get serverDrawsUnreadablePictures => kIsWeb;

  String _currentSubtitleCodec = '';

  /// With libass on, whether the app draws the current ASS track anyway (see
  /// [isPlainAssHeader]).
  final ValueNotifier<bool> _plainAss = ValueNotifier(false);

  /// What a picture subtitle should look like. Kept because the settings can
  /// change while one is on screen, and because a track selected later has to
  /// be drawn the same way.
  SubtitleSettingsModel _subtitleSettings = const SubtitleSettingsModel();
  bool _pictureSubtitle = false;
  String _pictureSubtitleCodec = '';
  int? _appliedSubtitlePosition;
  double? _appliedSubtitleBlur;

  /// How far up the player's controls reach while they are up, as a share of
  /// the window's height; 0 while they are away (see [_liftTextSubtitles]).
  double _controlsLift = 0;

  final StreamController<PlayerState> _stateController = StreamController.broadcast();
  @override
  Stream<PlayerState> get stateStream => _stateController.stream;

  VideoPlayerSettingsModel _settings = VideoPlayerSettingsModel();

  RestartableTimer? _retryTimer;

  /// The error lines of the file being opened, and whether its failure has
  /// been told (once per load); see [_reportFailure].
  final OpenErrorLog _openErrors = OpenErrorLog();
  bool _failureReported = false;

  /// The app showed this load's error (see [giveUpLoading]): nothing is
  /// opened again behind it.
  bool _loadGivenUp = false;
  final StreamController<PlaybackFailure> _failures = StreamController.broadcast();

  @override
  Stream<PlaybackFailure> get failures => _failures.stream;

  /// How long the connection may be silent before it is taken for dead, for
  /// a conversion longer; null when what is loaded cannot be asked for again.
  Duration? _silencePatience;

  /// A film from the server that is sent as it is made.
  bool conversion = false;

  bool _brokenOff = false;

  /// Where the player was last sent, until it is there.
  final HeadedFor _headedFor = HeadedFor();

  @override
  bool get brokenOff => _brokenOff;

  /// mpv says the file has ended: whether that is its connection breaking
  /// (see [endedEarly]), told to the app then. The film goes on reading as
  /// loading where it stands. As an end, it stood still under a pause
  /// button, and pause and play started it over from 0:00.
  bool _breakOff() {
    if (_brokenOff) return true;
    if (_silencePatience == null || _loopFile || _loadCompleter?.isCompleted != true) return false;
    final position = _headedFor.place ?? lastState.position;
    if (!endedEarly(position: position, duration: lastState.duration)) return false;
    _brokenOff = true;
    _deadStreamWatch?.cancel();
    _seekStallPoll?.cancel();
    _pausedBufferPoll?.cancel();
    setState(lastState.update(buffering: true, completed: false, position: position));
    _tellBroken(
      position,
      'ended ${lastState.duration - position} early',
      cleanEnd: !_openErrors.namesTheNetwork,
    );
    return true;
  }

  void _tellBroken(Duration position, String detail, {bool cleanEnd = false}) {
    final failure = PlaybackFailure.brokeOff(position: position, detail: detail, cleanEnd: cleanEnd);
    _log.warning('film broken off at $position: $failure');
    if (!_failures.isClosed) _failures.add(failure);
  }

  @override
  void endAtBreak() {
    if (!_brokenOff) return;
    _brokenOff = false;
    setState(lastState.update(buffering: false, completed: true));
  }

  Timer? _deadStreamWatch;

  /// Since film last came in, or was last asked for anew: a paused film's
  /// full buffer asks for nothing.
  final Stopwatch _sinceArrival = Stopwatch()..start();

  /// Runs while the player waits for film: a connection that died without a
  /// word is waited on by mpv for as long as it takes (see [DeadStreamJudge]).
  void _watchForDeadStream() {
    final patience = _silencePatience;
    final player = _player;
    if (patience == null || player == null || _deadStreamWatch?.isActive == true) return;
    final judge = DeadStreamJudge(patience: patience, silentFor: _sinceArrival.elapsed);
    final clock = Stopwatch()..start();
    var asking = false;
    _deadStreamWatch = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!identical(_player, player) || _brokenOff) {
        timer.cancel();
        return;
      }
      if (asking || _loadCompleter?.isCompleted != true) return;
      asking = true;
      try {
        final waiting = await _property('paused-for-cache') == 'yes' || await _property('seeking') == 'yes';
        final speed = int.tryParse(await _property('cache-speed') ?? '') ?? 0;
        final ahead = double.tryParse(await _property('demuxer-cache-duration') ?? '') ?? 0;
        if (!timer.isActive) return;
        if (!waiting && !lastState.buffering) {
          timer.cancel();
          return;
        }
        final dead = judge.observe(
          clock.elapsed,
          DeadStreamSample(
            waiting: waiting,
            bytesPerSecond: speed,
            ahead: Duration(milliseconds: (ahead * 1000).round()),
          ),
        );
        if (!dead) return;
        // mpv is left as it is: should the connection come to after all, it
        // plays on, and the app sees that it does.
        timer.cancel();
        _tellBroken(_headedFor.place ?? lastState.position, 'the connection is dead');
      } finally {
        asking = false;
      }
    });
  }

  /// Broken-timestamp fallback, see [_onMpvLog].
  int _invalidTimestampWarnings = 0;
  DateTime? _invalidTimestampWindowStart;
  bool _fixedFrameRateTiming = false;
  static const _invalidTimestampThreshold = 8;
  static const _invalidTimestampWindow = Duration(seconds: 5);
  DateTime _firstLoadAttempt = DateTime.now();
  final Duration _maxRetryDuration = const Duration(minutes: 1);
  final Duration _currentRetryDuration = const Duration(seconds: 5);
  Completer<void>? _loadCompleter;
  FileArrival? _arrival;
  final List<StreamSubscription> _playerStreamSubs = [];
  double _preferredVolume = 100;
  int _crossfadeGeneration = 0;
  Timer? _fadeTimer;
  Duration get playPauseFadeDuration => const Duration(milliseconds: 175);
  AudioSession? _audioSession;

  bool _musicPaused = false;

  /// Play and pause at once, without the fade.
  bool instantTransport = false;

  bool get _fadesTransport => _settings.enablePlayPauseFade && !instantTransport;

  /// Whether the file starts over at its end (the photo viewer's repeat).
  bool _loopFile = false;

  Future<void> setupAudioSession() async {
    _audioSession = await AudioSession.instance;
    await _audioSession?.configure(const AudioSessionConfiguration.music());
  }

  /// Gives the audio session back, unless AirPlay plays through it.
  @visibleForTesting
  static Future<void> releaseAudioSession(AudioSession? session) async {
    if (!airPlayHoldsAudio) await session?.setActive(false);
  }

  /// Whether there is a live mpv context that [init] could keep.
  bool get hasLivePlayer => _player != null;

  /// The settings that decide how the mpv context is built. Anything else
  /// can be applied to a context that already exists.
  static bool _sameContext(VideoPlayerSettingsModel a, VideoPlayerSettingsModel b) =>
      a.bufferSize == b.bufferSize &&
      a.useLibass == b.useLibass &&
      a.hardwareAccel == b.hardwareAccel &&
      a.mpvRenderer == b.mpvRenderer;

  /// Whether a context made with [was] and drawing by [wasPlan] can play the
  /// next file, now that the settings are [now] and the screen asks for
  /// [nowPlan]: not once the picture goes somewhere else.
  @visibleForTesting
  static bool keepsContext(
    VideoPlayerSettingsModel was,
    VideoOutputPlan wasPlan,
    VideoPlayerSettingsModel now,
    VideoOutputPlan nowPlan,
  ) =>
      _sameContext(was, now) && wasPlan == nowPlan;

  /// The settings as they are now, for the next file. The player is set up
  /// once and reused, so a setting changed since - passthrough, its formats -
  /// would otherwise only count after a restart. What the mpv context itself
  /// was built with ([_sameContext]) stays what it is: a change there counts
  /// once the player is set up anew.
  void refreshSettings(VideoPlayerSettingsModel settings) {
    _settings = settings.copyWith(
      bufferSize: _settings.bufferSize,
      useLibass: _settings.useLibass,
      hardwareAccel: _settings.hardwareAccel,
      compatibilityRenderer: _settings.compatibilityRenderer,
    );
    _passthroughVolume.refresh();
  }

  @override
  Future<void> init(VideoPlayerSettingsModel settings) async {
    final existing = _player;
    // Asked again each time: the layer under the app comes and goes with its
    // setting, which remakes the screen while the app runs on. A context kept
    // from before drew for the screen as it was: into a layer that, under a
    // screen no longer see-through, came out over the app - the picture over
    // its controls - with no texture made for the app to show.
    final plan = VideoOutputPlan.here(
      hardwareAccel: settings.hardwareAccel,
      layerActive: mayUseLayer && await VideoSurface.active(),
      layerFollowsMoves: await VideoSurface.followsMoves(),
      renderer: settings.mpvRenderer,
    );
    if (existing != null && keepsContext(_settings, _plan, settings, plan)) {
      // The same context, cleared. A new mpv context per play - a fresh
      // texture, hardware decoding negotiated again, the property round
      // trips below - was a black gap in front of every item; stopping the
      // one that exists leaves it ready for the next open.
      _settings = settings;
      _fadeTimer?.cancel();
      _fadeTimer = null;
      _crossfadeGeneration++;
      _retryTimer?.cancel();
      _retryTimer = null;
      _loadCompleter = null;
      await existing.stop();
      setState(PlayerState());
      await applyReplayGain(null);
      await _applyPictureSettings();
      await _applyBitmapSubtitleRendering('');
      await _applyPlainAssRendering('', _subtitlePick);
      await _applyTextSubtitleLook();
      return;
    }

    _settings = settings;
    dispose();

    mpv.MediaKit.ensureInitialized();

    _player = _newPlayer();

    _plan = plan;
    // None when the picture goes to the layer: a texture kept from a context
    // before would belong to an mpv that is gone.
    _controller = _player != null && _plan.usesTexture
        ? VideoController(
            _player!,
            configuration: VideoControllerConfiguration(
              enableHardwareAcceleration: settings.hardwareAccel,
              vo: _plan.textureVo,
              hwdec: _plan.hwdec,
              renderer: mpvRendererOverride ?? _plan.textureRenderer ?? settings.mpvRenderer,
            ),
          )
        : null;
    final controller = _controller;
    if (!kIsWeb && videoTextureSizable(defaultTargetPlatform) && controller != null && settings.hardwareAccel) {
      // Outside Windows media_kit sets the texture back to each new film's
      // size itself: the size is asked for again, and checked against the
      // size media_kit reports.
      final resets = defaultTargetPlatform != TargetPlatform.windows;
      _textureSize = VideoTextureSize(
        (size) => setVideoTextureSize(controller, size, resend: resets),
        output: resets ? controller.rect : null,
      );
    }
    if (_player != null) {
      final native = _player!.platform;
      _colourSpaceHdr = _plan.hdr == HdrRoute.colourSpace && native is mpv.NativePlayer
          ? MpvColourSpaceHdrOutput(
              setProperty: (name, value) async => await (native as dynamic).setProperty(name, value),
              onGain: _onHdrGain,
              // As the settings are now: the switch (set on each new
              // surface, see MpvLayerOutput.beforeOutput) and the brightness.
              hdr: DisplayHdr.enabled.value,
              paperWhiteNits: DisplayHdr.paperWhiteNits.value,
            )
          : null;
      _surfaceHdr = _plan.hdr == HdrRoute.surface && native is mpv.NativePlayer
          ? MpvSurfaceHdrOutput(
              setProperty: (name, value) async => await (native as dynamic).setProperty(name, value),
              getProperty: (name) => getMpvProperty(native, name),
              reopen: () async => await _layer?.reopen(),
            )
          : null;
      _hdr.outputReplaced(startsInHdr: _colourSpaceHdr?.hdr ?? false);
      // A new context: mpv's own scaling, whatever the last one had, and
      // the brightness its HDR output starts with.
      _scalingApplied = null;
      _hdrGain = _colourSpaceHdr?.gain ?? 1;
      _videoGamma = null;
      _hdr.attach();
      DisplayHdr.headroom.removeListener(_onHeadroom);
      DisplayHdr.headroom.addListener(_onHeadroom);
      GameInFront.notifier.removeListener(_onGameInFront);
      GameInFront.notifier.addListener(_onGameInFront);
      if (defaultTargetPlatform == TargetPlatform.windows) {
        for (final Listenable changed in [interlacedFilm, mpvRendererInUse]) {
          changed.removeListener(_onInterlacedFilm);
          changed.addListener(_onInterlacedFilm);
        }
      }
      // The probe may answer after the film has started.
      MpvAudioFilters.probed.removeListener(_onAudioFilters);
      MpvAudioFilters.probed.addListener(_onAudioFilters);
      _setupPlayerStreams(_player!);
      if (controller != null) unawaited(_noteRenderer(_player!, controller));
      await _watchFileOpening(_player!);
    }

    if (_player != null) await _configurePlayer(_player!);

    if (_player?.platform is mpv.NativePlayer) {
      final nativePlayer = _player!.platform as dynamic;
      if (_plan.hwdecFallback != null) {
        await nativePlayer.observeProperty('hwdec-current', (String _) async => _scheduleHwdecCheck());
      }
      await nativePlayer.observeProperty('audio-out-params', (String _) async => _logAudioOutput());
      if (defaultTargetPlatform == TargetPlatform.windows) {
        await nativePlayer.observeProperty('video-frame-info/interlaced', (String value) async {
          if (value == 'yes' && !interlacedFilm.value.interlaced) {
            _log.info('interlaced frames in this film');
            interlacedFilm.value = interlacedFilm.value.copyWith(interlaced: true);
          }
        });
      }

      setupAudioSession();
      _watchOutputs();
    }

    if (_plan.layer && _player?.platform is mpv.NativePlayer) {
      final nativePlayer = _player!.platform as dynamic;
      // Nothing to draw into until the surface is there.
      final hwdecCodecs = _plan.hwdecCodecs;
      if (hwdecCodecs != null) await nativePlayer.setProperty('hwdec-codecs', hwdecCodecs);
      await nativePlayer.setProperty('hwdec', _plan.layerHwdec);
      await nativePlayer.setProperty('vo', 'null');
      await nativePlayer.setProperty('vid', 'no');
      _layer = MpvLayerOutput(
        setProperty: (name, value) async => await nativePlayer.setProperty(name, value),
        vo: _plan.layerVo,
        options: _plan.layerOptions,
        sizeProperty: _plan.layerSizeProperty,
        // The HDR switch, as the player last set it: the plan's options
        // have the hint on.
        beforeOutput: () async {
          final hdr = _colourSpaceHdr;
          if (hdr != null) await nativePlayer.setProperty('target-colorspace-hint', hdr.hintValue);
          await _surfaceHdr?.applyOptions();
        },
        onRestarted: () async {
          final position = _player?.state.position;
          if (position != null && _player?.state.duration != Duration.zero) await _player?.seek(position);
        },
      )..videoWanted = _videoOutputWanted;
      await _layer!.attach();
      if (_plan.layerVo == mpvGpuNext) mpvRendererInUse.value = mpvGpuNext;
    }

    await applyReplayGain(null);
    await _applyPictureSettings();
    await _applyTextSubtitleLook();
  }

  /// A new mpv context as the settings ask for it: the film player's, and
  /// the one a music crossfade fades in, which takes over from it.
  mpv.Player _newPlayer() => MpvContexts.create(
        mpv.PlayerConfiguration(
          title: "uk.jentejan.chudder",
          libassAndroidFont: libassFallbackFont,
          libassAndroidFontName: libassFallbackFontName,
          libass: libassDraws(_settings),
          bufferSize: _settings.bufferSize * 1024 * 1024, // MPV uses buffer size in bytes
          // Warnings are needed for the broken-timestamp fallback in [_onMpvLog].
          logLevel: mpv.MPVLogLevel.warn,
        ),
      );

  /// What every mpv context here is given before it opens anything. The
  /// player a crossfade fades in becomes the player, and had none of this:
  /// no cache or read-ahead, the volume boost cut off at 130%, and on
  /// Android no certificates for an https server.
  Future<void> _configurePlayer(mpv.Player player) async {
    await player.setPlaylistMode(_loopFile ? mpv.PlaylistMode.single : mpv.PlaylistMode.none);
    if (player.platform is! mpv.NativePlayer) return;
    final nativePlayer = player.platform as dynamic;
    // mpv stops at 130% unless told otherwise; the volume boost goes to 200.
    await nativePlayer.setProperty('volume-max', '${VideoPlayerSettingsModel.boostedVolumeMax.round()}');
    await nativePlayer.setProperty('force-seekable', 'yes');
    await nativePlayer.setProperty('gapless-audio', 'yes');
    // On the way to an exact place, pictures no other needs are passed over.
    // mpv's own default, which media_kit switches off: a fifth to a third
    // sooner there (chudder-lab/bench/film_start).
    await nativePlayer.setProperty('hr-seek-framedrop', 'yes');
    await nativePlayer.setProperty('cache', 'yes');
    _conversionOpen = MpvConversionOpen(
      setProperty: (name, value) async => await nativePlayer.setProperty(name, value),
      command: (args) async => await nativePlayer.command(args),
    );
    try {
      await _conversionOpen!.configure();
    } catch (e) {
      log('conversions fetch two pieces at once: $e');
    }
    // Sized by the machine's memory, see [demuxerCacheMegabytes].
    final cache = demuxerCacheMegabytes(totalBytes: SystemMemory.machineTotal(), bufferSizeMb: _settings.bufferSize);
    await nativePlayer.setProperty('demuxer-max-bytes', '${cache.ahead}M');
    await nativePlayer.setProperty('demuxer-max-back-bytes', '${cache.back}M');
    await nativePlayer.setProperty('network-timeout', '60');
    await nativePlayer.setProperty('stream-buffer-size', '4M');
    await nativePlayer.setProperty('prefetch-playlist', 'yes');
    // Audio track switches from the cache where the libmpv can (see [mpvOptionalOptions]).
    await setOptionalMpvOptions(mpvOptionalOptions, (name, value) async => await nativePlayer.setProperty(name, value));
    // The renderer's shaders kept between outputs (see MpvShaderCache), where
    // it is gpu-next, whose cache stays within a size. Optional: an older
    // libmpv without the options plays as before.
    final shaderCache = _plan.vo == 'gpu-next' || mpvRendererOverride == 'gpu-next'
        ? await MpvShaderCache.directory()
        : null;
    if (shaderCache != null) {
      await setOptionalMpvOptions(
        MpvShaderCache.options(shaderCache),
        (name, value) async => await nativePlayer.setProperty(name, value),
      );
    }

    // The frames' timing steadied against a jumpy audio clock where they go
    // straight to the screen (see VideoOutputPlan.audioClockSmoothing).
    await nativePlayer.setProperty('autosync', '${_plan.audioClockSmoothing}');
    // Each of those frames on a refresh of its own (see
    // VideoOutputPlan.timedRelease). Not in every libmpv: without it, as before.
    if (_plan.timedRelease) {
      try {
        await nativePlayer.setProperty('vo-mediacodec-embed-timed', 'yes');
      } catch (_) {}
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      await nativePlayer.setProperty('ao', 'audiotrack');
      await _trustSystemCertificates(nativePlayer);
    }
  }

  /// Dithering, and debanding when the user has it on.
  ///
  /// Most HEVC and every HDR file is 10-bit, and the picture ends up in an
  /// 8-bit texture or surface (SDR on Windows, all of Android). Rounded
  /// without dithering, smooth gradients - dark scenes, skies, tone-mapped
  /// HDR - turn into visible steps. `dither-depth=auto` dithers to whatever
  /// the output holds, so the 16-bit HDR texture gets next to nothing.
  /// This is mpv's own default, which media_kit switches off on Android.
  /// It costs one lookup in a small noise texture per pixel, in a pass that
  /// runs anyway; a GPU that cannot hold that texture falls back to ordered
  /// dithering. Measured with tool-made gradients (chudder-lab/bench/dither):
  /// without it a 10-bit ramp shows as 77 px wide steps; with it the steps
  /// are gone, and "fruit" leaves less pattern behind than "ordered".
  ///
  /// Debanding is separate: it smooths steps that are already in the file
  /// (8-bit encodes), and costs real GPU time, so it is the user's choice -
  /// and used only on the pictures it is for (see [debandsPicture]).
  Future<void> _applyPictureSettings() async {
    if (_player?.platform is! mpv.NativePlayer) return;
    final native = _player!.platform as dynamic;
    try {
      await native.setProperty('dither', 'fruit');
      await native.setProperty('dither-depth', 'auto');
      for (final MapEntry(:key, :value) in mpvDebandOptions.entries) {
        await native.setProperty(key, value);
      }
    } catch (error) {
      log('Unable to apply dithering/debanding: $error');
    }
    // Possibly a new context, which knows nothing of what was set before.
    _debandApplied = null;
    await _applyDeband();
    await _applyScaling();
    _filterApplied = '';
    await _applyDeinterlace();
  }

  /// What mpv's `vf` was last set to.
  String _filterApplied = '';

  /// Filter changes run one after another, each on the latest state.
  Future<void> _filterUpdates = Future.value();

  void _onInterlacedFilm() => unawaited(_applyDeinterlace());

  /// The deinterlacer for an interlaced film (see [InterlacedFilm]). Where
  /// mpv does not draw with Direct3D 11 (media_kit's software output, or
  /// before it is known) there is none.
  Future<void> _applyDeinterlace() => _filterUpdates = _filterUpdates.then((_) async {
        if (defaultTargetPlatform != TargetPlatform.windows || _player?.platform is! mpv.NativePlayer) return;
        final renderer = mpvRendererInUse.value;
        final wanted = interlacedFilm.value.filter(canFilter: renderer == mpvGpuNext || renderer == mpvGpu);
        if (wanted == _filterApplied) return;
        try {
          await (_player!.platform as dynamic).setProperty('vf', wanted);
          _filterApplied = wanted;
          _log.info(wanted.isEmpty ? 'deinterlacing off' : 'deinterlacing on');
        } catch (error) {
          log('Unable to set the deinterlacer: $error');
        }
      });

  /// Whether the film playing is upscaled with the animation shader (see
  /// [setUpscaling]).
  bool _upscaleAnimation = false;

  /// Whether the film playing is too poor a file for the shaders (see
  /// [isPoorVideo]).
  bool _upscalePoorFile = false;

  /// What [mpvScalingOptions] last set on this context; null while it has
  /// mpv's own scaling, as a new context does.
  Map<String, String>? _scalingApplied;

  /// Whether the video playing is 4K or larger (see [isLargeVideo]).
  bool _largeVideo = false;

  /// Scaling changes run one after another, each on the latest state.
  Future<void> _scalingUpdates = Future.value();

  /// Sets what the scaling tier asks for, only the properties that change.
  Future<void> _applyScaling() => _scalingUpdates = _scalingUpdates.then((_) async {
        if (_player?.platform is! mpv.NativePlayer) return;
        final scaling = SettingFields.upscaling.appliesHere && !GameInFront.value
            ? mpvScalingOptions(
                upscalingHeldAt.value ?? _settings.upscaling,
                animation: _upscaleAnimation,
                poorFile: _upscalePoorFile,
                hdr: _hdrContent,
                large: _largeVideo,
                shaderDir: mpvShaderDir(),
              )
            : mpvDefaultScaling;
        // The HDR brightness shader rides with the scaling shaders: one
        // glsl-shaders list for both.
        final wanted = mpvPictureShaders(
          scaling,
          await _wantedHdrGain(),
          separator: Platform.isWindows ? ';' : ':',
        );
        final native = _player!.platform as dynamic;
        try {
          for (final MapEntry(:key, :value) in mpvScalingChanges(_scalingApplied, wanted).entries) {
            await native.setProperty(key, value);
          }
          _scalingApplied = wanted;
        } catch (error) {
          log('Unable to apply scaling: $error');
        }
      });

  /// Watches whether the graphics card keeps up with the film playing (see
  /// [UpscalingGuard]).
  UpscalingGuard? _upscalingGuard;
  Timer? _upscalingWatch;
  bool _upscalingReading = false;

  /// Starts [_upscalingGuard] afresh, at the tier set.
  void _guardUpscaling() {
    final held = upscalingHeldAt.value != null;
    _stopGuardingUpscaling();
    // The last film was held a step down; this one is not.
    if (held) unawaited(_applyScaling());
    if (!SettingFields.upscaling.appliesHere || _settings.upscaling == VideoUpscaling.off) return;
    _upscalingGuard = UpscalingGuard(tier: _settings.upscaling);
    _upscalingWatch = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_readUpscaling()));
  }

  /// Whether a file is open here: the length is known once it is.
  bool get _hasFilm => (_player?.state.duration ?? Duration.zero) > Duration.zero;

  void _stopGuardingUpscaling() {
    _upscalingWatch?.cancel();
    _upscalingWatch = null;
    _upscalingGuard = null;
    upscalingHeldAt.value = null;
  }

  Future<void> _readUpscaling() async {
    final guard = _upscalingGuard;
    final player = _player;
    if (guard == null || _upscalingReading || player?.platform is! mpv.NativePlayer) return;
    _upscalingReading = true;
    try {
      final native = player!.platform as dynamic;
      Future<double?> read(String name) async => double.tryParse('${await native.getProperty(name)}');
      final position = await read('time-pos');
      final drops = await read('frame-drop-count');
      final fps = await read('estimated-vf-fps');
      if (!identical(guard, _upscalingGuard)) return;
      final at = guard.read(
        // With a game in front there is no scaling to judge.
        position: GameInFront.value ? null : position,
        drops: drops?.toInt(),
        fps: fps,
      );
      final held = at == guard.tier ? null : at;
      if (held != upscalingHeldAt.value) {
        _log.info('scaling ${held == null ? 'back at' : 'down to'} ${at.name}: frames were dropped');
        upscalingHeldAt.value = held;
        await _applyScaling();
      }
      if (guard.done) _upscalingWatch?.cancel();
    } catch (error) {
      log('Unable to watch the scaling: $error');
    } finally {
      _upscalingReading = false;
    }
  }

  /// With a game in front (see [GameInFront]) the picture is drawn the plain
  /// way: no better scaling, no debanding. Each of those passes needs
  /// textures of its own the size of the window, and with the card short
  /// Windows keeps them in system RAM, where every pass over them is slow -
  /// on the engine the game draws with. Back as set when the game goes.
  void _onGameInFront() {
    unawaited(_applyScaling());
    unawaited(_applyDeband());
  }

  @override
  Future<void> setUpscaling(VideoUpscaling tier, {required bool animation, required bool poorFile}) async {
    _settings = _settings.copyWith(upscaling: tier);
    // Another tier, or the same one picked again after it was stepped down:
    // tried afresh. None yet in a film that started without upscaling.
    final guard = _upscalingGuard;
    final again = guard == null
        ? tier != VideoUpscaling.off && _hasFilm
        : guard.tier != tier || (guard.at != tier && upscalingHeldAt.value == null);
    if (again) _guardUpscaling();
    _upscaleAnimation = animation;
    _upscalePoorFile = poorFile;
    await _applyScaling();
  }

  /// Whether the picture playing is one to deband (see [debandsPicture]);
  /// null until mpv has said what it is.
  bool? _debandablePicture;

  /// What mpv's `deband` was last set to.
  bool? _debandApplied;

  Future<void> _applyDeband() async {
    if (_player?.platform is! mpv.NativePlayer) return;
    final wanted = _settings.debanding && _debandablePicture == true && !GameInFront.value;
    if (wanted == _debandApplied) return;
    _debandApplied = wanted;
    try {
      await (_player!.platform as dynamic).setProperty('deband', wanted ? 'yes' : 'no');
    } catch (error) {
      _debandApplied = null;
      log('Unable to apply debanding: $error');
    }
  }

  @override
  Future<void> setDebanding(bool enabled) async {
    _settings = _settings.copyWith(debanding: enabled);
    await _applyDeband();
  }

  @override
  Future<void> applySoundSettings(VideoPlayerSettingsModel settings) async {
    _settings = _settings.copyWith(
      nightMode: settings.nightMode,
      dialogueBoost: settings.dialogueBoost,
      audioDelays: settings.audioDelays,
      surroundVolume: settings.surroundVolume,
      enableReplayGain: settings.enableReplayGain,
      replayGainVolumeLevel: settings.replayGainVolumeLevel,
    );
    _passthroughVolume.refresh();
    await _passthroughForVolume();
    await _applySound();
    await _applyAudioDelay();
    await applyReplayGain(_replayGainSong);
  }

  /// The player whose audio delay follows the output (see [_watchOutputs]).
  static LibMPV? _outputWatcher;

  /// The audio delay last set on mpv, in milliseconds.
  int _audioDelayApplied = 0;

  /// On Android the system says when an output comes or goes (a headset
  /// switched on, a TV on HDMI turned off); the delay then follows where
  /// the sound now goes. On a computer mpv's device list does that
  /// ([_onAudioDevices]).
  void _watchOutputs() {
    _outputWatcher = this;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _audioOutput.setMethodCallHandler((call) async {
      if (call.method == 'outputChanged') await _outputWatcher?._findOutput();
    });
  }

  /// Where the sound goes now (see [audioDelayOutput]), and its delay set.
  Future<void> _findOutput() async {
    String? key;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final route = await _audioOutput.invokeMapMethod<String, String>('currentOutput');
        if (route != null) key = audioDelayOutput(kind: route['kind'], name: route['name']);
      } catch (error) {
        _log.warning('audio output not known: $error');
      }
    } else if (SettingFields.audioDevice.appliesHere) {
      final wanted = audioOutputToUse(_settings.audioDevice, AudioOutputs.listed.value);
      final device = AudioOutputs.listed.value.firstWhereOrNull((output) => output.name == wanted);
      key = audioDelayOutput(device: device ?? const AudioOutput(automaticAudioOutput, ''));
    }
    CurrentAudioOutput.key.value = key ?? automaticAudioOutput;
    await _applyAudioDelay();
  }

  /// The current output's own delay on mpv. It moves the sound only: a
  /// passed-through track is moved as well.
  Future<void> _applyAudioDelay() async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final key = CurrentAudioOutput.key.value;
    final ms = key == null ? 0 : _settings.audioDelays[key] ?? 0;
    if (ms == _audioDelayApplied) return;
    _audioDelayApplied = ms;
    try {
      await (player.platform as dynamic).setProperty('audio-delay', (ms / 1000).toStringAsFixed(3));
      _log.info('audio delay $ms ms for $key');
    } catch (error) {
      _log.warning('audio delay not set: $error');
    }
  }

  /// Night mode and dialogue boost for [soundTrack], as [mpvSoundFor] puts
  /// them, set where they differ from what is set: a change of `af` rebuilds
  /// only the filters (measured: no sound lost, the output stays open), one
  /// of the DRC level reopens the decoder, the gain is free.
  Future<void> _applySound([MpvSound? wanted]) async {
    final player = _player;
    final sound = wanted ??
        mpvSoundFor(
          track: soundTrack,
          nightMode: _settings.nightMode,
          dialogueBoost: _settings.dialogueBoost,
          passthrough: _passthroughInEffect,
          filters: mpvAudioFilters(),
          loudnessGainDb: _loudnessGainDb,
        );
    final track = soundTrack;
    SoundNow.abilities.value =
        track == null ? null : SoundAbilities.of(track, _passthroughInEffect, mpvAudioFilters());
    if (player == null || player.platform is! mpv.NativePlayer || sound == _soundApplied) return;
    final native = player.platform as dynamic;
    final was = _soundApplied.properties;
    _soundApplied = sound;
    for (final MapEntry(:key, :value) in sound.properties.entries) {
      if (was[key] == value) continue;
      try {
        await native.setProperty(key, value);
      } catch (error) {
        _log.warning('sound: $key=$value not set: $error');
      }
    }
    _log.info('sound: $sound');
  }

  /// Switches to the audio track [next] by [switchTrack], with the sound
  /// settings changed on the side where no track meets a filter it cannot
  /// take: taken off before the switch to a track that is passed through,
  /// put on after the one from it.
  Future<void> _switchSound(SoundTrack? next, Future<void> Function() switchTrack) async {
    soundTrack = next;
    final sound = mpvSoundFor(
      track: next,
      nightMode: _settings.nightMode,
      dialogueBoost: _settings.dialogueBoost,
      passthrough: _passthroughInEffect,
      filters: mpvAudioFilters(),
      loudnessGainDb: _loudnessGainDb,
    );
    if (sound.af.isEmpty) await _applySound(sound);
    await switchTrack();
    if (sound.af.isNotEmpty) await _applySound(sound);
  }

  @override
  Future<void> setAudioOutput(String? name) async {
    _settings = _settings.copyWith(audioDevice: name);
    await _applyAudioOutput();
    await _findOutput();
  }

  /// mpv lists the sound devices when it starts and again as one comes or
  /// goes: the list is kept for the settings, and the chosen device used
  /// whenever it is among them.
  void _onAudioDevices(List<mpv.AudioDevice> devices) {
    final before = AudioOutputs.listed.value.map((output) => output.name).toSet();
    AudioOutputs.listed.value = audioOutputChoices(devices);
    final arrived = before.isNotEmpty && AudioOutputs.listed.value.any((output) => !before.contains(output.name));
    unawaited(
      _applyAudioOutput()
          .then((_) => arrived ? _reopenAutomaticOutput() : null)
          .then((_) => _findOutput())
          .then((_) => _audioReturn.outputsChanged(_restoreSound)),
    );
  }

  /// A device that comes while mpv plays on "automatic" (headphones plugged
  /// in, a headset switched on): mpv keeps the output it opened on the old
  /// default until it is reopened, which used to happen only on a pause and
  /// play. Reopening it now follows the system to the new default.
  Future<void> _reopenAutomaticOutput() async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer || !SettingFields.audioDevice.appliesHere) return;
    if (audioOutputToUse(_settings.audioDevice, AudioOutputs.listed.value) != automaticAudioOutput) return;
    try {
      await (player.platform as dynamic).command(['ao-reload']);
      _log.info('sound output reopened: a new device came');
    } catch (error) {
      _log.warning('sound output not reopened: $error');
    }
  }

  /// Brings the sound back when mpv gave up on it as the output went away
  /// (see [MpvAudioReturn]).
  final _audioReturn = MpvAudioReturn(report: _log.info);

  /// The track mpv gave up on selected again, as any switch of track is
  /// made ([_switchSound]).
  Future<void> _restoreSound() async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    await _audioReturn.restore(
      opening: _opening.isOpening,
      getProperty: _property,
      switchTo: (aid) => _switchSound(soundTrack, () async {
        if (identical(player, _player)) await native.setProperty('aid', aid);
      }),
      device: player.state.audioDevice.name,
    );
  }

  /// Points [target] (the playing mpv by default) at the chosen device, or
  /// at "automatic" while that one is away. mpv given a device that is gone
  /// plays nothing, so the fallback is ours; the choice stays stored.
  Future<void> _applyAudioOutput([mpv.Player? target]) async {
    final player = target ?? _player;
    if (player == null || !SettingFields.audioDevice.appliesHere) return;
    final wanted = audioOutputToUse(_settings.audioDevice, AudioOutputs.listed.value);
    if (player.state.audioDevice.name == wanted) return;
    try {
      await player.setAudioDevice(mpv.AudioDevice(wanted, ''));
    } catch (error) {
      _log.warning('audio output $wanted not set: $error');
    }
  }

  /// This player's HDR (see [PlayerHdr]), through the output its plan has
  /// ([VideoOutputPlan.hdr]): media_kit's texture with the window (Windows),
  /// mpv's own swapchain in the layer (macOS), or the badge for a
  /// television's layer.
  late final _hdr = PlayerHdr(
    output: () => switch (_plan.hdr) {
      HdrRoute.texture => _controller?.platform.future.then(_MpvHdrOutput.new),
      HdrRoute.colourSpace => _colourSpaceHdr == null ? null : Future.value(_colourSpaceHdr!),
      HdrRoute.surface => _surfaceHdr == null ? null : Future.value(_surfaceHdr!),
      HdrRoute.none || HdrRoute.decoderLayer => null,
    },
    inLayer: () => _layerHdr,
  );

  /// The HDR output of mpv's own swapchain, for this context, while the plan
  /// has one ([HdrRoute.colourSpace]).
  MpvColourSpaceHdrOutput? _colourSpaceHdr;

  /// The HDR output of mpv's surface on a phone or tablet, for this context,
  /// while the plan has one ([HdrRoute.surface]).
  MpvSurfaceHdrOutput? _surfaceHdr;

  /// Whether the file about to open is HDR, as the server says; null where it
  /// has not said, or converts the picture. Used up by the next [loadVideo].
  bool? videoHdrHint;

  /// The surface made for the film from the start, from [videoHdrHint]: made
  /// SDR and changed once mpv knows the film, the picture went away again
  /// right after it came. What mpv then reports still decides ([PlayerHdr]).
  Future<void> _expectHdr() async {
    final hint = videoHdrHint;
    videoHdrHint = null;
    if (hint != null && _surfaceHdr != null) await _hdr.expect(hint);
  }

  /// The brightness gain HDR films are drawn with there (1: as mastered).
  double _hdrGain = 1;

  /// The film's coding as mpv last reported it (`pq`, `hlg`, `bt.1886`...).
  String? _videoGamma;

  /// Whether the file is HDR video (PQ or HLG, as mpv reads it).
  bool get _hdrContent => _hdr.content;

  /// HDR video switches the window to an HDR swap chain and the output to
  /// linear light while the window's display is in HDR (see [PlayerHdr]);
  /// anything else switches both back.
  void _onVideoParams(mpv.VideoParams params) {
    unawaited(_matchRefreshRate());
    final width = params.dw ?? 0, height = params.dh ?? 0;
    if (width > 0 && height > 0) {
      _videoSize.value = Size(width.toDouble(), height.toDouble());
      final rotated = ((params.rotate ?? 0) % 180) != 0;
      _textureSize?.setSource(rotated ? Size(height.toDouble(), width.toDouble()) : _videoSize.value);
      final large = isLargeVideo(width.toDouble(), height.toDouble());
      if (large != _largeVideo) {
        _largeVideo = large;
        unawaited(_applyScaling());
      }
    }
    final debandable = debandsPicture(
      pixelFormat: params.pixelformat,
      hwPixelFormat: params.hwPixelformat,
      gamma: params.gamma,
    );
    if (debandable != null && debandable != _debandablePicture) {
      _debandablePicture = debandable;
      unawaited(_applyDeband());
    }
    final gamma = params.gamma;
    if (gamma == null || gamma.isEmpty) return;
    final hdrContent = gamma == 'pq' || gamma == 'hlg';
    final gammaChanged = gamma != _videoGamma;
    _videoGamma = gamma;
    unawaited(_colourSpaceHdr?.setSdrFilm(!hdrContent));
    if (hdrContent != _hdrContent) {
      _hdr.content = hdrContent;
      // HDR films get no scaling shader (see mpvScalingOptions), and only
      // they the brightness one.
      unawaited(_applyScaling());
    } else if (gammaChanged && _hdrGain != 1) {
      // PQ to HLG: the brightness shader's curve.
      unawaited(_applyScaling());
    }
    if (_layerHdr) {
      unawaited(_hdr.followLayer(gamma));
      return;
    }
    _hdr.update();
  }

  /// The HDR brightness gain for mpv's own swapchain changed.
  void _onHdrGain(double gain) {
    if (gain == _hdrGain) return;
    _hdrGain = gain;
    unawaited(_applyScaling());
  }

  /// Another screen, or this one changed: the brightness shader eases into
  /// what it can show.
  void _onHeadroom() {
    if (_hdrGain > 1 && _hdrContent) unawaited(_applyScaling());
  }

  /// The brightness shader as it is wanted now: only on an HDR film, while
  /// brighter than mastered.
  Future<MpvHdrGain?> _wantedHdrGain() async {
    if (_hdrGain <= 1 || !_hdrContent) return null;
    final path = await hdrGainShaderPath();
    if (path == null) return null;
    return MpvHdrGain(
      path: path,
      gain: _hdrGain,
      hlg: _videoGamma == 'hlg',
      peakNits: hdrGainPeakNits(DisplayHdr.headroom.value, DisplayHdr.paperWhiteNits.value),
    );
  }

  static const _displayMode = MethodChannel('uk.jentejan.chudder/display_mode');
  static const _audioOutput = MethodChannel('uk.jentejan.chudder/audio_output');

  /// FFmpeg 8 and later check https certificates, and its TLS on Android
  /// knows no trusted authorities of its own: every stream from an https
  /// server failed to open. mpv gets Android's system store - what the app's
  /// own requests trust - and checks against it.
  Future<void> _trustSystemCertificates(dynamic nativePlayer) async {
    try {
      final path = await _audioOutput.invokeMethod<String>('caBundle');
      if (path == null) return;
      await nativePlayer.setProperty('tls-ca-file', path);
      await nativePlayer.setProperty('tls-verify', 'yes');
    } catch (error) {
      _log.warning('mpv: no certificate store for https: $error');
    }
  }

  /// Surround sound to the receiver as it is, for it to decode (mpv's
  /// audio-spdif): Atmos and DTS:X only survive that way. Asked again for
  /// each file, as the sound may have moved - from the receiver to a
  /// Bluetooth headset - since the last.
  ///
  /// On Android only what the output says it takes; elsewhere the formats
  /// chosen: mpv asks the device for each passed through track as it opens
  /// it (WASAPI exclusive mode on Windows, CoreAudio's on macOS) and decodes
  /// a format the device refuses itself.
  Future<void> _applyPassthrough() async {
    final platform = _player?.platform;
    if (kIsWeb || platform is! mpv.NativePlayer) return;
    final native = platform as dynamic;
    var formats = _settings.audioPassthrough && passthroughSupported ? [..._settings.passthroughFormats] : <String>[];
    if (formats.isNotEmpty && defaultTargetPlatform == TargetPlatform.android) {
      formats = await androidPassthroughFormats(
        formats,
        () => _audioOutput.invokeListMethod<String>('passthroughFormats'),
        (error) => _log.warning('passthrough: decoding locally after output query failed: $error'),
      );
    }
    _passthroughOffered = formats;
    final passed = _passthroughVolume.decodes ? const <String>[] : formats;
    if (!listEquals(passed, _passthroughInEffect)) {
      String named(List<String> list) => list.isEmpty ? 'none' : list.join(',');
      _log.info('passthrough: ${named(passed)} (was ${named(_passthroughInEffect)})');
    }
    try {
      for (final MapEntry(:key, :value) in mpvPassthroughOptions(formats, defaultTargetPlatform).entries) {
        await native.setProperty(key, key == 'audio-spdif' ? passed.join(',') : value);
        if (key == 'audio-spdif') _passthroughInEffect = passed;
      }
    } catch (error) {
      log('LibMPV: passthrough not set: $error');
    }
  }

  /// The volume went under 100, or back to it, or the setting for it changed:
  /// surround sound is decoded from here on, or passed through again (see
  /// [PassthroughVolume]). mpv reopens the track's decoder and output for it
  /// by itself, in the middle of a film.
  Future<void> _passthroughForVolume() async {
    final platform = _player?.platform;
    if (kIsWeb || platform is! mpv.NativePlayer || _passthroughOffered.isEmpty) return;
    final passed = _passthroughVolume.decodes ? const <String>[] : _passthroughOffered;
    if (listEquals(passed, _passthroughInEffect)) return;
    _passthroughInEffect = passed;
    // A filter left on over a passed through track is no sound at all, so
    // they come off before it and go on after.
    if (passed.isNotEmpty) await _applySound();
    try {
      await (platform as dynamic).setProperty('audio-spdif', passed.join(','));
      _log.info('passthrough: ${passed.isEmpty ? 'decoding, for the volume' : passed.join(',')}');
    } catch (error) {
      _log.warning('passthrough not changed for the volume: $error');
    }
    if (passed.isEmpty) await _applySound();
  }

  /// What mpv's audio output was opened for last, for the log.
  String? _audioOutputLogged;

  /// Says which renderer [controller] came up with (see [mpvRendererInUse]):
  /// what the server is asked for a Dolby Vision film hangs on it.
  Future<void> _noteRenderer(mpv.Player player, VideoController controller) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    try {
      await controller.platform.future;
      final renderer = mpvRendererName(await (player.platform as dynamic).getProperty(mpvRendererProperty) as String?);
      if (!identical(player, _player)) return;
      mpvRendererInUse.value = renderer;
      log('mpv draws with ${renderer ?? 'an unknown renderer'}');
    } catch (error) {
      if (identical(player, _player)) mpvRendererInUse.value = null;
      log('Unable to read which renderer mpv draws with: $error');
    }
  }

  /// Every open, reopen and close of the sound output in the log, with the
  /// format it carries: a passed through track's (spdif-eac3 and the like)
  /// or decoded sound's. A receiver drops out of Dolby whenever it closes
  /// or changes; a seek or a pause only pauses it, and is not here.
  /// It is also what says whether the volume means anything (see
  /// [PassthroughVolume.output]).
  Future<void> _logAudioOutput() async {
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    final native = platform as dynamic;
    Future<String> property(String name) async {
      try {
        return await native.getProperty(name) as String;
      } catch (_) {
        return '';
      }
    }

    final format = await property('audio-out-params/format');
    if (!identical(platform, _player?.platform)) return;
    _passthroughVolume.output(format);
    final line = format.isEmpty
        ? 'closed'
        : '$format ${await property('audio-out-params/samplerate')} Hz '
            '${await property('audio-out-params/channel-count')} ch';
    if (line == _audioOutputLogged) return;
    _log.info('audio output: $line (was ${_audioOutputLogged ?? 'none'})');
    _audioOutputLogged = line;
  }

  /// On a television, the screen at the film's own refresh rate: a 24 fps
  /// film on a 60 Hz screen broke its 2-3 pulldown on a Chromecast HD - one
  /// frame in ten held a refresh too long, one in ten too short. On a phone
  /// with the picture in its layer, the film's rate goes to the layer
  /// instead, which has the screen hold the highest rate the film divides
  /// into, with no black moment (steadyRefreshRate in Kotlin).
  Future<void> _matchRefreshRate() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final displayMode = leanBackMode && _settings.matchRefreshRate;
    final layer = _plan.layer && !leanBackMode;
    if (!displayMode && !layer) return;
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    try {
      final fps = double.tryParse(await (platform as dynamic).getProperty('container-fps') as String);
      if (fps == null || fps <= 0) return;
      if (displayMode) await _displayModeRequest.want(fps);
      if (layer) await _layerRateRequest.want(fps);
    } catch (error) {
      log('LibMPV: no refresh rate match: $error');
    }
  }

  /// The end of the player session (see [ScreenRateSession]): the screen
  /// gets its own rate back at once. Not on a stop or a player set up again
  /// between items, which keep the rate for what plays next.
  static Future<void> releaseScreenRate() async {
    await _displayModeRequest.release();
    await _layerRateRequest.release();
  }

  /// The app out of sight (home, another app): the screen gets its own rate
  /// back now - the launcher must not come up in the film's 24 Hz - and
  /// [screenRateBack] asks for it again while the session lasts.
  static Future<void> screenRateAway() async {
    await _displayModeRequest.leftApp();
    await _layerRateRequest.leftApp();
  }

  /// The app back: a player still open asks for its film's rate again.
  static Future<void> screenRateBack() async {
    await _displayModeRequest.backInApp();
    await _layerRateRequest.backInApp();
  }

  /// The television's display mode, held from file to file: one for the
  /// app, whichever player asked.
  static final _displayModeRequest = FrameRateRequest(
    name: 'display mode',
    apply: (fps) async => await _displayMode.invokeMethod<bool>('match', fps),
    clear: () async => await _displayMode.invokeMethod<bool>('clear'),
  );

  @visibleForTesting
  static FrameRateRequest get displayModeRequest => _displayModeRequest;

  /// A phone's layer hint, held the same way.
  static final _layerRateRequest = FrameRateRequest(
    name: 'layer frame rate',
    apply: VideoSurface.setFrameRate,
    clear: () => VideoSurface.setFrameRate(0),
  );

  /// Whether the decoder hands the picture to the screen in the layer, which
  /// carries the stream's colour space (a television's mediacodec_embed):
  /// HDR reaches the screen by itself, when the screen takes the film's
  /// format (PlayerHdr.followLayer). mpv drawing a phone's layer is SDR.
  bool get _layerHdr => _plan.hdr == HdrRoute.decoderLayer;

  void _onAudioFilters() => unawaited(_applySound());

  @override
  Future<void> dispose() async {
    unawaited(releaseAudioSession(_audioSession));
    SoundNow.abilities.value = null;
    _passthroughVolume.silence();
    _soundApplied = MpvSound.none;
    CurrentAudioOutput.key.value = null;
    _audioDelayApplied = 0;
    if (identical(_outputWatcher, this)) _outputWatcher = null;
    final layer = _layer;
    _layer = null;
    if (layer != null) unawaited(layer.detach());
    _hdr.detach();
    DisplayHdr.headroom.removeListener(_onHeadroom);
    GameInFront.notifier.removeListener(_onGameInFront);
    _stopGuardingUpscaling();
    interlacedFilm.removeListener(_onInterlacedFilm);
    mpvRendererInUse.removeListener(_onInterlacedFilm);
    MpvAudioFilters.probed.removeListener(_onAudioFilters);
    _hdr.stop();
    _hwdecCheck?.cancel();
    _hwdecFellBack = false;
    _scrubber.cancel();
    _seekStallPoll?.cancel();
    _fadeTimer?.cancel();
    _fadeTimer = null;
    _crossfadeGeneration++;
    _browserSubtitles.clear(_player?.platform);
    _cancelPlayerStreams();
    // A context that is kept for the next player gets its options back.
    unawaited(dropPreopenedNext().catchError((_) {}));
    // Disposing stops it; a stop asked for beside the dispose raced it and
    // could fail with "Player is disposing", which nobody heard.
    final player = _player;
    _textureSize?.dispose();
    _textureSize = null;
    _player = null;
    if (player != null) unawaited(MpvContexts.dispose(player));
    _retryTimer?.cancel();
    _retryTimer = null;
    _opening.release();
    _openTiming.cancel();
    _audioReturn.dispose();
  }

  /// Whether mpv has opened the file being loaded; the track picks wait for
  /// it (see [MpvFileOpening]).
  final _opening = MpvFileOpening();

  /// How long each file took to open and to start playing (see
  /// [MpvOpenTiming]), for the log.
  final _openTiming = MpvOpenTiming();

  /// Whether the next file may start a little before its place (see
  /// [MpvResume]): a film gone on with. Used up by the next [loadVideo].
  bool resumeNearby = false;

  late final _resume = MpvResume(
    setProperty: (name, value) async {
      final platform = _player?.platform;
      if (platform is mpv.NativePlayer) await setMpvProperty(platform, name, value);
    },
    position: () async {
      final seconds = double.tryParse(await _property('time-pos') ?? '');
      return seconds == null ? null : Duration(milliseconds: (seconds * 1000).round());
    },
    seek: (target) async => await _player?.seek(target),
  );

  /// The last line [_openTiming] wrote, for test probes.
  @visibleForTesting
  final ValueNotifier<String?> debugStartTiming = ValueNotifier(null);

  /// Marks the players whose `start-file` and `file-loaded` reach
  /// [_opening]. On one that is not marked (the web's) nothing waits.
  final _openingWatched = Expando<bool>('file opening watched');

  /// Has [player]'s opening of a file followed in [_opening] while it is the
  /// player: a player a crossfade fades in counts from when it takes over.
  Future<void> _watchFileOpening(mpv.Player player) async {
    if (player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    try {
      await native.observeEvent(mpvEventStartFile, (_) async {
        if (identical(player, _player)) {
          _opening.startFile();
          _audioReturn.fileStarting();
        }
      });
      await native.observeEvent(mpvEventFileLoaded, (_) async {
        if (identical(player, _player)) {
          _opening.fileLoaded();
          _openTiming.fileLoaded();
        }
      });
      await native.observeEvent(mpvEventPlaybackRestart, (_) async {
        if (!identical(player, _player)) return;
        final line = _openTiming.playbackRestarted(output: _plan.layer ? 'layer' : _plan.textureVo ?? 'texture');
        if (line == null) return;
        unawaited(_resume.started().catchError((Object e) => log('resume place not checked: $e')));
        _log.info(line);
        debugStartTiming.value = line;
      });
      _openingWatched[player] = true;
    } catch (error) {
      log('LibMPV: file opening not followed: $error');
    }
    try {
      await native.observeProperty('aid', (String aid) async {
        if (identical(player, _player)) _audioReturn.played(aid);
      });
    } catch (error) {
      log('LibMPV: audio track not followed: $error');
    }
  }

  void setState(PlayerState state) {
    if (state.playing && _musicPaused) {
      _musicPaused = false;
    }
    final newState = state.update(
      playing: !_musicPaused,
    );
    lastState = newState;
    _stateController.add(newState);
  }

  void _cancelPlayerStreams() {
    for (final sub in _playerStreamSubs) {
      sub.cancel();
    }
    _playerStreamSubs.clear();
  }

  void _setupPlayerStreams(mpv.Player player) {
    _playerStreamSubs.addAll([
      player.stream.playing.listen((value) {
        if (_brokenOff) return;
        setState(lastState.update(playing: value));
        if (value) _audioReturn.resumed();
      }),
      player.stream.buffering.listen((value) {
        if (_brokenOff) return;
        if (value) _watchForDeadStream();
        setState(lastState.update(buffering: value));
      }),
      player.stream.position.listen((value) {
        if (_brokenOff || _silencePatience != null && !_headedFor.takes(value, lastState.duration)) return;
        setState(lastState.update(position: value));
      }),
      player.stream.duration.listen((value) => setState(lastState.update(duration: value))),
      player.stream.volume.listen((value) {
        setState(lastState.update(volume: value));
      }),
      player.stream.rate.listen((value) => setState(lastState.update(rate: value))),
      player.stream.buffer.listen((value) {
        if (value != lastState.buffer) _sinceArrival.reset();
        setState(lastState.update(buffer: value));
      }),
      player.stream.completed.listen((value) {
        if (value && _breakOff()) return;
        setState(lastState.update(completed: value));
      }),
      // Here with the rest, so the player a crossfade hands over to keeps
      // them: they were dropped with the first player's streams.
      player.stream.log.listen(_onMpvLog),
      player.stream.audioDevices.listen(_onAudioDevices),
      player.stream.videoParams.listen(_onVideoParams),
      // A browser reports no video parameters, only the picture's size: the
      // subtitles the app draws as pictures are placed on it.
      if (player.platform is! mpv.NativePlayer) ...[
        player.stream.width.listen((_) => _onBrowserVideoSize(player)),
        player.stream.height.listen((_) => _onBrowserVideoSize(player)),
      ],
    ]);
  }

  void _onBrowserVideoSize(mpv.Player player) {
    final width = player.state.width ?? 0, height = player.state.height ?? 0;
    if (width > 0 && height > 0) _videoSize.value = Size(width.toDouble(), height.toDouble());
  }

  Future<void> crossfadeToUrl(String url, Duration startPosition, {required ItemBaseModel item}) async {
    if (!_settings.enableCrossfade || !VideoPlayerSettingsModel.crossfadeSupportedOnCurrentPlatform) {
      await applyReplayGain(item);
      await loadVideo(url, true, startPosition: startPosition);
      return;
    }

    final oldPlayer = _player;
    if (oldPlayer == null) {
      await loadVideo(url, true, startPosition: startPosition);
      return;
    }

    const stepMs = 16;
    final steps = math.max(1, _settings.crossfadeDurationMs ~/ stepMs);

    final incomingPlayer = _newPlayer();
    await _configurePlayer(incomingPlayer);
    await _watchFileOpening(incomingPlayer);
    if (incomingPlayer.platform is mpv.NativePlayer) {
      await (incomingPlayer.platform as dynamic).setProperty('start', '${startPosition.inMilliseconds / 1000}');
    }

    await applyReplayGain(item, targetPlayer: incomingPlayer);
    await _applyAudioOutput(incomingPlayer);
    _fadeTimer?.cancel();
    _fadeTimer = null;
    await incomingPlayer.setVolume(0.0);
    await incomingPlayer.open(mpv.Media(url), play: true);

    final generation = ++_crossfadeGeneration;
    final fromVolume = oldPlayer.state.volume.clamp(0.0, VideoPlayerSettingsModel.boostedVolumeMax);

    bool aborted = false;
    for (var i = 1; i <= steps; i++) {
      if (generation != _crossfadeGeneration) {
        aborted = true;
        break;
      }
      // Paused part-way: the new track takes over at once, paused below.
      if (_musicPaused) break;
      final progress = i / steps;
      await oldPlayer.setVolume(fromVolume * (1.0 - progress));
      await incomingPlayer.setVolume(_preferredVolume * progress);
      if (i < steps) await Future.delayed(const Duration(milliseconds: stepMs));
    }

    if (aborted || generation != _crossfadeGeneration) {
      unawaited(MpvContexts.dispose(incomingPlayer));
      return;
    }

    _cancelPlayerStreams();
    _player = incomingPlayer;
    _textureSize?.dispose();
    _textureSize = null;
    _controller = null;
    _setupPlayerStreams(incomingPlayer);

    _retryTimer?.cancel();
    _retryTimer = null;
    _loadCompleter = null;

    unawaited(MpvContexts.dispose(oldPlayer));
    // Its track was heard only once it took over.
    _audioReturn.fileStarting();
    unawaited(_property('aid').then((aid) {
      if (aid != null && identical(incomingPlayer, _player)) _audioReturn.played(aid);
    }));

    if (_musicPaused) {
      // The pause faded out the track that was going; the one coming in
      // played on, while everything above it said paused.
      _fadeTimer?.cancel();
      _fadeTimer = null;
      await incomingPlayer.pause();
      // Where a pause leaves the volume, for play to pick up from.
      await incomingPlayer.setVolume(_fadesTransport ? 0.0 : _preferredVolume);
    }

    setState(lastState.update(
      playing: incomingPlayer.state.playing,
      buffering: incomingPlayer.state.buffering,
      position: incomingPlayer.state.position,
      duration: incomingPlayer.state.duration,
      volume: _preferredVolume,
      buffer: incomingPlayer.state.buffer,
      completed: false,
    ));
  }

  /// Some files carry decode-order timestamps on a B-frame stream - an mp4
  /// muxed without composition offsets, for one. ffmpeg's own decoders repair
  /// that from the packet dts, but the MediaCodec decoder on Android hands mpv
  /// no dts at all, so mpv sees the timestamps run backwards, drops the "late"
  /// frames and plays at half the frame rate. mpv's fixed-frame-rate timing
  /// mode ignores the decoder timestamps and shows frames in output order at
  /// the container's rate, which is exactly right for such a file, so switch
  /// to it once the warnings pile up. Reset per file in [loadVideo].
  void _onMpvLog(mpv.PlayerLog entry) {
    if (entry.text.startsWith(mpvAudioOutputFailed)) {
      _audioReturn.outputFailed(_restoreSound, paused: _player?.state.playing == false);
    }
    if (_plan.hdr == HdrRoute.colourSpace && entry.text.startsWith(mpvVideoOutputFailed)) {
      // The Mac's layer: the app opens the film again in the texture.
      VideoSurface.giveUp();
      mpvRendererInUse.value = null;
      _reportFailure(
        PlaybackFailure(PlaybackFailureKind.videoOutput, detail: entry.text, position: _player?.state.position),
      );
      return;
    }
    final failed = _openErrors.add(entry.prefix, entry.level, entry.text);
    if (isTrackFatal(failed)) {
      _reportFailure(PlaybackFailure(failed!, detail: entry.text, position: _player?.state.position));
    }
    if (_fixedFrameRateTiming || !entry.text.startsWith('Invalid video timestamp')) return;
    final now = DateTime.now();
    final windowStart = _invalidTimestampWindowStart;
    if (windowStart == null || now.difference(windowStart) > _invalidTimestampWindow) {
      _invalidTimestampWindowStart = now;
      _invalidTimestampWarnings = 0;
    }
    if (++_invalidTimestampWarnings < _invalidTimestampThreshold) return;
    _fixedFrameRateTiming = true;
    log('LibMPV: decoder timestamps are broken, switching to fixed-frame-rate timing');
    unawaited(_setCorrectPts(false));
  }

  /// Tells the app, once per load, that this file failed in a way it could
  /// put a name to. The player's own recovery (reopening, the decoder and
  /// sound fallbacks) carries on as it would; the app decides whether the
  /// server can do better (see PlaybackRecovery).
  void _reportFailure(PlaybackFailure failure) {
    if (_failureReported) return;
    _failureReported = true;
    _log.warning('playback failed: $failure');
    if (!_failures.isClosed) _failures.add(failure);
  }

  Future<void> _setCorrectPts(bool enabled) async {
    if (_player?.platform is! mpv.NativePlayer) return;
    // Through `dynamic`, as the other property writes here are: the web
    // build compiles against a stub NativePlayer without `setProperty`.
    await (_player!.platform as dynamic).setProperty('correct-pts', enabled ? 'yes' : 'no');
  }

  /// Judged a moment after the decoder last changed, not at once: opening a
  /// file, a new surface and a seek each open it again, and on the way it
  /// passes through software while the output has no surface yet.
  void _scheduleHwdecCheck() {
    _hwdecCheck?.cancel();
    _hwdecCheck = Timer(const Duration(milliseconds: 1500), () => unawaited(_checkHwdec()));
  }

  /// Back to [VideoOutputPlan.hwdecFallback] for this file when the decoder
  /// the plan asked for did not take (see [needsHwdecFallback]). The next file
  /// asks again ([_restoreHwdec]).
  Future<void> _checkHwdec() async {
    final fallback = _plan.hwdecFallback;
    final platform = _player?.platform;
    if (_hwdecFellBack || fallback == null || platform is! mpv.NativePlayer) return;
    final native = platform as dynamic;
    try {
      final current = await native.getProperty('hwdec-current') as String;
      final codec = await native.getProperty('current-tracks/video/codec') as String;
      final vo = await native.getProperty('current-vo') as String;
      if (!needsHwdecFallback(
        requested: _plan.hwdec,
        fallback: fallback,
        current: current,
        codec: codec,
        vo: vo,
        expectedVo: _plan.vo,
      )) {
        return;
      }
      _hwdecFellBack = true;
      _log.info('hwdec ${_plan.hwdec} did not take for $codec (decoding: $current); $fallback for this file');
      await native.setProperty('hwdec', fallback);
    } catch (error) {
      log('LibMPV: hwdec check failed: $error');
    }
  }

  Future<void> _restoreHwdec() async {
    _hwdecCheck?.cancel();
    final requested = _plan.hwdec;
    if (!_hwdecFellBack || requested == null || _player?.platform is! mpv.NativePlayer) return;
    _hwdecFellBack = false;
    await (_player!.platform as dynamic).setProperty('hwdec', requested);
  }

  @override
  Future<void> setVideoOutputEnabled(bool enabled) async {
    if (_player?.platform is! mpv.NativePlayer) return;
    _videoOutputWanted = enabled;
    _layer?.videoWanted = enabled;
    // No surface, no picture, whatever is asked: it comes back with one.
    if (_layer != null && !_layer!.hasSurface) return;
    await (_player!.platform as dynamic).setProperty('vid', enabled ? 'auto' : 'no');
  }

  @override
  bool get canTurnAudioOff => !kIsWeb;

  @override
  bool get supportsSubtitleDelay => _player?.platform is mpv.NativePlayer;

  @override
  Future<void> setSubtitleTiming(SubtitleTimeMap map) async {
    if (_player?.platform is! mpv.NativePlayer) return;
    final native = _player!.platform as dynamic;
    for (final MapEntry(:key, :value) in mpvSubtitleTimingProperties(map).entries) {
      await native.setProperty(key, value);
    }
  }

  @override
  Future<void> loadVideo(String url, bool play, {Duration startPosition = Duration.zero}) async {
    // Here well before the first line is.
    unawaited(loadSubtitleFont());
    _arrival?.cancel();
    _loadCompleter = Completer<void>();
    _brokenOff = false;
    _deadStreamWatch?.cancel();
    _sinceArrival.reset();
    _silencePatience = !fromServer || kIsWeb
        ? null
        : conversion
            ? const Duration(seconds: 60)
            : const Duration(seconds: 20);
    fromServer = false;
    final comesBack = goesOn && _silencePatience != null;
    goesOn = false;
    _headedFor.open(_silencePatience == null || startPosition == Duration.zero ? null : startPosition);
    // The last film's size is not this one's.
    _videoSize.value = null;
    _textureSize?.setSource(null);
    // What is reported as playing is the last thing asked for, and a file
    // opened paused is asked not to play. Without this a group's load - which
    // opens paused and waits for the group - went on reading as playing from
    // the item before, and SyncPlay threw away the resume meant to start it
    // as one it had already carried out.
    _musicPaused = !play;
    _scrubber.cancel();
    _seekTarget = null;
    _seekStallPoll?.cancel();
    // A new file starts at the volume the user set. A pause fades mpv's own
    // volume down to nothing before it pauses, and only a play() fades it
    // back up - but the next file opens playing without one, so after any
    // pause (a SyncPlay group pauses before every next episode) it started
    // silent, with every volume control still showing the level it was at.
    _fadeTimer?.cancel();
    _fadeTimer = null;
    await _player?.setVolume(_preferredVolume);
    // mpv keeps a subtitle delay and speed across files; each video starts
    // at the timing its file has (the wrapper puts back what is chosen for it
    // once it is open).
    await setSubtitleTiming(SubtitleTimeMap.identity);
    _firstLoadAttempt = DateTime.now();
    _guardUpscaling();
    _openTiming.begin();
    _tracksAfterStep = null;
    _audioPick++;
    _subtitlePick++;
    _loggedTrackLists = false;
    if (_player != null && _openingWatched[_player!] == true) _opening.begin();

    await _restoreHwdec();
    _openErrors.clear();
    _failureReported = false;
    _loadGivenUp = false;
    _invalidTimestampWarnings = 0;
    _invalidTimestampWindowStart = null;
    if (_fixedFrameRateTiming) {
      _fixedFrameRateTiming = false;
      await _setCorrectPts(true);
    }

    // The start goes on the Media: media_kit sets it as the file loads. A
    // `start` set beforehand is wiped by the unload of whatever was open -
    // the previous item, or this one on a retry - and the file opened at 0:00.
    // Not on the web: there media_kit only starts a direct file at it (an HLS
    // stream ignores it), and reports every position as at least the start, so
    // the seek below saw a film at 0:00 as already there and never went.
    await setStartPosition(startPosition);
    // Told of the start by an event; where that is not followed, exact.
    final nearby = resumeNearby && play && _player != null && _openingWatched[_player!] == true;
    resumeNearby = false;
    await _resume.begin(startPosition, near: nearby);
    if (startPosition > Duration.zero) _log.info('load: starts ${nearby ? 'on the keyframe before' : 'exactly at'} its place');
    final mediaStart = kIsWeb || startPosition <= Duration.zero ? null : startPosition;
    await _prepareConversionOpen(url, startPosition);

    // The surface under the app, while the picture goes there: for as long
    // as something plays, let go of at [stop] - it is one layer fewer over
    // every page after.
    _expectVideoSize();
    await _expectHdr();
    // An HDR film is in HDR from its first frame, whatever played before.
    await _colourSpaceHdr?.setSdrFilm(false);
    await _layer?.attach();
    await _applyPassthrough();
    // Before the file opens: a filter left on for a track that is passed
    // through opened it with no sound at all.
    await _applySound();
    await _applyAudioOutput();
    await _findOutput();
    await _prepareVideoSurface();
    await _applyStartTracks();
    // In a browser the last film's subtitle would play on over this one.
    _browserSubtitles.clear(_player?.platform);
    Future<void> openMedia() => openOnTheWayTo(
          _player,
          startPosition,
          () async => _player?.open(mpv.Media(url, start: mediaStart), play: play),
        );
    if (!await _playPreopenedNext(url, mediaStart, play)) {
      await dropPreopenedNext();
      await openMedia();
    }

    _retryTimer?.cancel();
    _retryTimer = null;

    final loading = _loadCompleter;
    _retryTimer = RestartableTimer(
      _currentRetryDuration,
      () async {
        await Future.delayed(const Duration(milliseconds: 150));
        // The file may have come in during the wait. Opening it again then
        // threw away where it had started, after the backup seek was spent:
        // a resume that began at the right place jumped back to 0:00.
        if (loading?.isCompleted != false || !identical(loading, _loadCompleter)) return;
        final pastCap = DateTime.now().isAfter(_firstLoadAttempt.add(_maxRetryDuration));
        final idleActive = pastCap ? null : await _property('idle-active');
        switch (nextLoadRetry(pastCap: pastCap, idleActive: idleActive)) {
          case LoadRetry.giveUp:
            log("Max retry duration reached, stopping retries.");
            _retryTimer?.cancel();
            _retryTimer = null;
            // Told even when a failure of this load was told before: that
            // one may have been waited out (the network), and this is the end.
            final failure = classifyStalledOpen(_openErrors.lines).asGivenUp();
            if (comesBack && failure.kind == PlaybackFailureKind.network) {
              _brokenOff = true;
              setState(lastState.update(buffering: true, completed: false, position: startPosition));
              _tellBroken(startPosition, failure.detail);
              return;
            }
            _log.warning('playback failed: $failure');
            if (!_failures.isClosed) _failures.add(failure);
          case LoadRetry.keepWaiting:
            _retryTimer?.reset();
          case LoadRetry.reopen:
            // mpv has given the file up; what it said on the way tells
            // whether the server could do better than another try of it.
            final failure = stalledOpenFailure(idleActive: idleActive, lines: _openErrors.lines);
            if (failure != null) _reportFailure(failure);
            // The report may have put the error up meanwhile: nothing is
            // opened behind it, nor for a load that has been replaced.
            bool stillWanted() => !_loadGivenUp && identical(loading, _loadCompleter);
            if (!stillWanted()) return;
            log("Retrying to load video $url");
            await setStartPosition(startPosition);
            if (!stillWanted()) return;
            await openMedia();
            _retryTimer?.reset();
        }
      },
    );

    // Wait for the player to be ready
    final opened = _player;
    if (opened != null && _loadCompleter?.isCompleted == false) {
      _arrival?.cancel();
      _arrival = FileArrival(
        buffering: opened.stream.buffering,
        duration: opened.stream.duration,
        lengthNow: () => opened.state.duration,
        onArrived: _finishedLoading,
      );
    }

    if (startPosition != Duration.zero && kIsWeb) {
      // The browser starts every file at 0:00; it goes to the start as soon as
      // it knows the length, before much of the beginning has played. A
      // converted film is fetched from there already (see [openOnTheWayTo]).
      final player = _player;
      final loading = _loadCompleter;
      unawaited(player?.stream.duration
          .firstWhere((duration) => duration > Duration.zero)
          .timeout(const Duration(seconds: 15))
          .then((_) async {
        if (!identical(loading, _loadCompleter) || !identical(player, _player)) return;
        await player.seek(startPosition);
      }).catchError((_) {}));
    } else if (startPosition != Duration.zero && !nearby) {
      // A backup seek for a start mpv did not take. Judged on the first
      // position mpv reports, not on the moment the file is known: by then
      // mpv is still on its way to the start and reads 0:00, and a second
      // seek threw away the download it had begun - seconds of nothing on a
      // phone before the picture came.
      final player = _player;
      final loading = _loadCompleter;
      unawaited(player?.stream.position
          .firstWhere((position) => position > Duration.zero)
          .timeout(const Duration(seconds: 15))
          .then((position) async {
        if (!identical(loading, _loadCompleter) || !identical(player, _player)) return;
        if (position.inSeconds < startPosition.inSeconds - 5) await player.seek(startPosition);
      }).catchError((_) {}));
    }
    return setState(lastState.update(buffering: true));
  }

  /// Apply ReplayGain normalization for the given [item] before loading it.
  /// Call this before [loadVideo] when starting an audio queue item.
  Future<void> applyReplayGainForItem(ItemBaseModel? item) async {
    // Music: night mode and dialogue boost are for films.
    soundTrack = null;
    await _applySound();
    await applyReplayGain(item);
  }

  /// The song ReplayGain was last set for; null for a film.
  AudioModel? _replayGainSong;

  /// ReplayGain for [item], a song; a film, or nothing, plays without. Set
  /// for each: the mpv context, and what it was told, outlives them.
  Future<void> applyReplayGain(ItemBaseModel? item, {mpv.Player? targetPlayer}) async {
    _replayGainSong = item is AudioModel ? item : null;
    final player = targetPlayer ?? _player;
    if (player?.platform is! mpv.NativePlayer) {
      return;
    }

    final nativePlayer = player!.platform as dynamic;
    try {
      for (final MapEntry(:key, :value) in mpvReplayGain(_settings, song: _replayGainSong).entries) {
        await nativePlayer.setProperty(key, value);
      }
    } catch (error) {
      // mpv has had these since 0.13. The audio filters are the sound
      // settings' (see [_applySound]); the loudnorm once put there in place
      // of these is in no libmpv the app ships on Windows.
      log('ReplayGain not set: $error');
    }
  }

  /// The film's frame rate as the server has it, for the next [loadVideo]
  /// (see [MpvConversionOpen.prepare]). Used up by it.
  double? frameRateHint;

  MpvConversionOpen? _conversionOpen;

  Future<void> _prepareConversionOpen(String url, Duration place) async {
    final rate = frameRateHint;
    frameRateHint = null;
    try {
      await _conversionOpen?.prepare(url, place, conversion: conversion, frameRate: rate);
    } catch (e) {
      log('conversion opened the slow way: $e');
    }
  }

  Future<void> setStartPosition(Duration position) async {
    if (_player?.platform is mpv.NativePlayer) {
      await (_player?.platform as dynamic).setProperty(
        'start',
        mpvStart(position),
      );
    }
  }

  void _finishedLoading() {
    _loadCompleter?.complete();
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  @override
  void giveUpLoading() {
    _loadGivenUp = true;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  @override
  Future<void> open(BuildContext context) async => Navigator.of(context, rootNavigator: true).push(VideoPlayerRoute());

  List<mpv.SubtitleTrack> get subTracks => _player?.state.tracks.subtitle ?? [];
  mpv.SubtitleTrack get subtitleTrack => _player?.state.track.subtitle ?? mpv.SubtitleTrack.no();

  List<mpv.AudioTrack> get audioTracks => _player?.state.tracks.audio ?? [];
  mpv.AudioTrack get audioTrack => _player?.state.track.audio ?? mpv.AudioTrack.no();

  void _startPlaybackFade(bool fadingIn) {
    final player = _player;
    // Broken off, play would start the film over (media_kit's play after an
    // end): what is wanted is kept for when it is back.
    if (player == null || _brokenOff) return;

    _fadeTimer?.cancel();

    if (!_fadesTransport) {
      if (fadingIn) {
        player.play();
      } else {
        player.pause();
      }
      return;
    }

    const stepMs = 16;
    final steps = playPauseFadeDuration.inMilliseconds ~/ stepMs;
    final stepSize = _preferredVolume / steps;

    if (fadingIn) player.play();

    // Counted as well as measured: the fade reads the volume back from the
    // player, and a pause must not depend on that reading ever reaching zero.
    var ticks = 0;
    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      final p = _player;
      if (p == null) {
        timer.cancel();
        return;
      }
      final overdue = ++ticks > steps + 2;
      if (fadingIn) {
        final next = overdue ? _preferredVolume : (p.state.volume + stepSize).clamp(0.0, _preferredVolume);
        p.setVolume(next);
        if (next >= _preferredVolume) timer.cancel();
      } else {
        final next = overdue ? 0.0 : (p.state.volume - stepSize).clamp(0.0, VideoPlayerSettingsModel.boostedVolumeMax);
        p.setVolume(next);
        if (next <= 0.0) {
          timer.cancel();
          p.pause();
        }
      }
    });
  }

  @override
  Future<void> pause() async {
    _musicPaused = true;
    setState(lastState.update(playing: false));
    unawaited(releaseAudioSession(_audioSession));
    _startPlaybackFade(false);
  }

  @override
  Future<void> play() async {
    _musicPaused = false;
    _sinceArrival.reset();
    setState(lastState.update(playing: true));
    unawaited(_audioSession?.setActive(true));
    _startPlaybackFade(true);
  }

  @override
  Future<void> playOrPause() async {
    if ((_player?.state.playing ?? lastState.playing) == true) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    _scrubber.cancel();
    if (_movedAtBreak(position)) return;
    await _sendSeek(position, SeekPrecision.exact);
  }

  /// Paces quick runs of seeks (see [ScrubSeeker]); a plain [seek] ends one.
  late final ScrubSeeker _scrubber = ScrubSeeker(send: _sendSeek, landed: _waitLanded);

  @override
  Future<void> scrubTo(Duration position) async {
    if (!_movedAtBreak(position)) _scrubber.scrub(position);
  }

  /// A seek in a film that is broken off: where it comes back.
  bool _movedAtBreak(Duration position) {
    if (_brokenOff) setState(lastState.update(position: position));
    return _brokenOff;
  }

  @override
  bool get pacesScrubs => true;

  @override
  Duration? get scrubTarget => _scrubber.target;

  Future<void> _sendSeek(Duration position, SeekPrecision precision) async {
    if (_resume.pending) _log.info('load: a seek to ${position.inSeconds}s before the film started');
    await _resume.cancel();
    // A keyframe seek lands wherever the keyframe is: nothing to compare.
    _seekTarget = precision == SeekPrecision.exact ? position : null;
    _headedFor.place = _silencePatience == null ? null : position;
    _sinceArrival.reset();
    // Back into the film, away from its end: the next item is not about to
    // come, and the film gets its full read-ahead back.
    final duration = _player?.state.duration ?? Duration.zero;
    if (_nextUrl != null && duration - position > nextPreopenWindow + const Duration(seconds: 30)) {
      await dropPreopenedNext();
    }
    if (precision == SeekPrecision.keyframe && _player?.platform is mpv.NativePlayer) {
      await (_player!.platform as dynamic)
          .command(['seek', (position.inMilliseconds / 1000).toStringAsFixed(3), 'absolute+keyframes']);
    } else {
      await _player?.seek(position);
    }
    if (_musicPaused) _watchPausedBuffering();
    _watchSeekStall(position);
    _watchForDeadStream();
  }

  /// Waits until mpv has shown the picture a seek to [target] went for - as
  /// [_landed], but a keyframe seek is done wherever it landed - or
  /// [abandoned] says it no longer matters.
  Future<void> _waitLanded(Duration target, SeekPrecision precision, bool Function() abandoned) async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    final clock = Stopwatch()..start();
    var seen = false;
    while (!abandoned() && identical(_player, player)) {
      try {
        final seeking = await native.getProperty('seeking') as String == 'yes';
        seen = seen || seeking;
        // Asked straight after the command mpv may not have begun on it yet.
        if (!seeking && (seen || clock.elapsed > const Duration(milliseconds: 150))) {
          if (precision == SeekPrecision.keyframe || await _landed(native)) return;
        }
      } catch (_) {
        return;
      }
      await Future.delayed(const Duration(milliseconds: 30));
    }
  }

  Timer? _seekStallPoll;

  /// Re-opens the video decoder when a seek gets stuck with the film in hand
  /// (see [SeekStallJudge]), once for each seek, at the seek's own position.
  ///
  /// On a television a few quick seeks back left MediaCodec holding all of
  /// its output buffers: the player sat loading with seconds read ahead,
  /// pause and play did nothing, and only leaving the player got out. Taking
  /// the video track off and putting it back makes mpv build a new decoder.
  /// The sound and the file stay as they are.
  void _watchSeekStall(Duration target) {
    _seekStallPoll?.cancel();
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    final judge = SeekStallJudge();
    final clock = Stopwatch()..start();
    var asking = false;
    _seekStallPoll = Timer.periodic(const Duration(seconds: 1), (timer) async {
      // Long enough for a slow network to have sent a stretch and a stuck
      // decoder to have shown itself; a seek still waiting then is the
      // network's, which the player's own buffering shows.
      if (!identical(_player, player) || clock.elapsed > const Duration(seconds: 30)) {
        timer.cancel();
        return;
      }
      if (asking) return;
      asking = true;
      try {
        final seconds = double.tryParse(await native.getProperty('time-pos') as String);
        final cached = double.tryParse(await native.getProperty('demuxer-cache-duration') as String) ?? 0;
        final verdict = judge.observe(SeekSample(
          at: clock.elapsed,
          seeking: await native.getProperty('seeking') as String == 'yes',
          paused: await native.getProperty('pause') as String == 'yes',
          position: seconds == null ? null : Duration(milliseconds: (seconds * 1000).round()),
          cached: Duration(milliseconds: (cached * 1000).round()),
        ));
        if (!timer.isActive) return;
        if (verdict == SeekStallVerdict.wait) return;
        timer.cancel();
        if (verdict == SeekStallVerdict.stalled) await _reopenVideoDecoder(native, target);
      } catch (_) {
        // Not answered this round; asked again on the next.
      } finally {
        asking = false;
      }
    });
  }

  Future<void> _reopenVideoDecoder(dynamic native, Duration target) async {
    // With no picture wanted, or no surface to put one on, there is no
    // decoder to be stuck: [setVideoOutputEnabled] brings it back later.
    if (!_videoOutputWanted || (_layer != null && !_layer!.hasSurface)) return;
    _log.warning('seek to ${target.inMilliseconds}ms stuck with the film in hand; re-opening the video decoder');
    await native.setProperty('vid', 'no');
    await native.setProperty('vid', 'auto');
    await _player?.seek(target);
  }

  /// Where the last seek was sent, until the next file.
  Duration? _seekTarget;

  /// Whether mpv has arrived where it was last sent. Asked straight after a
  /// seek it has often not begun on it yet and still says it is not seeking,
  /// from where it was: taken at its word, a phone's one-second seek was
  /// measured as none at all.
  Future<bool> _landed(dynamic native) async {
    if (await native.getProperty('seeking') as String != 'no') return false;
    final target = _seekTarget;
    if (target == null) return true;
    final at = double.tryParse(await native.getProperty('time-pos') as String);
    return at != null && (at - target.inMilliseconds / 1000).abs() < 1.0;
  }

  /// Wait until mpv, paused, has what it needs to start playing the moment
  /// it is told to: no seek under way and a stretch of the film in hand.
  ///
  /// Knowing a file's tracks is not that. A file opened part-way through
  /// still has to fetch and decode from there, and a phone told to play
  /// before it had showed a black picture for two seconds - while its group,
  /// which had been told it was ready, played on without it.
  Future<void> waitUntilPlayable({Duration timeout = const Duration(seconds: 4)}) async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    final deadline = DateTime.now().add(timeout);
    // Timed into the log in its two halves, landing on the position and
    // having film in hand, so a slow start can be read rather than guessed at.
    final timer = Stopwatch()..start();
    int? landedAfter;
    var cached = 0.0;
    while (DateTime.now().isBefore(deadline) && identical(_player, player)) {
      try {
        final landed = await _landed(native);
        cached = double.tryParse(await native.getProperty('demuxer-cache-duration') as String) ?? 0;
        final idle = await native.getProperty('demuxer-cache-idle') as String;
        if (landed) {
          landedAfter ??= timer.elapsedMilliseconds;
          // Half a second in hand is enough to start on: on a connection
          // that can carry the film at all it is refilled faster than it
          // is played.
          if (cached >= 0.5 || (idle == 'yes' && cached > 0)) break;
          // And mpv does not always say what it has. Landed, it has decoded
          // the picture it stands on; a seek to the edge of what was cached
          // then read nothing in hand for four seconds, on a player that
          // started at once when told to, and its group stood still for it.
          if (timer.elapsedMilliseconds - landedAfter > 400) break;
        }
      } catch (_) {
        // Not there to be asked yet.
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    _log.info('playable: on its position after ${landedAfter ?? '-'}ms, '
        '${cached.toStringAsFixed(1)}s in hand after ${timer.elapsedMilliseconds}ms');
  }

  Timer? _pausedBufferPoll;

  /// A paused mpv goes on reporting that it is buffering until its cache is
  /// full, long after the seek has landed and there is plenty to play - and
  /// a SyncPlay group waits on exactly that report before it resumes, two
  /// seconds on a phone for every seek. So while paused, mpv is asked what
  /// it actually has: the seek done and a stretch of the film in hand is
  /// ready, whatever the flag says.
  void _watchPausedBuffering() {
    _pausedBufferPoll?.cancel();
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return;
    final native = player.platform as dynamic;
    var ticks = 0;
    var asking = false;
    _pausedBufferPoll = Timer.periodic(const Duration(milliseconds: 50), (timer) async {
      if (++ticks > 120 || !identical(_player, player) || !_musicPaused) {
        timer.cancel();
        return;
      }
      if (asking) return;
      if (!lastState.buffering) {
        // The seek may not have raised it yet.
        if (ticks > 6) timer.cancel();
        return;
      }
      asking = true;
      try {
        final landed = await _landed(native);
        final cached = double.tryParse(await native.getProperty('demuxer-cache-duration') as String) ?? 0;
        final idle = await native.getProperty('demuxer-cache-idle') as String;
        if (landed && (cached >= 0.5 || idle == 'yes') && timer.isActive && _musicPaused) {
          timer.cancel();
          setState(lastState.update(buffering: false));
        }
      } catch (_) {
        // Not answered this round; asked again on the next.
      } finally {
        asking = false;
      }
    });
  }

  // mpv parses tracks asynchronously after open(); at playback start the list is still empty, so a
  // positional lookup would miss and leave mpv on its own default pick. Wait (capped) for [index].
  // media_kit's web player never lists a file's tracks, so there it would only ever time out.
  // Only where the stream lists the server's tracks (see [listsServerTracks]): a transcode never
  // has the track asked for at its place, and every pick on one sat out the whole cap.
  Future<void> _awaitTrack(int index, int Function(mpv.Tracks) count) async {
    await _tracksAfterStep;
    final player = _player;
    if (player == null || index < 0 || count(player.state.tracks) > index + 2) return;
    if (player.platform is! mpv.NativePlayer) return;
    await player.stream.tracks
        .firstWhere((tracks) => count(tracks) > index + 2)
        .timeout(const Duration(seconds: 5), onTimeout: () => player.state.tracks);
  }

  Future<PlaybackDiagnostics?> diagnostics() async {
    final player = _player;
    if (player?.platform is! mpv.NativePlayer) return null;
    final sample = await readPlaybackDiagnostics(
      _property,
      fallback: _hwdecFellBack ? '${_plan.hwdec} â†’ ${_plan.hwdecFallback}' : null,
    );
    return identical(player, _player) ? sample : null;
  }

  /// What mpv says [property] is (`aid` for the selected audio track,
  /// `idle-active`), or null when it cannot be asked: on the web, or with no
  /// player.
  Future<String?> _property(String property) async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return null;
    try {
      return await (player.platform as dynamic).getProperty(property) as String;
    } catch (_) {
      return null;
    }
  }

  /// What mpv says about the network side of the stream at [at], for
  /// adaptive quality; null when it cannot be asked.
  Future<NetworkSample?> networkSample(DateTime at) async {
    final stalled = await _property('paused-for-cache');
    if (stalled == null) return null;
    final paused = await _property('pause');
    final seeking = await _property('seeking');
    final speed = int.tryParse(await _property('cache-speed') ?? '') ?? 0;
    final ahead = double.tryParse(await _property('demuxer-cache-duration') ?? '') ?? 0;
    return NetworkSample(
      at: at,
      stalled: stalled == 'yes',
      paused: paused == 'yes',
      seeking: seeking == 'yes',
      cacheSpeed: speed,
      cachedAhead: Duration(milliseconds: (ahead * 1000).round()),
    );
  }

  /// Bumped by every pick and every load, so a pick still waiting for a track
  /// list gives way to a newer pick of the same kind, or to the next file.
  int _audioPick = 0;
  int _subtitlePick = 0;

  @override
  Future<int> setAudioTrack(AudioStreamModel? model, PlaybackModel playbackModel) async {
    final wantedAudioStream = model ?? playbackModel.defaultAudioStream;
    if (wantedAudioStream == null) return -1;
    // The browser's player throws at any track: the pick is the server's to
    // bring, by the reload that follows it.
    if (_player case final player? when player.platform is! mpv.NativePlayer) return wantedAudioStream.index;
    final pick = ++_audioPick;
    if (wantedAudioStream.index == AudioStreamModel.no().index) {
      _log.info('Audio off: the model asked for no track '
          '(model index ${playbackModel.mediaStreams?.defaultAudioStreamIndex})');
      await _opening.untilOpened();
      if (pick != _audioPick) return wantedAudioStream.index;
      _audioReturn.chose('no');
      await _player?.setAudioTrack(mpv.AudioTrack.no());
    } else {
      // The model's list carries an "off" entry first, so its position is one
      // ahead of the file's own tracks.
      final index = (playbackModel.audioStreams?.indexOf(wantedAudioStream) ?? -1) - 1;
      if (index < 0) {
        _log.warning('Audio ${wantedAudioStream.index} "${wantedAudioStream.displayTitle}" '
            'is not in the model\'s list; leaving the track alone');
        return wantedAudioStream.index;
      }
      if (listsServerTracks(playbackModel)) await _awaitTrack(index, (tracks) => tracks.audio.length);
      await _opening.untilOpened();
      if (pick != _audioPick) return wantedAudioStream.index;
      final internalTracks = audioTracks.getRange(2, audioTracks.length).toList();
      final audioTrack = internalTracks.elementAtOrNull(index);
      _log.info('Audio ${wantedAudioStream.index} "${wantedAudioStream.displayTitle}": '
          'mpv has ${internalTracks.length}, picked ${audioTrack == null ? 'nothing' : 'track $index'}');
      // Not when mpv is on it already, as it is for any file with one
      // audio track: choosing it again rebuilds the audio output, which on
      // a phone is half a second at the front of every start.
      _audioReturn.chose(audioTrack?.id ?? 'auto');
      if (audioTrack != null && await _property('aid') != audioTrack.id) {
        await _switchSound(SoundTrack.of(wantedAudioStream), () async => _player?.setAudioTrack(audioTrack));
      } else if (audioTrack == null && _openedOn.aid != 'auto') {
        // Opened on a track the file turned out not to have: mpv's own
        // choice over no sound at all.
        await _player?.setAudioTrack(mpv.AudioTrack.auto());
      }
    }
    return wantedAudioStream.index;
  }

  @override
  Future<void> setSpeed(double speed) async => _player?.setRate(speed);

  /// The tracks that came out of the media file, in its own order.
  ///
  /// The first two entries of mpv's list are its "auto" and "no" pseudo
  /// tracks. A subtitle file loaded during playback is not always appended
  /// after the file's own tracks: the one the server marks as default is
  /// loaded while mpv is still opening the stream, so it takes the first id
  /// and pushes every track of the file itself one place along. Loaded files
  /// are tagged on the way in and left out here, which is what makes counting
  /// the rest mean anything.
  List<mpv.SubtitleTrack> _containerSubTracks([List<mpv.SubtitleTrack>? all]) {
    final tracks = all ?? subTracks;
    if (tracks.length <= 2) return const <mpv.SubtitleTrack>[];
    return withoutLoadedSubtitles(tracks.sublist(2), (track) => track.title);
  }

  /// Bumped when a subtitle file changes on the server, so the next
  /// selection loads it again instead of finding the old copy by its tag.
  int _subtitleGeneration = 0;

  @override
  void forgetLoadedSubtitles() {
    _subtitleGeneration++;
    // The browser's copy too: it is found by its address, which stays.
    _browserSubtitle = null;
  }

  /// mpv's `sub-add` adds a track every time it is called, so selecting the
  /// same file twice would leave two of them behind. The tag it is given on
  /// the way in is what a second selection finds it by, and what keeps it out
  /// of [_containerSubTracks].
  ///
  /// The file is fetched by mpv, from the server, and that takes as long as
  /// the server takes to hand it over. Added through media_kit's own call it
  /// held media_kit's lock for all of that, and every player call behind it
  /// waited: the audio pick, the volume, a seek, a pause - and a group's Ready,
  /// which waits for the picks. The file is added next to that lock instead,
  /// while mpv opens the film, and selected once it is in and the film is
  /// open, if it is still the pick by then.
  Future<void> _selectExternalSubtitle(SubStreamModel stream, int pick) async {
    final tag = loadedSubtitleTag(stream, generation: _subtitleGeneration);
    final loaded = subTracks.firstWhereOrNull((track) => track.title == tag);
    final player = _player;
    if (loaded != null) {
      await _opening.untilOpened();
      if (pick != _subtitlePick || !identical(player, _player)) return;
      await player?.setSubtitleTrack(loaded);
      return;
    }
    if (player == null) return;
    if (player.platform is! mpv.NativePlayer) {
      await _selectBrowserSubtitle(player, stream, pick);
      return;
    }
    final native = player.platform as dynamic;
    final id = await _loadSubtitleFile(native, stream.url!, tag);
    // In before mpv had read the film, the file is only remembered as the
    // pick, and opening the film can set that back to mpv's own (see
    // [MpvFileOpening]): a television played on with no subtitle.
    await _opening.untilOpened();
    if (pick != _subtitlePick || !identical(player, _player) || id == null) return;
    await _subtitleStep('select the file (sid=$id)', native.setProperty('sid', id) as Future<void>);
  }

  /// A subtitle file in a browser. Given the file's address on the server,
  /// as media_kit's web player is, the browser read nothing at all: its
  /// video element does not ask for CORS, so a file from another origin is
  /// refused, and it reads WebVTT only. The app reads the file instead, from
  /// an API that allows any origin, and shows its lines in a track of its
  /// own ([BrowserSubtitles]): ASS without its styling, as elsewhere with
  /// libass off, and without the comment lines the server's own WebVTT copy
  /// of an ASS file shows. Neither the film nor its start waits for it.
  Future<void> _selectBrowserSubtitle(mpv.Player player, SubStreamModel stream, int pick) async {
    // Not the last pick's lines while this one is read, nor after it failed.
    _browserSubtitles.clear(player.platform);
    // A picture track the app draws (PgsSubtitlesNotifier), from its own read.
    if (!browserReadsSubtitleFile(stream)) return;
    final url = stream.url!;
    var cues = _browserSubtitle?.$1 == url ? _browserSubtitle!.$2 : null;
    if (cues == null) {
      try {
        // The first time a track inside the film is asked for, the server
        // reads it out of the whole file, which for a large one takes a
        // while (as for a PGS track, see PgsSubtitlesNotifier).
        final response = await http.get(Uri.parse(url)).timeout(const Duration(minutes: 3));
        if (response.statusCode != 200) {
          _log.warning('Subtitle file not loaded: HTTP ${response.statusCode}');
          return;
        }
        cues = await parseSubtitleCuesInBackground(utf8.decode(response.bodyBytes, allowMalformed: true));
      } catch (e) {
        // Not the error itself: it can carry the address, and with it the key.
        _log.warning('Subtitle file not loaded: ${e.runtimeType}');
        return;
      }
      _browserSubtitle = (url, cues);
    }
    await _opening.untilOpened();
    if (pick != _subtitlePick || !identical(player, _player)) return;
    _browserSubtitles.show(player.platform, cues);
  }

  /// The text subtitle showing in a browser (see [_selectBrowserSubtitle]).
  final BrowserSubtitles _browserSubtitles = BrowserSubtitles();

  /// The last file read for the browser, by address: picked again, it is not
  /// read again.
  (String, SubtitleCueList)? _browserSubtitle;

  /// One step of a subtitle pick, put in the log if it takes more than two
  /// seconds and again when it does finish: a pick whose steps never all
  /// came back held up every group start, and the log said nothing.
  Future<void> _subtitleStep(String step, Future<void> work) async {
    final watch = Stopwatch()..start();
    final slow = Timer(const Duration(seconds: 2), () => _log.warning('Subtitle: "$step" not back after 2s'));
    try {
      await work;
    } finally {
      slow.cancel();
      if (watch.elapsed >= const Duration(seconds: 2)) {
        _log.warning('Subtitle: "$step" came back after ${watch.elapsedMilliseconds}ms');
      }
    }
  }

  /// Subtitle files mpv is fetching, by tag: a second pick of the same file
  /// waits for the first to land instead of adding it again.
  final Map<String, Future<String?>> _loadingSubtitles = {};

  /// [_addSubtitleFile], once at a time for a [tag].
  Future<String?> _loadSubtitleFile(dynamic native, String url, String tag) =>
      // A block, not an arrow: `remove` hands back what it removed - this very
      // future - and whenComplete waits for a future its callback returns, so
      // the pick waited on itself for good. Every film with a subtitle file
      // never finished its track picks, and a group start never said Ready.
      _loadingSubtitles[tag] ??= _addSubtitleFile(native, url, tag).whenComplete(() {
        _loadingSubtitles.remove(tag);
      });

  /// Picks [stream], [track] in the film, by the server's copy of it (see
  /// [pickSubtitleServerCopy]).
  Future<SubtitleCopyPick> _pickServerCopy(
    SubStreamModel stream,
    mpv.SubtitleTrack track,
    PlaybackModel playbackModel,
    int pick,
  ) async {
    final player = _player;
    if (player == null || player.platform is! mpv.NativePlayer) return SubtitleCopyPick.notUsed;
    final native = player.platform as dynamic;
    final result = await pickSubtitleServerCopy(
      address: subtitleCopyAddress?.call(playbackModel, stream),
      started: !_opening.isOpening && _openTiming.started,
      trackId: track.id,
      property: _property,
      load: (address) async {
        final tag = loadedSubtitleTag(stream, generation: _subtitleGeneration);
        return subTracks.firstWhereOrNull((track) => track.title == tag)?.id ??
            await _loadSubtitleFile(native, address, tag);
      },
      select: (id) => _subtitleStep('select the copy (sid=$id)', native.setProperty('sid', id) as Future<void>),
      overtaken: () => pick != _subtitlePick || !identical(player, _player),
    );
    if (result == SubtitleCopyPick.selected) _log.info('Subtitle ${stream.index} by the server\'s copy');
    return result;
  }

  /// Adds the file at [url] as a subtitle track tagged [tag], unselected, and
  /// returns mpv's id for it; null when it could not be had (the file went
  /// away first, or the server said no).
  Future<String?> _addSubtitleFile(dynamic native, String url, String tag) async {
    final watch = Stopwatch()..start();
    try {
      await native.command(['sub-add', url, 'auto', tag, 'auto']);
    } catch (e) {
      _log.warning('Subtitle file not loaded: $e');
      return null;
    }
    final id = await subtitleTrackIdByTitle((name) async => await native.getProperty(name) as String, tag);
    _log.info('Subtitle file in after ${watch.elapsedMilliseconds}ms${id == null ? ', but not listed' : ''}');
    return id;
  }

  @override
  Future<int> setSubtitleTrack(SubStreamModel? model, PlaybackModel playbackModel) async {
    if (_player == null) return -1;
    final wantedSubtitle = model ?? playbackModel.defaultSubStream;
    final pick = ++_subtitlePick;
    if (wantedSubtitle == null || wantedSubtitle.index == SubStreamModel.no().index) {
      await _opening.untilOpened();
      if (pick != _subtitlePick) return -1;
      _browserSubtitles.clear(_player?.platform);
      await _player?.setSubtitleTrack(mpv.SubtitleTrack.no());
      await _applyBitmapSubtitleRendering('');
      await _applyPlainAssRendering('', pick);
      return -1;
    }
    _currentSubtitleCodec = wantedSubtitle.codec;
    // A picture track libass does not draw is not lifted, a text one is.
    unawaited(_applyTextSubtitlePosition());

    final container = containerSubtitleStreams(playbackModel.subStreams);
    final containerIndex = containerIndexOf(container, wantedSubtitle);
    if (containerIndex >= 0) {
      if (listsServerTracks(playbackModel)) {
        await _awaitTrack(containerIndex, (tracks) => _containerSubTracks(tracks.subtitle).length + 2);
      }
      // A file next to the film is fetched while mpv opens the film, and
      // waits for it only once it is in (see [_selectExternalSubtitle]).
      await _opening.untilOpened();
    }
    if (pick != _subtitlePick) return wantedSubtitle.index;

    final tracks = _containerSubTracks();
    final choice = resolveSubtitlePick(
      streams: playbackModel.subStreams,
      wanted: wantedSubtitle,
      playerTrackCount: tracks.length,
    );

    _log.info('Subtitle ${wantedSubtitle.index} "${wantedSubtitle.displayTitle}" (${wantedSubtitle.codec}'
        '${wantedSubtitle.isExternal ? ', file' : ''}): ${container.length} in the container, '
        'mpv has ${tracks.length}, picked $choice');
    _logTrackLists(container, tracks);

    // Counting is the fallback, not the answer: mpv lists a file's subtitle
    // tracks in its own order, so a stream is looked up by what both sides
    // know about it first.
    int? trackIndex = choice.trackIndex;
    if (trackIndex != null) {
      final matched = matchSubtitleTrack(
        container: container,
        wanted: wantedSubtitle,
        tracks: tracks
            .map((track) => PlayerSubtitleTrack(language: track.language ?? '', title: track.title ?? ''))
            .toList(),
      );
      if (matched != null && matched != trackIndex) {
        _log.info('Subtitle #${wantedSubtitle.index} is mpv track $matched, not $trackIndex');
        trackIndex = matched;
      }
    }

    final track = trackIndex == null ? null : tracks.elementAtOrNull(trackIndex);
    final copy = track == null
        ? SubtitleCopyPick.notUsed
        : await _pickServerCopy(wantedSubtitle, track, playbackModel, pick);
    if (copy == SubtitleCopyPick.overtaken) return wantedSubtitle.index;
    if (copy == SubtitleCopyPick.selected) {
      // On, next to the film.
    } else if (track != null) {
      await _subtitleStep('select track ${track.id}', _player?.setSubtitleTrack(track) ?? Future<void>.value());
    } else if (choice.loadFile) {
      await _selectExternalSubtitle(wantedSubtitle, pick);
    } else {
      _log.warning('Subtitle ${wantedSubtitle.index} has no track in the stream and no file to load');
    }
    // What mpv ended up on decides who draws the subtitle, not what was asked
    // for: mpv draws a picture subtitle itself while the app draws text, so a
    // text track with picture rendering switched on is drawn twice, once by
    // each.
    final codec = track?.codec ?? wantedSubtitle.codec;
    await _subtitleStep('picture rendering for $codec', _applyBitmapSubtitleRendering(codec));
    await _subtitleStep('ASS rendering for $codec', _applyPlainAssRendering(codec, pick));
    unawaited(_logSettledSubtitle(wantedSubtitle));
    return wantedSubtitle.index;
  }

  /// The server's list and mpv's, side by side.
  ///
  /// Both are counted the same way, so a track that sits in a different place
  /// in one than in the other is what a picker entry playing somebody else's
  /// lines looks like from here.
  void _logTrackLists(List<SubStreamModel> container, List<mpv.SubtitleTrack> tracks) {
    if (_loggedTrackLists || tracks.isEmpty) return;
    _loggedTrackLists = true;
    _log.info('server subtitles: ${container.mapIndexed(
          (i, stream) => '$i=#${stream.index} ${stream.language}/${stream.codec} "${stream.title}"',
        ).join(' | ')}');
    _log.info('mpv subtitles: ${tracks.mapIndexed(
          (i, track) => '$i=id${track.id} ${track.language}/${track.codec} "${track.title}"',
        ).join(' | ')}');
  }

  bool _loggedTrackLists = false;

  /// The size the next video is expected to have, from the server's
  /// metadata, for [loadVideo] to make the video output ready ahead of it.
  (int, int)? videoSizeHint;

  /// The tracks the next [loadVideo] opens its file on (see [MpvStartTracks]);
  /// each load takes it, and one without leaves the choice to mpv.
  MpvStartTracks? startTracks;

  /// The audio track the next [loadVideo] starts on, for the sound settings
  /// (see [mpvSoundFor]); null for music and anything else they are not for.
  SoundTrack? soundTrack;

  /// Last audio-spdif setting accepted by mpv, independent of receiver lock.
  List<String> _passthroughInEffect = const [];

  /// The formats the output takes: in effect while the volume is at 100.
  List<String> _passthroughOffered = const [];
  late final _passthroughVolume = PassthroughVolume(
    keepsOriginal: () => _settings.surroundVolume == SurroundVolume.device,
  );

  /// Fixed while surround sound goes out as it is and is to stay that way.
  @override
  ValueListenable<RemoteVolumeControl> get volumeControl => _passthroughVolume.control;

  /// What the sound settings last set on mpv.
  MpvSound _soundApplied = MpvSound.none;

  /// The server's NormalizationGain for the film playing, when "same volume
  /// across films" is on and the server measured it (see [loudnessGain]).
  double? _loudnessGainDb;

  /// Brings the film playing to the loudness of the others by [db] (none:
  /// as it is), on top of the user's own volume, at once.
  Future<void> setLoudnessGain(double? db) async {
    _loudnessGainDb = db;
    await _applySound();
  }

  /// What the file playing now was opened on.
  MpvStartTracks _openedOn = MpvStartTracks.auto;

  /// The next item's stream, asked to be opened ahead by [preopenNext].
  String? _nextUrl;

  /// Whether [_nextUrl] is in mpv's playlist, after the film playing.
  bool _nextAppended = false;
  bool _appendingNext = false;
  Timer? _nextWatch;

  /// mpv's `cache-secs` before the next item was appended.
  String? _cacheSecsBefore;

  /// How long before the end of a film the next item is opened ahead (the
  /// app asks for it then, or once the next-up card shows).
  static const nextPreopenWindow = Duration(minutes: 2);

  /// How much of the next item mpv reads ahead of its turn.
  static const _preopenSeconds = 20;

  /// The next item's stream, when it is opened ahead and waiting in mpv's
  /// playlist.
  String? get preopenedNextUrl => _nextAppended ? _nextUrl : null;

  /// The step between a film and the next one opened ahead: the film is
  /// paused, not stopped - a stop empties mpv's playlist, and the next item
  /// with it. [loadVideo] of that item takes the step.
  Future<void> pauseForNext() async {
    _musicPaused = true;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    unawaited(releaseAudioSession(_audioSession));
    _seekStallPoll?.cancel();
    await _player?.pause();
  }

  /// Opens [url] - the next item's stream - ahead of its turn, so the switch
  /// to it is a step to the next entry of mpv's playlist instead of an open
  /// from scratch: no connection, no header to read, no first megabytes to
  /// wait for. Measured on a server 250 ms away, the first frame of the next
  /// episode came 45-70 ms after the switch instead of 450 ms (mkv) to a
  /// second (mp4 with its index at the end).
  ///
  /// It is appended once the film's own read-ahead has reached its end - mpv
  /// opens a playlist's next entry ahead only then (prefetch-playlist) - so
  /// the film playing keeps all of its read-ahead. From there mpv reads
  /// [_preopenSeconds] of the next item and no more: if nobody goes on to
  /// it, that is all that was fetched. Playback no longer runs on into the
  /// entry by itself (keep-open=always): the app goes on to the next item as
  /// it always did, and [loadVideo] of the same URL takes the step.
  Future<void> preopenNext(String url) async {
    if (_player?.platform is! mpv.NativePlayer) return;
    if (_nextUrl == url) return;
    await dropPreopenedNext();
    _nextUrl = url;
    _nextWatch = Timer.periodic(const Duration(seconds: 1), (_) => _appendNextOnceRead());
  }

  Future<void> _appendNextOnceRead() async {
    final url = _nextUrl;
    final player = _player;
    if (url == null || player == null || _nextAppended || _appendingNext) return;
    final native = player.platform as dynamic;
    _appendingNext = true;
    try {
      if (!demuxerCacheReachedEnd(await _property('demuxer-cache-state'))) return;
      // The film before this one, still in the playlist from the last step.
      // Taken out only now: right at the step it could go while the film it
      // stepped to was still loading, from under media_kit's start position.
      for (var i = 0; i < 4 && player.state.playlist.index > 0; i++) {
        await player.remove(0);
      }
      // At its end already, or a playlist this did not make: not here.
      if (await _property('eof-reached') == 'yes' || player.state.playlist.medias.length != 1) {
        _nextWatch?.cancel();
        return;
      }
      _nextWatch?.cancel();
      _cacheSecsBefore = await _property('cache-secs');
      await native.setProperty('cache-secs', '$_preopenSeconds');
      await native.setProperty('keep-open', 'always');
      if (_nextUrl != url || !identical(player, _player)) {
        await _restoreAfterNext(native);
        return;
      }
      await player.add(mpv.Media(url));
      _nextAppended = true;
      _log.info('Next item opened ahead');
    } catch (e) {
      log('next item not opened ahead: $e');
    } finally {
      _appendingNext = false;
    }
  }

  /// Takes the step to the next item opened ahead, when [url] is it; false
  /// when it is not, and the file is to be opened the usual way.
  Future<bool> _playPreopenedNext(String url, Duration? start, bool play) async {
    final player = _player;
    // A load that opens paused (a group's) waits for its own start.
    if (!_nextAppended || _nextUrl != url || !play || player == null) return false;
    final playlist = player.state.playlist;
    if (playlist.medias.length != 2 || playlist.index != 0) return false;
    final native = player.platform as dynamic;
    try {
      // The entry goes again with where it is to start, known only now; mpv
      // finds what it opened ahead by the URL, which is the same.
      await player.remove(1);
      await player.add(mpv.Media(url, start: start));
      await native.setProperty('cache-secs', _cacheSecsBefore ?? '$_defaultCacheSecs');
      // An open starts media_kit's track list over; a step does not, and the
      // picks after the load would read the last film's list. They wait for
      // the next one to come in - or, when it is the same as the last and
      // mpv says nothing, a moment.
      _tracksAfterStep = player.stream.tracks.first
          .timeout(const Duration(milliseconds: 1500), onTimeout: () => player.state.tracks)
          .then<void>((_) {}, onError: (Object _) {});
      await player.next();
      await native.setProperty('keep-open', 'yes');
      _log.info('Next item: stepped to the one opened ahead');
      return true;
    } catch (e) {
      log('next item opened ahead could not be played: $e');
      try {
        await _restoreAfterNext(native);
      } catch (_) {}
      return false;
    } finally {
      _nextWatch?.cancel();
      _nextUrl = null;
      _nextAppended = false;
      _cacheSecsBefore = null;
    }
  }

  /// Set by a step to the next item opened ahead, until mpv has listed its
  /// tracks; see [_playPreopenedNext].
  Future<void>? _tracksAfterStep;

  /// mpv's own `cache-secs` (a thousand hours).
  static const _defaultCacheSecs = 3600000;

  /// Lets go of the next item opened ahead, if there is one: its playlist
  /// entry goes, and the film playing gets its read-ahead and its stop at the
  /// end back.
  Future<void> dropPreopenedNext() async {
    _nextWatch?.cancel();
    _nextWatch = null;
    final appended = _nextAppended;
    _nextUrl = null;
    _nextAppended = false;
    final player = _player;
    if (!appended || player == null) return;
    try {
      final playlist = player.state.playlist;
      if (playlist.medias.length > 1 && playlist.index == 0) await player.remove(1);
      await _restoreAfterNext(player.platform as dynamic);
    } catch (e) {
      log('next item opened ahead not let go: $e');
    }
  }

  Future<void> _restoreAfterNext(dynamic native) async {
    await native.setProperty('keep-open', 'yes');
    await native.setProperty('cache-secs', _cacheSecsBefore ?? '$_defaultCacheSecs');
    _cacheSecsBefore = null;
  }

  /// Set before the file is opened, as options: mpv opens the file on them.
  /// Nothing plays at that point - the item before was stopped - so they
  /// switch nothing. `aid` and `sid` keep their value from file to file, so
  /// every load sets both, `auto` where it knows nothing.
  Future<void> _applyStartTracks() async {
    final tracks = startTracks ?? MpvStartTracks.auto;
    startTracks = null;
    _openedOn = tracks;
    _audioReturn.chose(tracks.aid);
    if (_player?.platform is! mpv.NativePlayer) return;
    final native = _player!.platform as dynamic;
    try {
      await native.setProperty('aid', tracks.aid);
      await native.setProperty('sid', tracks.sid);
      if (tracks != MpvStartTracks.auto) _log.info('Opening on $tracks');
    } catch (e) {
      log('start tracks not set: $e');
    }
  }

  /// The layer's buffer made at the film's shape from the start where mpv
  /// draws into it itself (macOS), from [videoSizeHint]. Made at the screen's
  /// shape until mpv knew the film's, its swapchain was made twice before
  /// the first picture, and that picture went out at the wrong shape.
  /// Set before the layer is attached: the host keeps the last buffer size it
  /// was given and makes the layer at it. A frame is asked for so the hole
  /// sends it even while nothing on the page moves. Cleared at [stop].
  void _expectVideoSize() {
    if (!_plan.layer || !_plan.mpvDraws || defaultTargetPlatform != TargetPlatform.macOS) return;
    final hint = videoSizeHint;
    VideoSurface.expectedVideoSize =
        hint == null || hint.$1 <= 0 || hint.$2 <= 0 ? null : Size(hint.$1.toDouble(), hint.$2.toDouble());
    WidgetsBinding.instance.scheduleFrame();
  }

  /// On Android the video surface is made at the video's size. Made once the
  /// file shows its size, it restarted the decoder - a second seek and decode
  /// on a resume, about a second and a half on a phone before the picture.
  Future<void> _prepareVideoSurface() async {
    final hint = videoSizeHint;
    videoSizeHint = null;
    if (hint == null || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final (width, height) = hint;
    if (width <= 0 || height <= 0) return;
    try {
      final platform = await _controller?.platform.future.timeout(const Duration(seconds: 2));
      // Dynamic while a media_kit_video without prepareVideoSize can still
      // be the one built against: there it is skipped, as before.
      await (platform as dynamic)?.prepareVideoSize(width, height);
    } on NoSuchMethodError {
      // An older media_kit_video: the surface is made when the video shows its size.
    } catch (e) {
      log('video surface could not be prepared: $e');
    }
  }

  /// What mpv settled on, read back from mpv itself a moment after the switch.
  ///
  /// Tells a track that was never switched to apart from one that was, and
  /// says whether mpv is drawing the subtitle as well as the app is.
  Future<void> _logSettledSubtitle(SubStreamModel wanted) async {
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final properties = <String, String>{};
      for (final name in const [
        'sid',
        'secondary-sid',
        'sub-visibility',
        'current-tracks/sub/lang',
        'current-tracks/sub/codec',
        'current-tracks/sub/title',
        'current-tracks/sub/external',
      ]) {
        properties[name] = await getMpvProperty(platform, name);
      }
      _log.info('mpv settled for #${wanted.index} "${wanted.displayTitle}": '
          '${properties.entries.map((e) => '${e.key}=${e.value}').join(', ')}');
    } catch (error) {
      _log.warning('Could not read back mpv subtitle state: $error');
    }
  }

  /// Lets mpv draw a bitmap subtitle itself.
  ///
  /// Without libass, subtitles are drawn by the app as text from what mpv
  /// decodes, and mpv's own rendering is off. A bitmap track decodes to no
  /// text at all, so a film whose only subtitle is a Blu-ray PGS track was
  /// played with the track selected and nothing on screen. mpv can draw those
  /// without libass; it is switched on for them and off again for text, which
  /// would otherwise be drawn twice.
  Future<void> _applyBitmapSubtitleRendering(String codec) async {
    if (libassDraws(_settings)) return;
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    final bitmap = isBitmapSubtitleCodec(codec);
    _pictureSubtitle = bitmap;
    _pictureSubtitleCodec = codec.toLowerCase();
    try {
      await setMpvProperty(platform, 'sub-visibility', bitmap ? 'yes' : 'no');
    } catch (e) {
      log('sub-visibility could not be set: $e');
    }
    if (bitmap) await _applyPictureSubtitleLook();
  }

  /// With libass on, hands a plain ASS track to the app's own drawing: mpv
  /// stops drawing it and [_VideoSubtitles] draws its text. Any other track
  /// gives the drawing back to libass.
  ///
  /// The header is read from mpv once the track is in; a file loaded from the
  /// server can take a moment to arrive.
  Future<void> _applyPlainAssRendering(String codec, int pick) async {
    if (!libassDraws(_settings)) return;
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    final lower = codec.toLowerCase();
    var plain = false;
    if (lower.contains('ass') || lower.contains('ssa')) {
      for (var attempt = 0; attempt < 10 && pick == _subtitlePick; attempt++) {
        try {
          final header = await getMpvProperty(platform, 'sub-ass-extradata');
          if (header.isNotEmpty) {
            plain = isPlainAssHeader(header);
            break;
          }
        } catch (_) {}
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    if (pick != _subtitlePick) return;
    _plainAss.value = plain;
    try {
      await setMpvProperty(platform, 'sub-visibility', plain ? 'no' : 'yes');
    } catch (e) {
      log('sub-visibility could not be set: $e');
    }
    if (plain) _log.info("Plain ASS track: drawn by the app in the subtitle settings' look");
  }

  /// What can be asked of a subtitle that is a picture: where it sits, and
  /// how hard its edges are.
  ///
  /// The rest of what the subtitle settings carry - the font, the size, the
  /// outline, the background - was drawn into the picture by whoever made the
  /// disc and cannot be reached from here.
  ///
  /// [SubtitleText] puts the app's own text a fraction of the frame up from
  /// the bottom, while mpv counts `sub-pos` down from the top with 100 at the
  /// bottom edge, so the same fraction lands both in the same place.
  Future<void> _applyPictureSubtitleLook({int? subPos}) async {
    if (libassDraws(_settings)) return;
    final platform = _player?.platform;
    if (platform is! mpv.NativePlayer) return;
    final position = subPos ?? SubtitlePositionCalculator.mpvSubtitlePosition(_subtitleSettings.verticalOffset);
    final blur = _lowResolutionSubtitleCodecs.contains(_pictureSubtitleCodec) ? _pictureSubtitleBlur : 0.0;
    if (position == _appliedSubtitlePosition && blur == _appliedSubtitleBlur) return;
    try {
      if (position != _appliedSubtitlePosition) {
        await setMpvProperty(platform, 'sub-pos', '$position');
        _appliedSubtitlePosition = position;
      }
      if (blur != _appliedSubtitleBlur) {
        await setMpvProperty(platform, 'sub-gauss', blur.toStringAsFixed(1));
        _appliedSubtitleBlur = blur;
      }
    } catch (e) {
      log('picture subtitle look could not be set: $e');
    }
  }

  /// The settings can be changed while a subtitle is on screen - the offset
  /// slider is dragged over the film it moves - so a picture one is redrawn
  /// as they arrive, the way the app redraws its own text.
  @override
  void applySubtitleSettings(SubtitleSettingsModel settings) {
    _subtitleSettings = settings;
    if (_pictureSubtitle) unawaited(_applyPictureSubtitleLook());
    unawaited(_applyTextSubtitleLook());
  }

  /// With libass on, mpv draws text subtitles itself and the app's look
  /// never reached them; it is handed over as mpv's own options (see
  /// [mpvTextSubtitleStyle]). A styled ASS track keeps its own look, as mpv
  /// leaves those alone.
  Future<void> _applyTextSubtitleLook([mpv.Player? target]) async {
    if (!libassDraws(_settings)) return;
    final platform = (target ?? _player)?.platform;
    if (platform is! mpv.NativePlayer) return;
    try {
      final style = mpvTextSubtitleStyle(_subtitleSettings, fontsDir: bundledSubtitleFontsDir());
      for (final MapEntry(:key, :value) in style.entries) {
        // Where the lines sit, with the controls taken into account, below.
        if (key == 'sub-pos') continue;
        await setMpvProperty(platform, key, value);
      }
    } catch (e) {
      log('subtitle look could not be handed to mpv: $e');
    }
    _appliedSubtitlePosition = null;
    await _applyTextSubtitlePosition(target);
  }

  /// The controls came up, went away or changed height: libass's bottom
  /// lines move above them and back, as the app's own text does. mpv knows
  /// nothing of the controls, and a line in the black bar under the picture
  /// sat under the seek bar while they were up. Called once each time the
  /// controls' reach changes (see [_VideoSubtitles]), never per frame.
  void _liftTextSubtitles(double controlsFraction) {
    if (controlsFraction == _controlsLift) return;
    _controlsLift = controlsFraction;
    unawaited(_applyTextSubtitlePosition());
  }

  /// `sub-pos` for libass: the position setting's, lifted over the controls
  /// while they are up ([SubtitlePositionCalculator.mpvLiftedPosition]). A
  /// picture track mpv draws with libass on (VobSub, DVB) is not lifted: mpv
  /// moves a picture by the whole shift wherever on the frame it sits.
  Future<void> _applyTextSubtitlePosition([mpv.Player? target]) async {
    if (!libassDraws(_settings)) return;
    final platform = (target ?? _player)?.platform;
    if (platform is! mpv.NativePlayer) return;
    final rest = SubtitlePositionCalculator.mpvSubtitlePosition(_subtitleSettings.verticalOffset);
    final position = isBitmapSubtitleCodec(_currentSubtitleCodec)
        ? rest
        : SubtitlePositionCalculator.mpvLiftedPosition(rest, _controlsLift);
    if (position == _appliedSubtitlePosition) return;
    try {
      await setMpvProperty(platform, 'sub-pos', '$position');
      _appliedSubtitlePosition = position;
    } catch (e) {
      log('subtitle position could not be handed to mpv: $e');
    }
  }

  @override
  Future<void> addToPlaylist(String url) async => _player?.add(mpv.Media(url));

  @override
  Future<void> removeFromPlaylist(int index) async => _player?.remove(index);

  @override
  Future<void> playerNext() async => _player?.next();

  @override
  Future<void> playerPrevious() async => _player?.previous();

  @override
  Stream<int> get playlistIndexStream => _player?.stream.playlist.map((p) => p.index) ?? const Stream<int>.empty();

  @override
  Future<void> stop() async {
    unawaited(releaseAudioSession(_audioSession));
    _brokenOff = false;
    _deadStreamWatch?.cancel();
    _stopGuardingUpscaling();
    _seekStallPoll?.cancel();
    await dropPreopenedNext();
    // The screen keeps the film's rate for what plays next: the player
    // session gives it back (see releaseScreenRate).
    _openTiming.cancel();
    if (_layer != null) VideoSurface.expectedVideoSize = null;
    await _layer?.detach();
    _hdr.stop();
    final player = _player;
    if (player == null) return;
    try {
      await player.stop();
    } catch (_) {
      // Disposed while it stopped. The dispose stops it too; its "Player is
      // disposing" was only an error in the log.
      if (identical(_player, player)) rethrow;
    }
  }

  @override
  Future<Uint8List?> takeScreenshot() async {
    return _player?.screenshot(format: "image/png", includeLibassSubtitles: true);
  }

  @override
  Future<Uint8List?> takeScreenshotWithoutSubtitles() async => _player?.screenshot(format: "image/png");

  @override
  Widget? videoWidget(
    Key key,
    BoxFit fit, {
    FilterQuality filterQuality = FilterQuality.low,
  }) {
    if (_plan.layer) return VideoHole(key: key, videoSize: _videoSize, fit: fit);
    return _textureVideo(fit, filterQuality, key: key);
  }

  Widget? _textureVideo(BoxFit fit, FilterQuality filterQuality, {Key? key}) => _controller == null
      ? null
      : Video(
          key: key,
          controller: _controller!,
          wakelock: false,
          // What a video does when the app leaves the screen is decided
          // in MediaControlsWrapper. Left on, this paused the player
          // underneath everything that keeps track of it.
          pauseUponEnteringBackgroundMode: false,
          fill: Colors.transparent,
          fit: fit,
          filterQuality: filterQuality,
          subtitleViewConfiguration: const SubtitleViewConfiguration(visible: false),
          controls: NoVideoControls,
        );

  @override
  Widget? subtitles(
    bool showOverlay, {
    GlobalKey? controlsKey,
  }) =>
      _player != null && (_controller != null || _plan.layer)
          ? _VideoSubtitles(
              player: _player!,
              showOverlay: showOverlay,
              controlsKey: controlsKey,
              currentSubtitleCodec: _currentSubtitleCodec,
              plainAss: _plainAss,
              browserLines: kIsWeb ? _browserSubtitles : null,
              // Only the player's own controls lift the lines: a floating
              // window's copy has none, and would put them back down.
              onControlsLift: controlsKey == null ? null : _liftTextSubtitles,
            )
          : null;

  @override
  Future<void> setVolume(double volume) async {
    // A volume set in the middle of a pause's fade ends the fade, and the
    // pause was the last thing the fade did: it never reached the player,
    // which played on at full volume while everything above it said paused.
    // On a phone every change of the system volume lands here - the volume
    // keys, and the hand-over when Bluetooth headphones drop away.
    final fadingOut = (_fadeTimer?.isActive ?? false) && _musicPaused;
    _fadeTimer?.cancel();
    _preferredVolume = volume.clamp(0.0, VideoPlayerSettingsModel.boostedVolumeMax);
    if (fadingOut) await _player?.pause();
    final passthroughChanged = _passthroughVolume.set(_preferredVolume);
    await _player?.setVolume(_preferredVolume);
    if (passthroughChanged) await _passthroughForVolume();
  }

  @override
  Future<void> loop(bool loop) async {
    // mpv's own loop-file: the listener that played again on completion
    // was cancelled but never cleared, so repeat could not come back on.
    _loopFile = loop;
    await _player?.setPlaylistMode(loop ? mpv.PlaylistMode.single : mpv.PlaylistMode.none);
  }
}

class _VideoSubtitles extends ConsumerStatefulWidget {
  final mpv.Player player;
  final bool showOverlay;
  final GlobalKey? controlsKey;
  final String currentSubtitleCodec;

  /// With libass on, whether the current ASS track is drawn here anyway.
  final ValueListenable<bool>? plainAss;

  /// Told how far up the controls reach, as a share of the subtitle area's
  /// height (0 while they are away), each time that changes: for libass,
  /// which draws inside mpv and cannot be moved from here.
  final ValueChanged<double>? onControlsLift;

  /// Where the lines come from in a browser, in place of the player's own
  /// (see [BrowserSubtitles]).
  final BrowserSubtitles? browserLines;

  const _VideoSubtitles({
    required this.player,
    this.showOverlay = false,
    this.controlsKey,
    this.currentSubtitleCodec = '',
    this.plainAss,
    this.onControlsLift,
    this.browserLines,
  });

  @override
  _VideoSubtitlesState createState() => _VideoSubtitlesState();
}

class _VideoSubtitlesState extends ConsumerState<_VideoSubtitles> {
  late List<String> subtitle;
  String _cachedSubtitleText = '';
  List<String>? _lastSubtitleList;
  StreamSubscription<List<String>>? subscription;

  double? _cachedMenuHeight;

  /// The share last handed to [_VideoSubtitles.onControlsLift].
  double _sentLift = 0;

  @override
  void initState() {
    super.initState();
    widget.plainAss?.addListener(_onPlainAss);
    subtitle = widget.browserLines?.current ?? widget.player.state.subtitle;
    subscription = (widget.browserLines?.stream ?? widget.player.stream.subtitle).listen((value) {
      // Only a change of text rebuilds the line: the stream can say the same
      // lines again.
      if (mounted && !const ListEquality<String>().equals(value, subtitle)) {
        setState(() {
          subtitle = value;
          _lastSubtitleList = null;
        });
      }
    });
  }

  void _onPlainAss() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _VideoSubtitles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plainAss != widget.plainAss) {
      oldWidget.plainAss?.removeListener(_onPlainAss);
      widget.plainAss?.addListener(_onPlainAss);
    }
  }

  @override
  void dispose() {
    widget.plainAss?.removeListener(_onPlainAss);
    subscription?.cancel();
    // Gone with the controls' screen: nothing is left to lift the lines for.
    if (_sentLift != 0) widget.onControlsLift?.call(0);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _measureMenuHeight();

    final settings = ref.watch(subtitleSettingsProvider);
    final padding = MediaQuery.paddingOf(context);

    if (!const ListEquality().equals(subtitle, _lastSubtitleList)) {
      _lastSubtitleList = List<String>.from(subtitle);
      _cachedSubtitleText = subtitle.where((line) => line.trim().isNotEmpty).map((line) => line.trim()).join('\n');
    }

    final text = _cachedSubtitleText;

    // A plain ASS track is drawn here even with libass on, as with it off.
    final bool isLibassEnabled = (widget.player.platform?.configuration.libass ?? false) &&
        !(widget.plainAss?.value ?? false);

    // A picture subtitle is drawn by mpv rather than here, at the position
    // setting (see [LibMPV.applySubtitleSettings]), and it stays there while
    // the controls are up. mpv moves a picture by the whole shift wherever on
    // the frame it sits, and where it sits cannot be read back - lifted for
    // the controls, it jumped far higher than they reached.
    if (!isLibassEnabled && isBitmapSubtitleCodec(widget.currentSubtitleCodec)) {
      return const SizedBox.expand();
    }

    if (isLibassEnabled) {
      // On desktop (Linux/Windows/macOS), mpv burns ALL subtitle formats into the video when libass is enabled.
      // On mobile (Android/iOS), only ASS/SSA subs are burned in by libass; other formats need the Flutter overlay.
      final bool isDesktop = defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS;
      if (isDesktop) {
        return const SizedBox.expand();
      }
      final currentSubCodec = widget.currentSubtitleCodec.toLowerCase();
      final bool isAssSubtitle = currentSubCodec.contains('ass') || currentSubCodec.contains('ssa');
      if (isAssSubtitle || text.isEmpty) {
        return const SizedBox.expand();
      }
    } else if (text.isEmpty) {
      // The whole area even with no line on: the controls are measured
      // against its bottom, and an empty box in its corner measured them as
      // nothing - each next line came in low and jumped up over them.
      return const SizedBox.expand();
    }

    return SubtitleText(
      subModel: settings,
      padding: padding,
      offset: settings.verticalOffset,
      controlsHeight: _controlsHeight(context),
      text: text,
    );
  }

  /// How tall the controls stand while they are up, 0 while away. Before
  /// they were first measured, a sixth of the screen is assumed.
  double _controlsHeight(BuildContext context) {
    if (!widget.showOverlay) return 0;
    return _cachedMenuHeight ?? MediaQuery.sizeOf(context).height * 0.15;
  }

  void _measureMenuHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.controlsKey == null) return;

      final newHeight = SubtitlePositionCalculator.controlsReach(context, widget.controlsKey);

      if (newHeight != _cachedMenuHeight && newHeight != null) {
        setState(() {
          _cachedMenuHeight = newHeight;
        });
      }
      _reportLift();
    });
  }

  /// Hands libass how far up the controls reach, when that has changed by a
  /// whole percent of the area - all mpv's position takes - so a new line or
  /// a reach that moves by a pixel sends nothing.
  void _reportLift() {
    final report = widget.onControlsLift;
    if (report == null) return;
    final area = context.findRenderObject();
    if (area is! RenderBox || !area.hasSize || area.size.height <= 0) return;
    final controls = _controlsHeight(context);
    final lift = controls <= 0 ? 0.0 : (controls + SubtitlePositionCalculator.controlsGap) / area.size.height;
    if ((lift * 100).ceil() == (_sentLift * 100).ceil()) return;
    _sentLift = lift;
    report(lift);
  }
}

/// media_kit's video output on Windows, as [PlayerHdr] drives it (methods of
/// Chudder's media_kit fork): an scRGB texture for the window's HDR swap
/// chain, brightened by its own encode pass and mpv's target-peak.
class _MpvHdrOutput extends HdrVideoOutput {
  _MpvHdrOutput(this._platform);

  final dynamic _platform;

  @override
  Future<bool> setHdr(bool enabled) async => await _platform.setHdr(enabled) as bool;

  @override
  Future<void> setHdrPaperWhite(double nits) async => await _platform.setHdrPaperWhite(nits);
}

/// [map] as mpv's properties. mpv times a subtitle as `video = file *
/// sub-speed + sub-delay` (sub/dec_sub.c, pts_from_subtitle, mpv 0.42) - the
/// map's own shape, so its scale and offset go in as they are.
Map<String, String> mpvSubtitleTimingProperties(SubtitleTimeMap map) => {
  'sub-speed': map.scale.toStringAsFixed(9),
  'sub-delay': (map.offset.inMicroseconds / 1e6).toStringAsFixed(3),
};
