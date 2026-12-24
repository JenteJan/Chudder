import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/seerr_helpers.dart';

part 'seerr_request_provider.freezed.dart';
part 'seerr_request_provider.g.dart';

@riverpod
class SeerrRequest extends _$SeerrRequest {
  late final api = ref.read(seerrApiProvider);

  @override
  SeerrRequestModel build() {
    return SeerrRequestModel();
  }

  /// Fills the dialog in. The title, the account with its quota and the
  /// servers are asked for at the same time: one after another they were five
  /// or six waits before the request could be sent.
  ///
  /// It can be sent once the title and the account are in. The servers only
  /// fill in the choices for who may make them, and Seerr picks the same
  /// defaults itself for a request that names none - so a slow Sonarr no longer
  /// holds up the button.
  Future<void> initialize(SeerrDashboardPosterModel poster) async {
    state = state.copyWith(poster: poster);
    final isTv = poster.type == SeerrMediaType.tvshow;

    final title = isTv ? _loadShow(poster) : _loadMovie(poster);
    final account = _loadAccount();
    final sonarr = isTv ? api.sonarrServers() : null;
    final radarr = isTv ? null : api.radarrServers();
    // Each is awaited below; ignored only so that one failing before its turn,
    // or after another has, is not also reported as nobody's.
    title.ignore();
    account.ignore();
    sonarr?.ignore();
    radarr?.ignore();

    final ratings = await title;
    final user = await account;
    if (!ref.mounted) return;
    state = state.copyWith(
      contentRating: ratings == null
          ? state.contentRating
          : SeerrHelpers.extractContentRating(ratings, user?.settings?.discoverRegion ?? 'US'),
      currentUser: user,
      selectedUser: user,
    );

    // After the title: which profile and folder are the default depends on
    // whether it is anime.
    if (sonarr != null) {
      final servers = await sonarr;
      if (!ref.mounted) return;
      final nextState = state.copyWith(
        sonarrServers: servers,
        use4k: state.use4k && servers.firstWhereOrNull((s) => s.is4k == true) != null,
      );
      final selectedServer = nextState.activeSonarr;
      state = nextState.copyWith(
        selectedSonarrServer: selectedServer,
        selectedProfile: nextState.pickProfileForServer(selectedServer),
        selectedRootFolder: nextState.pickRootFolderForServer(selectedServer),
      );
    } else if (radarr != null) {
      final servers = await radarr;
      if (!ref.mounted) return;
      final nextState = state.copyWith(
        radarrServers: servers,
        use4k: state.use4k && servers.firstWhereOrNull((s) => s.is4k == true) != null,
      );
      final selectedServer = nextState.activeRadarr;
      state = nextState.copyWith(
        selectedRadarrServer: selectedServer,
        selectedProfile: nextState.pickProfileForServer(selectedServer),
        selectedRootFolder: nextState.pickRootFolderForServer(selectedServer),
      );
    }
  }

  /// Fills in the show and its seasons, and hands back its ratings: which one
  /// is shown depends on where the account is. Null when it was not found.
  Future<List<SeerrContentRating>?> _loadShow(SeerrDashboardPosterModel poster) async {
    final response = await api.tvDetails(tvId: poster.tmdbId);
    if (!ref.mounted) return null;
    final details = response.isSuccessful ? response.body : null;
    if (details == null) {
      _initializeSeasonSelection(poster);
      return null;
    }
    final seasonStatusMap = SeerrHelpers.buildSeasonStatusMap(details);
    final updatedPoster = poster.copyWith(
      seasons: details.seasons,
      seasonStatuses: seasonStatusMap.isEmpty ? poster.seasonStatuses : seasonStatusMap,
      mediaInfo: details.mediaInfo,
    );
    state = state.copyWith(
      poster: updatedPoster,
      isAnime: SeerrHelpers.isAnime(details),
      genres: details.genres ?? [],
      voteAverage: details.voteAverage,
      releaseDate: details.firstAirDate,
    );
    _initializeSeasonSelection(updatedPoster);
    return details.contentRatings ?? const [];
  }

  /// As [_loadShow], for a film.
  Future<List<SeerrContentRating>?> _loadMovie(SeerrDashboardPosterModel poster) async {
    final response = await api.movieDetails(tmdbId: poster.tmdbId);
    if (!ref.mounted) return null;
    final details = response.isSuccessful ? response.body : null;
    if (details == null) return null;
    state = state.copyWith(
      poster: poster.copyWith(mediaInfo: details.mediaInfo),
      genres: details.genres ?? [],
      voteAverage: details.voteAverage,
      releaseDate: details.releaseDate,
    );
    return details.contentRatings ?? const [];
  }

  /// Who is asking, with what is left of their quota: that one needs their id,
  /// which is nearly always known from before and asked with right away.
  Future<SeerrUserModel?> _loadAccount() async {
    final knownId = ref.read(seerrUserProvider)?.id;
    final knownQuota = _loadQuotaForUser(knownId, force: true)..ignore();
    final user = await ref.read(seerrUserProvider.notifier).refreshUser();
    if (!ref.mounted) return user;
    await (user?.id == knownId ? knownQuota : _loadQuotaForUser(user?.id, force: true));
    return user;
  }

  Future<void> loadUsers() async {
    final users = await api.users();
    state = state.copyWith(availableUsers: users);
  }

  Future<void> _loadQuotaForUser(int? userId, {bool force = false}) async {
    if (userId == null) return;
    if (!force && state.userQuotas.containsKey(userId)) return;

    final quota = await api.userQuota(userId: userId);
    if (!ref.mounted) return;
    if (quota != null) {
      state = state.copyWith(userQuotas: {...state.userQuotas, userId: quota});
    } else if (force && state.userQuotas.containsKey(userId)) {
      final updated = Map<int, SeerrUserQuota>.from(state.userQuotas)..remove(userId);
      state = state.copyWith(userQuotas: updated);
    }
  }

  void selectProfile(SeerrServiceProfile profile) {
    state = state.copyWith(selectedProfile: profile);
  }

  void selectRootFolder(String folder) {
    state = state.copyWith(selectedRootFolder: folder);
  }

  void selectTags(List<SeerrServiceTag> tags) {
    state = state.copyWith(selectedTags: tags);
  }

  void toggleSeason(int seasonNumber, bool value) {
    if (state.isRequestedAlready(seasonNumber)) return;
    final current = Map<int, bool>.from(state.selectedSeasons);
    current[seasonNumber] = value;
    state = state.copyWith(selectedSeasons: current);
  }

  Future<void> selectUser(SeerrUserModel user) async {
    state = state.copyWith(selectedUser: user);
    await _loadQuotaForUser(user.id, force: true);
  }

  void selectServer(SeerrServer? server) {
    if (server == null) {
      state = state.copyWith(use4k: false);
      return;
    }

    if (server is SeerrSonarrServer) {
      state = state.copyWith(
        selectedSonarrServer: server,
        selectedProfile: state.pickProfileForServer(server),
        selectedRootFolder: state.pickRootFolderForServer(server),
        use4k: server.is4k == true && state.has4k,
      );
    } else if (server is SeerrRadarrServer) {
      state = state.copyWith(
        selectedRadarrServer: server,
        selectedProfile: state.pickProfileForServer(server),
        selectedRootFolder: state.pickRootFolderForServer(server),
        use4k: server.is4k == true && state.has4k,
      );
    }
  }

  void toggle4k(bool enabled) {
    final poster = state.poster;
    if (poster == null) return;

    final nextState = state.copyWith(use4k: enabled && state.has4k);

    if (poster.type == SeerrMediaType.tvshow) {
      final selectedServer = nextState.activeSonarr;
      state = nextState.copyWith(
        selectedSonarrServer: selectedServer,
        selectedProfile: nextState.pickProfileForServer(selectedServer),
        selectedRootFolder: nextState.pickRootFolderForServer(selectedServer),
      );
    } else {
      final selectedServer = nextState.activeRadarr;
      state = nextState.copyWith(
        selectedRadarrServer: selectedServer,
        selectedProfile: nextState.pickProfileForServer(selectedServer),
        selectedRootFolder: nextState.pickRootFolderForServer(selectedServer),
      );
    }
  }

  Future<ApiResult<SeerrMediaRequest?>?> submitRequest() async {
    final poster = state.poster;
    if (poster == null) return null;

    final canOverrideUser = state.currentUser?.canManageUsers ?? false;
    final userId = canOverrideUser ? state.selectedUser?.id ?? state.currentUser?.id : null;
    final tags = state.selectedTags.map((t) => t.id).whereType<int>().toList();

    final isTv = poster.type == SeerrMediaType.tvshow;
    final selectedServer = isTv ? state.selectedSonarrServer : state.selectedRadarrServer;

    final serverId = selectedServer?.id;
    final profileId = state.selectedProfile?.id;
    final rootFolder = state.selectedRootFolder ?? state.defaultRootFolder;

    if (isTv) {
      return (await api.requestSeries(
        tmdbId: poster.tmdbId,
        is4k: selectedServer?.is4k ?? false,
        userId: userId,
        serverId: serverId,
        profileId: profileId,
        rootFolder: rootFolder,
        tags: tags,
        seasons: state.selectedSeasonNumbers,
      ))
          .apiResult;
    } else {
      return (await api.requestMovie(
        tmdbId: poster.tmdbId,
        is4k: selectedServer?.is4k ?? false,
        userId: userId,
        serverId: serverId,
        profileId: profileId,
        rootFolder: rootFolder,
        tags: tags,
      ))
          .apiResult;
    }
  }

  Future<void> deleteRequest() async {
    final poster = state.poster;
    final requestId = state.activeRequestId;
    if (poster == null || requestId == null) return;

    await api.deleteRequest(requestId: requestId);
  }

  void _initializeSeasonSelection(SeerrDashboardPosterModel poster) {
    final seasons = poster.seasons ?? const <SeerrSeason>[];
    final statuses = poster.seasonStatuses ?? const <int, SeerrMediaStatus>{};

    final selection = <int, bool>{};
    for (final season in seasons) {
      final number = season.seasonNumber;
      if (number == null) continue;
      final status = statuses[number];
      final locked = status != null && status.isKnown && status != SeerrMediaStatus.deleted;
      selection[number] = locked;
    }

    state = state.copyWith(
      selectedSeasons: selection,
      seasonStatuses: statuses,
    );
  }

  void selectAllSeasons() {
    final updatedSelection = <int, bool>{};
    for (final seasonNumber in state.selectedSeasons.keys) {
      if (state.isRequestedAlready(seasonNumber)) {
        updatedSelection[seasonNumber] = false;
      } else {
        updatedSelection[seasonNumber] = true;
      }
    }
    state = state.copyWith(selectedSeasons: updatedSelection);
  }
}

@Freezed(copyWith: true)
abstract class SeerrRequestModel with _$SeerrRequestModel {
  const SeerrRequestModel._();

  factory SeerrRequestModel({
    SeerrDashboardPosterModel? poster,
    @Default([]) List<SeerrSonarrServer> sonarrServers,
    @Default([]) List<SeerrRadarrServer> radarrServers,
    SeerrSonarrServer? selectedSonarrServer,
    SeerrRadarrServer? selectedRadarrServer,
    SeerrServiceProfile? selectedProfile,
    String? selectedRootFolder,
    @Default([]) List<SeerrServiceTag> selectedTags,
    @Default({}) Map<int, bool> selectedSeasons,
    @Default({}) Map<int, SeerrMediaStatus> seasonStatuses,
    @Default({}) Map<int, SeerrUserQuota> userQuotas,
    SeerrUserModel? currentUser,
    SeerrUserModel? selectedUser,
    @Default([]) List<SeerrUserModel> availableUsers,
    @Default(false) bool use4k,
    @Default(false) bool isAnime,
    @Default([]) List<SeerrGenre> genres,
    double? voteAverage,
    String? contentRating,
    String? releaseDate,
  }) = _SeerrRequestModel;

  bool get isTv => poster?.type == SeerrMediaType.tvshow;

  SeerrUserModel? get requestingUser => selectedUser ?? currentUser;

  List<SeerrMediaRequest> get _activeRequests => (poster?.mediaInfo?.requests ?? const <SeerrMediaRequest>[]).where(
        (request) {
          if (request.id == null) return false;
          final status = SeerrRequestStatus.fromRaw(request.status);
          return status == SeerrRequestStatus.pending || status == SeerrRequestStatus.approved;
        },
      ).toList(growable: false);

  bool get hasExistingRequest => _activeRequests.isNotEmpty;

  int? get activeRequestId {
    final requests = _activeRequests;
    if (requests.isEmpty) return null;

    final preferred = requests.firstWhereOrNull((request) => (request.is4k ?? false) == use4k);
    return preferred?.id ?? requests.first.id;
  }

  bool get canDeleteRequest => (currentUser?.canManageRequests ?? false) && activeRequestId != null;

  bool? get hasRequestPermission {
    final user = currentUser;
    if (user == null) return null;

    final baseRequest = user.hasPermission(SeerrPermission.request);
    if (isTv) {
      return baseRequest || user.hasPermission(SeerrPermission.requestTv);
    }
    return baseRequest || user.hasPermission(SeerrPermission.requestMovie);
  }

  SeerrQuotaEntry? get activeQuota {
    final userId = requestingUser?.id;
    if (userId == null) return null;
    final quota = userQuotas[userId];
    return isTv ? quota?.tv : quota?.movie;
  }

  bool get isQuotaRestricted {
    final quota = activeQuota;
    if (quota == null) return false;
    if (quota.restricted == true) return true;
    final limit = quota.limit;
    final remaining = quota.remaining;

    if (limit == null) return false;
    if (remaining != null && remaining <= 0) return true;
    return false;
  }

  SeerrSonarrServer? get fourKSonarr => sonarrServers.firstWhereOrNull((s) => s.is4k == true);
  SeerrRadarrServer? get fourKRadarr => radarrServers.firstWhereOrNull((s) => s.is4k == true);

  SeerrSonarrServer? get defaultSonarr =>
      sonarrServers.firstWhereOrNull((s) => s.isDefault == true) ?? sonarrServers.firstOrNull;
  SeerrRadarrServer? get defaultRadarr =>
      radarrServers.firstWhereOrNull((s) => s.isDefault == true) ?? radarrServers.firstOrNull;

  SeerrSonarrServer? get activeSonarr => (use4k ? fourKSonarr : null) ?? defaultSonarr ?? fourKSonarr;
  SeerrRadarrServer? get activeRadarr => (use4k ? fourKRadarr : null) ?? defaultRadarr ?? fourKRadarr;

  bool get has4k => isTv ? fourKSonarr != null : fourKRadarr != null;

  List<SeerrServer> get availableServers => isTv ? sonarrServers : radarrServers;

  SeerrServer? get activeServer => isTv ? selectedSonarrServer : selectedRadarrServer;

  List<SeerrServiceProfile> get availableProfiles =>
      isTv ? (selectedSonarrServer?.profiles ?? const []) : (selectedRadarrServer?.profiles ?? const []);

  List<SeerrServiceTag> get availableTags =>
      isTv ? (selectedSonarrServer?.tags ?? const []) : (selectedRadarrServer?.tags ?? const []);

  List<int>? get selectedSeasonNumbers {
    final enabled =
        selectedSeasons.entries.where((e) => e.value && !isRequestedAlready(e.key)).map((e) => e.key).toList();
    if (enabled.isEmpty) return null;
    return enabled;
  }

  bool isRequestedAlready(int seasonNumber) {
    final status = seasonStatuses[seasonNumber];
    return status != null && status.isKnown && status != SeerrMediaStatus.deleted;
  }

  bool get canSubmitRequest {
    if (hasRequestPermission != true) return false;
    if (isQuotaRestricted) return false;

    if (isTv) {
      return selectedSeasonNumbers?.isNotEmpty ?? false;
    }

    final requests = poster?.mediaInfo?.requests ?? const [];
    if (requests.isEmpty) return true;

    final currentUserId = currentUser?.id;
    if (currentUserId == null) return true;

    final hasUserRequest = requests.any((request) => request.requestedBy?.id == currentUserId);
    return !hasUserRequest;
  }

  List<SeerrRootFolder> get availableRootFoldersRaw =>
      isTv ? (selectedSonarrServer?.rootFolders ?? const []) : (selectedRadarrServer?.rootFolders ?? const []);

  List<String> get availableRootFolders => availableRootFoldersRaw.map((r) => r.path).whereType<String>().toList();

  String? get defaultRootFolder {
    final server = activeServer;
    if (server is SeerrSonarrServer && isAnime) {
      return server.activeAnimeDirectory ?? server.activeDirectory;
    }
    return server?.activeDirectory;
  }

  SeerrServiceProfile? pickProfileForServer(SeerrServer? server) {
    final profiles = server?.profiles;
    final activeId = server is SeerrSonarrServer && isAnime
        ? server.activeAnimeProfileId ?? server.activeProfileId
        : server?.activeProfileId;

    if (profiles == null || profiles.isEmpty) return null;
    if (activeId == null) return profiles.first;
    return profiles.firstWhereOrNull(
      (p) => p.id == activeId,
    );
  }

  String? pickRootFolderForServer(SeerrServer? server) {
    final folders = server?.rootFolders;
    final activeDirectory =
        server is SeerrSonarrServer && isAnime ? server.activeAnimeDirectory : server?.activeDirectory;

    final available = folders ?? const [];
    if (available.isEmpty) return activeDirectory;

    final match = available.firstWhereOrNull((r) => r.path == activeDirectory);

    return match?.path ?? activeDirectory ?? available.first.path;
  }
}
