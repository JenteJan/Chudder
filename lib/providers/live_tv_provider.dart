import 'package:collection/collection.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/models/live_tv_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/service_provider.dart';

part 'live_tv_provider.g.dart';

@Riverpod(keepAlive: true)
class LiveTv extends _$LiveTv {
  JellyService get api => ref.read(jellyApiProvider);

  @override
  LiveTvModel build() {
    final now = DateTime.now();
    final minutesSinceMidnight = now.hour * 60 + now.minute;
    final roundedTo15 = (minutesSinceMidnight ~/ 15) * 15;
    final startDate = DateTime(now.year, now.month, now.day).add(Duration(minutes: roundedTo15 - 15));
    final model = LiveTvModel(
      startDate: startDate,
      endDate: startDate.add(const Duration(hours: 16)),
    );
    Future.microtask(() => fetchDashboard());
    return model;
  }

  Future<LiveTvModel> fetchDashboard() async {
    final channelsResponse = await api.liveTvChannelsGet().catchError((Object error) {
      // Said, rather than a spinner turning for good.
      state = state.copyWith(channelsLoaded: true, channelsFailed: true);
      throw error;
    });
    final channels = channelsResponse.body?.items?.map((e) => ChannelModel.fromBaseDto(e, ref)).toList() ?? [];

    final now = DateTime.now();
    final minutesSinceMidnight = now.hour * 60 + now.minute;
    final roundedTo15 = (minutesSinceMidnight ~/ 15) * 15;
    final startDate = DateTime(now.year, now.month, now.day).add(Duration(minutes: roundedTo15 - 15));
    final endDate = startDate.add(const Duration(hours: 16));
    return state = state.copyWith(
      channels: channels,
      channelsLoaded: true,
      channelsFailed: false,
      loadedChannelIds: {},
      loadingChannelIds: {},
      startDate: startDate,
      endDate: endDate,
    );
  }

  Future<List<ChannelProgram>> fetchPrograms(ChannelModel channelProgram) async {
    if (state.channels.isEmpty) {
      await fetchDashboard();
    }

    ChannelModel? existingChannel;
    for (final c in state.channels) {
      if (c.id == channelProgram.id) {
        existingChannel = c;
        break;
      }
    }

    if (state.loadedChannelIds.contains(channelProgram.id)) {
      return existingChannel?.programs ?? <ChannelProgram>[];
    }

    if (state.loadingChannelIds.contains(channelProgram.id)) {
      return existingChannel?.programs ?? <ChannelProgram>[];
    }
    final newLoading = {...state.loadingChannelIds}..add(channelProgram.id);
    state = state.copyWith(loadingChannelIds: newLoading);

    final List<ChannelProgram> programs;
    try {
      programs = await fetchProgramsForChannel(channelProgram);
    } catch (_) {
      // Not left turning: asked again the next time somebody wants it.
      state = state.copyWith(loadingChannelIds: {...state.loadingChannelIds}..remove(channelProgram.id));
      rethrow;
    }

    final updatedChannels = state.channels.map((c) {
      if (c.id == channelProgram.id) {
        return c.copyChannelWith(programs: programs);
      }
      return c;
    }).toList();

    final newLoaded = {...state.loadedChannelIds}..add(channelProgram.id);
    final newLoadingAfter = {...state.loadingChannelIds}..remove(channelProgram.id);

    state = state.copyWith(
      channels: updatedChannels,
      loadedChannelIds: newLoaded,
      loadingChannelIds: newLoadingAfter,
    );
    return programs;
  }

  Future<List<ChannelProgram>> fetchProgramsForChannel(ChannelModel channelModel) async =>
      (await fetchProgramsOf([channelModel]))[channelModel.id] ?? const [];

  /// What is on [channels], by channel, in one request.
  Future<Map<String, List<ChannelProgram>>> fetchProgramsOf(List<ChannelModel> channels) async {
    if (channels.isEmpty) return const {};
    final from = channels.map((channel) => channel.startDate).reduce((a, b) => a.isBefore(b) ? a : b);
    final until = channels.map((channel) => channel.endDate).reduce((a, b) => a.isAfter(b) ? a : b);
    final response = await api.liveTvChannelPrograms(
      channelIds: [for (final channel in channels) channel.id],
      maxStartDate: until.add(const Duration(hours: 2)).toUtc(),
      minEndDate: from.toUtc(),
    );
    final programs = <String, List<ChannelProgram>>{};
    for (final item in response.bodyOrThrow.items ?? const <BaseItemDto>[]) {
      // Asked about one channel, whatever comes back is that channel's.
      final id = channels.length == 1 ? channels.single.id : item.channelId;
      if (id != null) (programs[id] ??= []).add(ChannelProgram.fromBaseDto(item, ref));
    }
    return programs;
  }

  /// Channels to a request: enough for a screen of rows and the next, and
  /// still a web address every server takes.
  static const _channelsAtOnce = 20;

  final Set<String> _wanted = {};

  /// A row of the guide has come into view and wants [channel]'s programmes.
  ///
  /// The rows that come into view together ask together, along with the ones
  /// below them. Each asking for itself was a request a row, and the whole
  /// guide built again twice for every one of them.
  void wantPrograms(ChannelModel channel) {
    if (state.loadedChannelIds.contains(channel.id) || state.loadingChannelIds.contains(channel.id)) return;
    _wanted.add(channel.id);
    if (_wanted.length == 1) Future.microtask(_fetchWanted);
  }

  Future<void> _fetchWanted() async {
    final wanted = {..._wanted};
    _wanted.clear();
    bool open(ChannelModel channel) =>
        !state.loadedChannelIds.contains(channel.id) && !state.loadingChannelIds.contains(channel.id);
    final first = state.channels.indexWhere((channel) => wanted.contains(channel.id));
    if (first < 0) return;
    final asked = state.channels.where((channel) => wanted.contains(channel.id) && open(channel)).toList();
    if (asked.isEmpty) return;
    for (final channel in state.channels.skip(first)) {
      if (asked.length >= _channelsAtOnce) break;
      if (!wanted.contains(channel.id) && open(channel)) asked.add(channel);
    }
    await Future.wait([for (final some in asked.slices(_channelsAtOnce)) _fetchTogether(some)]);
  }

  Future<void> _fetchTogether(List<ChannelModel> channels) async {
    final ids = {for (final channel in channels) channel.id};
    state = state.copyWith(loadingChannelIds: {...state.loadingChannelIds, ...ids});
    var programs = const <String, List<ChannelProgram>>{};
    try {
      programs = await fetchProgramsOf(channels);
    } catch (_) {
      // Shown as nothing on, rather than a spinner turning for good; asked
      // again when the channels are.
    }
    state = state.copyWith(
      channels: [
        for (final channel in state.channels)
          ids.contains(channel.id) ? channel.copyChannelWith(programs: programs[channel.id] ?? const []) : channel,
      ],
      loadedChannelIds: {...state.loadedChannelIds, ...ids},
      loadingChannelIds: state.loadingChannelIds.difference(ids),
    );
  }
}
