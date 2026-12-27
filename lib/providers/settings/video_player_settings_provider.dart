import 'dart:developer';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:volume_controller/volume_controller.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/models/playback/picture_size.dart';
import 'package:chudder/providers/picture_size_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/remote_device.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart' show mpvDrawsOnGpu;
import 'package:chudder/wrappers/players/mpv_renderer.dart';
import 'package:chudder/wrappers/players/mpv_scaling.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/upscaling_guard.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';
import 'package:chudder/wrappers/players/video_surface.dart';

final videoPlayerSettingsProvider =
    StateNotifierProvider<VideoPlayerSettingsProviderNotifier, VideoPlayerSettingsModel>((ref) {
  return VideoPlayerSettingsProviderNotifier(ref);
});

final playbackRateProvider = StateProvider<double>((ref) => 1.0);

/// Where mpv's picture goes on this device with the settings as they are.
final videoOutputPlanProvider = FutureProvider<VideoOutputPlan>((ref) async {
  final (hardwareAccel, renderer) = ref.watch(
    videoPlayerSettingsProvider.select((value) => (value.hardwareAccel, value.mpvRenderer)),
  );
  VideoSurface.gaveUp.addListener(ref.invalidateSelf);
  ref.onDispose(() => VideoSurface.gaveUp.removeListener(ref.invalidateSelf));
  return VideoOutputPlan.here(
    hardwareAccel: hardwareAccel,
    layerActive: await VideoSurface.active(),
    layerFollowsMoves: await VideoSurface.followsMoves(),
    renderer: renderer,
  );
});

/// [mpvDrawsOnGpu] with the settings as they are and the renderer mpv came up
/// with last.
final mpvDrawsOnGpuProvider = Provider<bool>((ref) {
  mpvRendererInUse.addListener(ref.invalidateSelf);
  ref.onDispose(() => mpvRendererInUse.removeListener(ref.invalidateSelf));
  return ref.watch(videoPlayerSettingsProvider.select(mpvDrawsOnGpu));
});

/// Whether the app can show HDR video here at all ([DisplayHdr.supported]),
/// drawn the way it is now: the HDR setting is only offered where it does
/// something.
final hdrSupportedProvider = FutureProvider<bool>((ref) async {
  final route = await ref.watch(videoOutputPlanProvider.selectAsync((plan) => plan.hdr));
  return route != HdrRoute.none && await DisplayHdr.supported();
});

/// What the film playing is upscaled as (see [UpscalingSubject]): set anew
/// for each item the player opens.
final upscalingSubjectProvider = StateProvider<UpscalingSubject>((ref) => const UpscalingSubject());

class VideoPlayerSettingsProviderNotifier extends StateNotifier<VideoPlayerSettingsModel> {
  VideoPlayerSettingsProviderNotifier(this.ref) : super(_sanitizeCrossfade(VideoPlayerSettingsModel())) {
    // Lean-back mode can come or go later than this: ticked by hand, or put
    // on once the first screen is up.
    ref.listen(argumentsStateProvider.select((value) => value.leanBackMode), (_, _) => _initVolumeSync());
    _initVolumeSync();
  }

  final Ref ref;

  /// Whether the volume control is the device's own volume: on a phone or a
  /// tablet. A television's is not to be had - a box on HDMI is a full-volume
  /// device, Android holds it at the top and the TV's remote sets the
  /// loudness - so every step down was put straight back, and the control
  /// went no further than between 95 and 100. There the player's own volume
  /// moves instead.
  bool get usesSystemVolume =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS) && !ref.read(argumentsStateProvider).leanBackMode;

  /// Whether the system's volume is listened to. It goes on where lean-back
  /// mode came later, so it is not asked of [usesSystemVolume] again.
  bool _hearsSystemVolume = false;

  void _initVolumeSync() async {
    VideoPlayerSettingsModel.systemVolumeIsTheKnob = usesSystemVolume;
    // Initialize volume from system volume on mobile/supported platforms
    if (usesSystemVolume) {
      VolumeController.instance.showSystemUI = false;
      final initialVolume = await VolumeController.instance.getVolume();
      if (!mounted) return;
      if (usesSystemVolume) state = state.copyWith(internalVolume: initialVolume * 100);

      _hearsSystemVolume = true;
      VolumeController.instance.addListener((volume) {
        if (!usesSystemVolume) return;
        // While casting, volume is driven straight to the remote device by the
        // in-app slider; the phone's (quantized) system volume is independent,
        // so ignore it or it fights the slider (#8 — jumps between a few levels).
        if (ref.read(videoPlayerProvider).isCasting) return;
        // The system's volume changed: take it over, and leave it at that.
        // This used to go through _setVolume, which writes the value back to
        // the system - and the system reports every write here in turn. A
        // swipe sends a run of values, their reports come back behind the
        // newer ones, each was written back as though it were news, and the
        // volume went on hopping between a few levels with nobody touching it.
        final newVolume = volume * 100;
        // Boosted past 100 from Chudder's slider, the system sits at its top
        // and reports just that: the boost stays. A key that turns the
        // system down ends it, and the player goes back to plain full.
        if (state.internalVolume > 100 && newVolume >= 99.9) return;
        if ((state.internalVolume - newVolume).abs() > 0.1) {
          if (state.internalVolume > 100) ref.read(videoPlayerProvider).setVolume(100);
          state = state.copyWith(internalVolume: newVolume);
        }
      });
    }
  }

  @override
  void dispose() {
    if (_hearsSystemVolume) VolumeController.instance.removeListener();
    super.dispose();
  }

  @override
  set state(VideoPlayerSettingsModel value) {
    value = _sanitizeCrossfade(value);
    final oldState = super.state;
    super.state = value;
    // Closed during a cast, the app comes back with its own volume, not the
    // television's.
    ref.read(sharedUtilityProvider).videoPlayerSettings =
        _own == null ? value : value.copyWith(internalVolume: _own!.volume);
    DisplayHdr.paperWhiteNits.value = value.hdrBrightness.paperWhiteNits;
    DisplayHdr.enabled.value = value.hdrVideo;
    // Setting the player up anew stops what plays, minimised or a cast
    // included: that waits for the next time it is opened, which sets it up
    // by the settings of then (see [LibMPV.init]).
    if (!oldState.playerSame(value) && ref.read(playBackModel) == null) {
      ref.read(videoPlayerProvider.notifier).init();
    }
  }

  /// Picked in the menu: also over a pinch of the film playing.
  void setPictureSize(PictureSize value) {
    ref.read(pictureFilledProvider.notifier).clear();
    state = state.copyWith(pictureSize: value);
  }

  void setCameraArea(bool value) => state = state.copyWith(cameraArea: value);

  void setHardwareAccel(bool? value) => state = state.copyWith(hardwareAccel: value ?? true);
  void setAllowSoftwareDecoding(bool value) => state = state.copyWith(allowSoftwareDecoding: value);
  void setUseLibass(bool? value) => state = state.copyWith(useLibass: value ?? false);
  void setSubtitleDelayStep(int milliseconds) => state = state.copyWith(subtitleDelayStepMs: milliseconds);
  void setMediaTunneling(bool? value) => state = state.copyWith(enableTunneling: value ?? false);
  void setBufferSize(int value) => state = state.copyWith(bufferSize: value);
  /// Once the player is opened again: the renderer is fixed when mpv's context is made.
  void setCompatibilityRenderer(bool value) => state = state.copyWith(compatibilityRenderer: value);
  void setScreensaver(Screensaver? value) => state = state.copyWith(screensaver: value ?? Screensaver.black);
  void setMinimizedVideoAsWindow(bool? value) => state = state.copyWith(minimizedVideoAsWindow: value ?? true);

  void setMatchRefreshRate(bool value) => state = state.copyWith(matchRefreshRate: value);

  void setAllowRemoteControl(bool value) => state = state.copyWith(allowRemoteControl: value);

  void setAudioPassthrough(bool value) => state = state.copyWith(audioPassthrough: value);

  void togglePassthroughFormat(String format) {
    final formats = [...state.passthroughFormats];
    formats.contains(format) ? formats.remove(format) : formats.add(format);
    state = state.copyWith(passthroughFormats: formats);
  }

  /// Who sets the volume of passed-through sound, on the playing film at once.
  void setSurroundVolume(SurroundVolume value) {
    state = state.copyWith(surroundVolume: value);
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  /// Where the volume tops out right now: the limit set, but only while mpv
  /// is the player - the native player and a cast device stop at 100. Every slider, wheel,
  /// key and unmute goes through this.
  double get maxVolume {
    final player = ref.read(videoPlayerProvider);
    return state.maxVolumeFor(casting: player.isCasting, backend: player.backend);
  }

  void setVolume(double value) {
    _setVolume(value.clamp(0.0, maxVolume).toDouble());
  }

  /// Lowering the limit brings a volume above it down to it.
  void setVolumeLimit(double value) {
    state = state.copyWith(volumeLimit: value);
    if (state.internalVolume > maxVolume) _setVolume(maxVolume);
  }

  /// Volume to come back to when unmuting; kept here so every mute button in
  /// the app shares one memory of it.
  double? _volumeBeforeMute;

  /// Mutes, or restores the volume the user last had. Always go through this
  /// (or [setVolume]) rather than calling `player.setVolume` directly —
  /// writing straight to the player leaves [VideoPlayerSettingsModel.volume]
  /// stale, so the mute buttons watching it never redraw.
  ///
  /// Reads [VideoPlayerSettingsModel.internalVolume], the volume as the user
  /// knows it: the system's on a phone, the cast device's while casting.
  /// `volume` is the player's own, which on a phone is always 100 - read
  /// from that, the button muted and could never unmute.
  void toggleMute() {
    if (!ref.read(videoPlayerProvider).volumeCanBeSet) return;
    final current = state.internalVolume;
    if (current > 0) {
      _volumeBeforeMute = current;
      setVolume(0);
    } else {
      setVolume(_volumeBeforeMute ?? _unmuteFallback);
    }
  }

  /// Where an unmute goes when nothing is remembered (the television was
  /// already silent when the cast began): a level to talk over, not the
  /// device's full volume.
  double get _unmuteFallback {
    final device = !kIsWeb && (Platform.isAndroid || Platform.isIOS) || ref.read(videoPlayerProvider).isCasting;
    return device ? 30 : 100;
  }

  /// The volume was changed somewhere else - the cast device reports its
  /// own, a volume key moved it - and is only taken note of, not sent on.
  void noteVolume(double value) {
    if ((state.internalVolume - value).abs() > 0.1) state = state.copyWith(internalVolume: value);
  }

  /// This device's own volume while a cast shows the television's.
  ({double volume, double? beforeMute})? _own;

  /// A cast begins: [noteOwnVolume] puts back what is here now. Going from one
  /// device to the next, that is still what was here before the first.
  void keepOwnVolume() {
    _own ??= (volume: state.internalVolume, beforeMute: _volumeBeforeMute);
    _volumeBeforeMute = null;
  }

  /// After a cast: the volume shown is this device's own again. On a phone
  /// that is the system's, elsewhere what the player here was left at.
  Future<void> noteOwnVolume() async {
    final own = _own;
    _own = null;
    if (own == null) return;
    _volumeBeforeMute = own.beforeMute;
    if (!usesSystemVolume) return noteVolume(own.volume);
    try {
      noteVolume(await VolumeController.instance.getVolume() * 100);
    } catch (_) {}
  }

  /// The volume [i] up or down, from the volume as the person knows it (see
  /// [toggleMute]): a phone's `volume` is always 100, and every step down
  /// landed on 95. Every key and wheel comes here. A device that only takes
  /// "up" and "down" gets one of those.
  void steppedVolume(int i) {
    final player = ref.read(videoPlayerProvider);
    if (player.volumeControl == RemoteVolumeControl.steps) {
      player.stepVolume(up: i > 0);
      return;
    }
    final value = (state.internalVolume + i).clamp(0, maxVolume).toDouble();
    _setVolume(value);
  }

  void _setVolume(double value) {
    final player = ref.read(videoPlayerProvider);
    // A cast device whose volume is fixed, or surround sound that goes out
    // as it is: no key, wheel or mute moves a number that changes nothing.
    if (!player.volumeCanBeSet) return;
    state = state.copyWith(internalVolume: value);
    // While casting, volume goes to the remote device only — don't also move
    // the phone's system volume (it's quantized and reports back, making the
    // slider jump between a few levels — #8).
    if (!player.isCasting && usesSystemVolume) {
      // Local playback and system volume both drove loudness before, so the
      // slider and the phone's hardware buttons visibly fought each other.
      // The player now stays at full volume and the OS is the only knob.
      // Past 100 - only Chudder's slider goes there - the system is at its
      // top and the player amplifies the rest.
      player.setVolume(value > 100 ? value : 100);
      VolumeController.instance.showSystemUI = false;
      VolumeController.instance.setVolume(value.clamp(0, 100) / 100);
      log("Setting system volume to $value");
    } else {
      player.setVolume(value);
    }
  }

  void steppedSpeed(double i) {
    // A television that knows no speed: the number would be all that changed.
    if (!ref.read(videoPlayerProvider).playbackRateSupported) return;
    var value = double.parse(
      ((ref.read(playbackRateProvider) + i).clamp(0.25, 3)).toStringAsFixed(2),
    );

    if ((value - 1.0).abs() <= 0.06) {
      value = 1.0;
    }

    setSpeed(value);
  }

  /// The speed as the person picks it, shown as well as played.
  void setSpeed(double value) {
    ref.read(playbackRateProvider.notifier).state = value;
    ref.read(videoPlayerProvider).setSpeed(value);
  }

  void toggleOrientation(Set<DeviceOrientation>? orientation) =>
      state = state.copyWith(allowedOrientations: orientation);

  void setShortcuts(MapEntry<VideoHotKeys, KeyCombination> newEntry) {
    state = state.copyWith(hotKeys: state.hotKeys.setOrRemove(newEntry, state.defaultShortCuts));
  }

  void nextChapter() {
    final chapters = ref.read(playBackModel)?.chapters ?? [];
    final currentPosition = ref.read(videoPlayerProvider.select((value) => value.lastState?.position));

    if (chapters.isNotEmpty && currentPosition != null) {
      final currentChapter = chapters.lastWhereOrNull((element) => element.startPosition <= currentPosition);

      if (currentChapter != null) {
        final nextChapterIndex = chapters.indexOf(currentChapter) + 1;
        if (nextChapterIndex < chapters.length) {
          ref.read(videoPlayerProvider).seek(chapters[nextChapterIndex].startPosition);
        }
      }
    }
  }

  void prevChapter() {
    final chapters = ref.read(playBackModel)?.chapters ?? [];
    final currentPosition = ref.read(videoPlayerProvider.select((value) => value.lastState?.position));

    if (chapters.isNotEmpty && currentPosition != null) {
      final currentChapter = chapters.lastWhereOrNull((element) => element.startPosition <= currentPosition);

      if (currentChapter != null) {
        final prevChapterIndex = chapters.indexOf(currentChapter) - 1;
        if (prevChapterIndex >= 0) {
          ref.read(videoPlayerProvider).seek(chapters[prevChapterIndex].startPosition);
        } else {
          ref.read(videoPlayerProvider).seek(currentChapter.startPosition);
        }
      }
    }
  }

  void setEnableSpeedBoost(bool value) => state = state.copyWith(enableSpeedBoost: value);

  void setSpeedBoostRate(double value) {
    final clampedValue = value.clamp(0.25, 3.0);
    state = state.copyWith(speedBoostRate: clampedValue);
  }

  void setEnableDoubleTapSeek(bool value) => state = state.copyWith(enableDoubleTapSeek: value);


  void setEnableEdgeGestures(bool value) => state = state.copyWith(enableEdgeGestures: value);


  void setEnablePictureInPicture(bool value) => state = state.copyWith(enablePictureInPicture: value);

  void setPlayVideoInBackground(bool value) => state = state.copyWith(playVideoInBackground: value);

  /// ReplayGain and its level, on the song playing at once.
  void setEnableReplayGain(bool value) {
    state = state.copyWith(enableReplayGain: value);
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  void setEnablePlayPauseFade(bool value) => state = state.copyWith(enablePlayPauseFade: value);

  void setReplayGainVolumeLevel(ReplayGainVolumeLevel value) {
    state = state.copyWith(replayGainVolumeLevel: value);
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  void setEnableCrossfade(bool value) {
    state = state.copyWith(enableCrossfade: value && state.canUseCrossfade);
  }

  void setCrossfadeDurationMs(int value) => state = state.copyWith(crossfadeDurationMs: value);

  static VideoPlayerSettingsModel _sanitizeCrossfade(VideoPlayerSettingsModel value) {
    if (!value.canUseCrossfade && value.enableCrossfade) {
      return value.copyWith(enableCrossfade: false);
    }
    return value;
  }

  void setAmbientBlur(bool value) => state = state.copyWith(ambientBlur: value);

  void setHdrBrightness(HdrBrightness value) => state = state.copyWith(hdrBrightness: value);

  /// HDR films in HDR or tone-mapped to SDR; the playing film follows at once.
  void setHdrVideo(bool value) => state = state.copyWith(hdrVideo: value);

  void setAdaptiveQuality(bool value) => state = state.copyWith(adaptiveQuality: value);

  void setDebanding(bool value) {
    state = state.copyWith(debanding: value);
    ref.read(videoPlayerProvider).setDebanding(value);
  }

  /// Upscaling quality, on the playing film at once, also when it was stepped
  /// down for it.
  void setUpscaling(VideoUpscaling value) {
    state = state.copyWith(upscaling: value);
    upscalingHeldAt.value = null;
    ref.read(videoPlayerProvider).applyUpscaling();
  }

  /// Film or animation for [VideoUpscaling.best], for the film playing only:
  /// the next item goes by its own genres again.
  void setUpscalingContent(UpscalingContent value) {
    final subject = ref.read(upscalingSubjectProvider.notifier);
    subject.state = subject.state.copyWith(choice: value);
    ref.read(videoPlayerProvider).applyUpscaling();
  }

  /// Night mode ("reduce loud sounds"), on the playing film at once.
  void setNightMode(bool value) {
    state = state.copyWith(nightMode: value);
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  /// Dialogue boost, on the playing film at once.
  void setDialogueBoost(DialogueBoost value) {
    state = state.copyWith(dialogueBoost: value);
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  /// The sound [ms] later (earlier when negative) on [output], kept for it;
  /// on the playing film at once when that is where it plays.
  void setAudioDelay(String output, int ms) {
    state = state.copyWith(audioDelays: withAudioDelay(state.audioDelays, output, ms));
    ref.read(videoPlayerProvider).applySoundSettings(state);
  }

  /// Films at the loudness the server measured, from the next film on.
  void setMatchFilmLoudness(bool value) => state = state.copyWith(matchFilmLoudness: value);

  /// The sound device by mpv's [name], "automatic" for none; the playing
  /// film moves to it at once.
  void setAudioOutput(String? name) {
    final chosen = name == automaticAudioOutput ? null : name;
    state = state.copyWith(audioDevice: chosen);
    ref.read(videoPlayerProvider).setAudioOutput(chosen);
  }

  void setRecommendNextItem(bool value) => state = state.copyWith(recommendNextItem: value);
  void setStillWatchingPrompt(bool value) => state = state.copyWith(stillWatchingPrompt: value);
  void setStillWatchingEpisodes(int value) => state = state.copyWith(stillWatchingEpisodes: value);
}
