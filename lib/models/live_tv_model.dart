import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:chudder/models/items/channel_model.dart';

part 'live_tv_model.freezed.dart';

@Freezed(copyWith: true)
abstract class LiveTvModel with _$LiveTvModel {
  factory LiveTvModel({
    required DateTime startDate,
    required DateTime endDate,
    @Default([]) List<ChannelModel> channels,
    @Default({}) Set<String> loadedChannelIds,
    @Default({}) Set<String> loadingChannelIds,

    /// The channel list has been asked for and answered: from then on no
    /// channels means none, not still loading.
    @Default(false) bool channelsLoaded,

    /// The channel list could not be fetched.
    @Default(false) bool channelsFailed,
  }) = _LiveTvModel;
}
