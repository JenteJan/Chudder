import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_quality.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/local_network_permission.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';

final _log = Logger('AdaptiveQuality');

/// Adaptive quality for whatever plays: started with the player, it samples
/// mpv once a second while a server stream plays and carries out what
/// [AdaptiveQualityJudge] decides.
final adaptiveQualityProvider = Provider<AdaptiveQualityRunner>((ref) {
  final runner = AdaptiveQualityRunner(ref);
  ref.listen(playBackModel, (previous, next) => runner._onModel(next), fireImmediately: true);
  ref.listen(connectivityStatusProvider, (previous, next) => runner._onNetwork());
  ref.onDispose(runner.dispose);
  return runner;
});

typedef NetworkSampler = Future<NetworkSample?> Function(DateTime at);

/// Where the samples come from: mpv playing here. Null-answering while
/// casting or on another player, which adaptive quality leaves alone.
final networkSamplerProvider = Provider<NetworkSampler>(
  (ref) => (at) async {
    final player = ref.read(videoPlayerProvider);
    if (player.isCasting) return null;
    return player.libMpv?.networkSample(at);
  },
);

/// The quality [model] plays at now: the picked row, or the original.
Bitrate selectedQuality(PlaybackModel model) => model.bitRateOptions.included.firstOrNull ?? Bitrate.original;

class AdaptiveQualityRunner {
  AdaptiveQualityRunner(this.ref);

  final Ref ref;

  static const _every = Duration(seconds: 1);

  Timer? _timer;
  AdaptiveQualityJudge? _judge;
  String? _itemId;

  /// Whether the server is on this network, once known for the item. Until
  /// then a direct play counts as local: left alone.
  bool? _onLocalNetwork;

  /// A sample or a switch is under way.
  bool _busy = false;

  FladderSnackHandle? _notice;

  void _onModel(PlaybackModel? model) {
    // Music, a download, a channel: nothing to step.
    final streamed = (model is DirectPlaybackModel || model is TranscodePlaybackModel) && !model!.isAudioPlayback;
    if (!streamed) {
      _stop();
      return;
    }
    if (model.item.id != _itemId) {
      _itemId = model.item.id;
      _judge = null;
      _onLocalNetwork = null;
      _closeNotice();
      unawaited(_placeServer(model.item.id));
    }
    _timer ??= Timer.periodic(_every, (_) => _tick());
  }

  /// The network changed under the film: where the server is, again.
  void _onNetwork() {
    final itemId = _itemId;
    if (itemId != null) unawaited(_placeServer(itemId));
  }

  Future<void> _placeServer(String itemId) async {
    final home = ref.read(connectivityStatusProvider).homeInternet;
    final local = home && await LocalNetworkPermission.isLocalUrl(ref.read(serverUrlProvider));
    if (_itemId == itemId) _onLocalNetwork = local;
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _judge = null;
    _itemId = null;
    _closeNotice();
  }

  void dispose() => _stop();

  /// The judge for [model], when adaptive quality applies to it at all: a
  /// server stream, not music, played here by mpv, with the setting on.
  AdaptiveQualityJudge? _judgeFor(PlaybackModel model, DateTime now) {
    if (!ref.read(videoPlayerSettingsProvider).adaptiveQuality) return null;

    final kind = adaptiveKindOf(transcoded: model is TranscodePlaybackModel, onLocalNetwork: _onLocalNetwork ?? true);
    final selected = selectedQuality(model);
    final judge = _judge ??= AdaptiveQualityJudge(
      kind: kind,
      userChoice: selected,
      rungs: model.bitRateOptions.keys.toList(),
      sourceBitrate: _sourceBitrate(model),
      startedAt: now,
    );
    judge.kind = kind;
    judge.inGroup = ref.read(isSyncPlayActiveProvider);
    // A quality the judge did not ask for is the viewer's own pick.
    if (selected != judge.current) {
      _log.info('quality picked by hand: ${selected.name}');
      judge.userPicked(selected, now);
      _closeNotice();
    }
    return judge;
  }

  int? _sourceBitrate(PlaybackModel model) {
    final sourceId = model.mediaStreams?.currentVersionStream?.id;
    final sources = model.playbackInfo?.mediaSources ?? const [];
    final source = sources.where((source) => source.id == sourceId).firstOrNull ?? sources.firstOrNull;
    final bitrate = source?.bitrate ?? model.mediaStreams?.videoStreams.firstOrNull?.bitRate;
    return bitrate == null || bitrate <= 0 ? null : bitrate;
  }

  Future<void> _tick() async {
    if (_busy) return;
    final model = ref.read(playBackModel);
    if (model == null) return;
    final now = clock.now();
    final judge = _judgeFor(model, now);
    if (judge == null || judge.kind == AdaptiveStreamKind.directLocal) return;

    _busy = true;
    try {
      final sample = await ref.read(networkSamplerProvider)(now);
      if (sample == null || ref.read(playBackModel)?.item.id != model.item.id) return;
      final step = judge.observe(sample);
      if (step == null) return;
      _log.info(
        '$step (was ${judge.current.name}, ${judge.kind.name}, '
        '${(sample.bitsPerSecond / 1e6).toStringAsFixed(1)} Mbit/s in, ${sample.cachedAhead.inSeconds}s ahead)',
      );
      switch (step) {
        case GroupHint():
          _show((localized) => localized.adaptiveQualityGroupHint);
        case StepDown(:final to):
          await _switch(judge, to);
          _showLowered(judge);
        case StepUp(:final to):
          await _switch(judge, to);
          if (!judge.steppedDown) _closeNotice();
      }
    } catch (error) {
      _log.warning('adaptive quality: $error');
    } finally {
      _busy = false;
    }
  }

  Future<void> _switch(AdaptiveQualityJudge judge, Bitrate to) async {
    // Noted first: the model changes under the next tick before the reload
    // is done, and must not read as the viewer's pick.
    judge.switched(to, clock.now());
    await ref.read(playbackModelHelper).switchQuality(to);
  }

  /// Back to the viewer's own quality, and kept there for this item.
  Future<void> restore() async {
    final judge = _judge;
    if (judge == null || !judge.steppedDown) return;
    _closeNotice();
    judge.pin();
    _busy = true;
    try {
      await _switch(judge, judge.userChoice);
    } finally {
      _busy = false;
    }
  }

  void _show(String Function(AppLocalizations localized) message) {
    final context = getNavigatorKey(ref)?.currentContext;
    if (context == null || !context.mounted) return;
    _closeNotice();
    FladderSnack.show(message(context.localized), duration: const Duration(seconds: 8), showCloseButton: true);
  }

  void _showLowered(AdaptiveQualityJudge judge) {
    final context = getNavigatorKey(ref)?.currentContext;
    if (context == null || !context.mounted) return;
    final localized = context.localized;
    // A remote cannot reach the notice's button: the way back is the
    // Quality row in the player's options, and the notice says so.
    final remote = AdaptiveLayout.maybeOf(context)?.data.inputDevice == InputDevice.dPad;
    final toast = _notice;
    if (toast != null && toast.isOpen) return;
    _notice = FladderSnack.showLive(
      remote ? localized.adaptiveQualityLoweredRemote : localized.adaptiveQualityLowered,
      actionLabel: remote ? null : localized.adaptiveQualityRestore,
      onActionPressed: remote ? null : () => unawaited(restore()),
    );
    // Says its piece, then goes; the button stays as long as it does.
    final shown = _notice;
    Timer(const Duration(seconds: 12), () {
      if (identical(_notice, shown)) _closeNotice();
    });
  }

  void _closeNotice() {
    final toast = _notice;
    _notice = null;
    if (toast != null && toast.isOpen) toast.close();
  }
}
