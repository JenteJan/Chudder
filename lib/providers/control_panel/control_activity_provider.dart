import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/image_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/util/watched_poll.dart';

part 'control_activity_provider.freezed.dart';
part 'control_activity_provider.g.dart';

@riverpod
class ControlActivity extends _$ControlActivity {
  JellyService get api => ref.read(jellyApiProvider);

  @override
  List<ControlActivityModel> build() {
    pollWhileWatched(ref, const Duration(seconds: 2), fetchActivity);
    return [];
  }

  /// The previews of what is playing, by item: the same at every round.
  Map<String, TrickPlayModel> _trickPlay = {};

  Future<TrickPlayModel?> _trickPlayOf(ItemBaseModel item) async =>
      _trickPlay[item.id] ?? (await api.getTrickPlay(item: item, ref: ref))?.body;

  Future<void> fetchActivity() async {
    final activities = (await api.getActiveSessions()).bodyOrThrow
      ..sort(
        (a, b) => (b.lastActivityDate ?? DateTime.now()).compareTo(a.lastActivityDate ?? DateTime.now()),
      );

    final models = await Future.wait(
      activities.map(
        (activity) async {
          final itemModel =
              activity.nowPlayingItem != null ? ItemBaseModel.fromBaseDto(activity.nowPlayingItem!, ref) : null;
          final trickPlayModel = itemModel != null ? await _trickPlayOf(itemModel) : null;
          return ControlActivityModel(
            user: activity.userId != null
                ? AccountModel(
                    name: activity.userName ?? "--",
                    id: activity.userId ?? "",
                    avatar: ref.read(imageUtilityProvider).urls.user(activity.userId ?? ""),
                    lastUsed: DateTime.now(),
                    credentials: CredentialsModel.createNewCredentials(),
                  )
                : null,
            deviceName: activity.deviceName,
            client: activity.$Client,
            nowPlayingItem: itemModel,
            applicationVersion: activity.applicationVersion,
            trickPlay: trickPlayModel,
            lastActivityDate: activity.lastActivityDate,
            playState: activity.playState != null
                ? ActivityPlayState(
                    currentPosition: Duration(milliseconds: (activity.playState?.positionTicks ?? 0) ~/ 10000),
                    playMethod: activity.playState?.playMethod?.value ?? "Unknown",
                    isPaused: activity.playState?.isPaused,
                  )
                : null,
          );
        },
      ),
    );
    if (!ref.mounted) return;
    _trickPlay = {
      for (final model in models)
        if (model.nowPlayingItem case final item?) item.id: ?model.trickPlay,
    };
    state = models;
  }
}

@Freezed(copyWith: true)
abstract class ControlActivityModel with _$ControlActivityModel {
  factory ControlActivityModel({
    AccountModel? user,
    String? deviceName,
    String? client,
    String? applicationVersion,
    String? activityType,
    ItemBaseModel? nowPlayingItem,
    TrickPlayModel? trickPlay,
    ActivityPlayState? playState,
    DateTime? lastActivityDate,
  }) = _ControlActivityModel;
}

@Freezed(copyWith: true)
abstract class ActivityPlayState with _$ActivityPlayState {
  factory ActivityPlayState({
    required Duration currentPosition,
    String? playMethod,
    bool? isPaused,
  }) = _ActivityPlayState;
}
