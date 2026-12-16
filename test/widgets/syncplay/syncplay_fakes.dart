// Stand-ins for SyncPlay in widget tests: a group state held still, and a
// group list that never goes to the server.

import 'package:flutter_riverpod/misc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/syncplay/syncplay_models.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/syncplay/syncplay_session_record.dart';
import 'package:chudder/providers/video_player_provider.dart';

import '../../dpad/dpad_fakes.dart';

/// SyncPlay in [initial] and staying there; remembers what it was asked.
class FixedSyncPlay extends SyncPlay {
  FixedSyncPlay(this.initial);

  final SyncPlayState initial;
  final created = <String>[];
  final joined = <String>[];
  var left = 0;

  @override
  SyncPlayState build() => initial;

  @override
  Future<void> connect() async {}

  @override
  Future<List<GroupInfoDto>> listGroups() async => const [];

  @override
  Future<GroupInfoDto?> createGroup(String groupName) async {
    created.add(groupName);
    return GroupInfoDto(groupName: groupName);
  }

  @override
  Future<GroupInfoDto?> startGroup(String groupName) => createGroup(groupName);

  var forgotten = 0;

  @override
  void forgetSession() => forgotten++;

  /// What [launchOffer] answers with.
  SyncPlaySessionOffer? launch;

  @override
  Future<SyncPlaySessionOffer?> launchOffer() async => launch;

  /// What [fetchItem] answers with.
  ItemBaseModel? item;

  @override
  Future<ItemBaseModel?> fetchItem(String itemId) async => item;

  @override
  Future<bool> joinGroup(String groupId, {List<String>? knownParticipants}) async {
    joined.add(groupId);
    return true;
  }

  @override
  Future<void> leaveGroup() async => left++;
}

/// The groups list, already loaded with [groups].
class FixedGroups extends SyncPlayGroups {
  FixedGroups(this.groups);

  final List<GroupInfoDto> groups;

  @override
  SyncPlayGroupsState build() => SyncPlayGroupsState(groups: groups);

  @override
  Future<void> loadGroups() async {}
}

SyncPlayState inGroup({
  SyncPlayGroupState groupState = SyncPlayGroupState.playing,
  SyncPlayCommand? command,
  SyncCorrectionStrategy strategy = SyncCorrectionStrategy.none,
  bool switching = false,
}) => SyncPlayState(
  isConnected: true,
  isInGroup: true,
  groupId: 'g1',
  groupName: 'Movie night',
  groupState: groupState,
  participants: const ['admin', 'Max', 'Sam'],
  playingItemId: 'item',
  isProcessingCommand: command != null,
  processingCommandType: command,
  correctionState: SyncCorrectionState(activeStrategy: strategy),
  startPlaybackInProgress: switching,
);

const movieNight = GroupInfoDto(groupId: 'g1', groupName: 'Movie night', participants: ['Max', 'Sam']);

/// Everything a SyncPlay surface needs, signed in as "admin".
Future<List<Override>> syncPlayOverrides({
  required FixedSyncPlay syncPlay,
  List<GroupInfoDto> groups = const [],
  bool playerOpen = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  return [
    ...playerFakes,
    sharedPreferencesProvider.overrideWithValue(preferences),
    syncPlayProvider.overrideWith(() => syncPlay),
    syncPlayGroupsProvider.overrideWith(() => FixedGroups(groups)),
    isVideoPlayerRouteOpenProvider.overrideWith((ref) => playerOpen),
  ];
}
