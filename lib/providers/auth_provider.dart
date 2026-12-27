import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/dashboard_provider.dart';
import 'package:chudder/providers/favourites_provider.dart';
import 'package:chudder/providers/favourites_snapshot.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/library_cache/library_cache.dart';
import 'package:chudder/providers/image_provider.dart';
import 'package:chudder/providers/library_screen_provider.dart';
import 'package:chudder/providers/music_dashboard_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_dashboard_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/util/fladder_config.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/server_address_check.dart';

final authProvider = StateNotifierProvider<AuthNotifier, LoginScreenModel>((ref) {
  return AuthNotifier(ref);
});

class AuthNotifier extends StateNotifier<LoginScreenModel> {
  AuthNotifier(this.ref) : super(LoginScreenModel());

  final Ref ref;

  late final JellyService api = ref.read(jellyApiProvider);

  BuildContext? get localContext => ref.read(localizationContextProvider);

  Future<void> initModel() async {
    ref.read(userProvider.notifier).clear();
    final currentAccounts = getSavedAccounts();
    ref.read(lockScreenActiveProvider.notifier).update((state) => true);
    if (FladderConfig.baseUrl != null) {
      final url = FladderConfig.baseUrl;
      state = state.copyWith(
        hasBaseUrl: true,
      );
      if (url != null) {
        await setServer(url);
      }
    }
    state = state.copyWith(
      accounts: currentAccounts,
      screen: currentAccounts.isEmpty ? LoginScreenType.login : LoginScreenType.users,
    );
  }

  /// Bumped on every connect, so an answer from an address the user has
  /// since replaced is thrown away.
  int _connectAttempt = 0;

  /// Asks [url] who it is before anything else. The sign-in step only shows
  /// once a Jellyfin server has answered; until then the screen stays on the
  /// address, with the reason it failed under it.
  Future<void> _fetchServerInfo(String url, int attempt) async {
    final newCredentials = CredentialsModel.createNewCredentials().copyWith(url: url);
    final newLoginModel = ServerLoginModel(tempCredentials: newCredentials);
    // The requests below go to the address in the login model.
    state = state.copyWith(serverLoginModel: newLoginModel);
    try {
      final serverResponse = await api.systemInfoPublicGet();
      if (attempt != _connectAttempt) return;
      final info = serverResponse.body;
      if (!serverResponse.isSuccessful || info == null || (info.id ?? "").isEmpty) {
        _connectFailed(url);
        return;
      }
      final serverId = info.id ?? "";

      // Extras: a server that keeps its user list or branding private is
      // still a server to sign in to.
      final results = await Future.wait<Object?>([
        getPublicUsers().then((value) => value?.body).catchError((_) => null),
        api.quickConnectEnabled().then((value) => value.body).catchError((_) => null),
        api.getBranding().then((value) => value.body?.loginDisclaimer).catchError((_) => null),
      ]);
      if (attempt != _connectAttempt) return;
      final publicUsers = (results[0] as List<AccountModel>?) ?? [];
      final quickConnectStatus = (results[1] as bool?) ?? false;
      final loginDisclaimer = results[2] as String?;

      state = state.copyWith(
        errorMessage: null,
        connecting: false,
        screen: quickConnectStatus ? LoginScreenType.code : LoginScreenType.login,
        serverLoginModel: newLoginModel.copyWith(
          tempCredentials: newCredentials.copyWith(
            serverName: info.serverName ?? "",
            serverId: serverId,
          ),
          accounts: publicUsers,
          hasQuickConnect: quickConnectStatus,
          serverMessage: loginDisclaimer,
        ),
        loading: false,
      );

      final seerrUrl = _findSeerrUrlForServer(serverId);
      setTempSeerrUrl(seerrUrl);
    } catch (e) {
      if (attempt != _connectAttempt) return;
      // No answer at all, as opposed to an answer that is not Jellyfin.
      _connectFailed(url, noAnswer: true);
    }
  }

  void _connectFailed(String url, {bool noAnswer = false}) {
    final localized = localContext?.localized;
    var message = localized?.loginServerUnreachable(url) ?? url;
    // In a browser, a server that does not answer at all is often one the
    // browser would not let this page reach: an http server from an https
    // page, or one on the home network from a site on the internet. Both
    // fail without a word from the browser; say what to do about them.
    if (kIsWeb && noAnswer && localized != null) {
      final pageIsHttps = Uri.base.scheme == 'https';
      final serverIsHttp = Uri.tryParse(url)?.scheme == 'http';
      message = '$message\n\n${pageIsHttps && serverIsHttp ? localized.loginWebMixedContentHint : localized.loginWebLocalNetworkHint}';
    }
    state = state.copyWith(
      serverLoginModel: null,
      errorMessage: message,
      connecting: false,
      loading: false,
    );
  }

  Future<Response<List<AccountModel>>?> getPublicUsers() async {
    try {
      state = state.copyWith(loading: true);
      final credentials = state.serverLoginModel?.tempCredentials;
      if (credentials == null) return null;
      var response = await api.usersPublicGet(credentials);
      if (response.isSuccessful && response.body != null) {
        var models = response.body ?? [];
        return response.copyWith(body: models.toList());
      }
      state = state.copyWith(
        serverLoginModel: state.serverLoginModel?.copyWith(
          accounts: response.body ?? [],
        ),
      );
      return response.copyWith(body: []);
    } catch (e) {
      return null;
    } finally {
      state = state.copyWith(loading: false);
    }
  }

  Future<ApiResult<AccountModel>> authenticateUsingSecret(String secret) async {
    clearAllProviders();
    var response = await api.quickConnectAuthenticate(secret);
    return _createAccountModel(response).apiResult;
  }

  Future<Response<AccountModel>?> authenticateByName(String userName, String password) async {
    clearAllProviders();
    var response = await api.usersAuthenticateByNamePost(userName: userName, password: password);
    return _createAccountModel(response);
  }

  Future<Response<AccountModel>> _createAccountModel(Response<AuthenticationResult> response) async {
    CredentialsModel? credentials = state.serverLoginModel?.tempCredentials;
    if (credentials == null) return Response(response.base, null);
    if (response.isSuccessful && (response.body?.accessToken?.isNotEmpty ?? false)) {
      var serverResponse = await api.systemInfoPublicGet();
      credentials = credentials.copyWith(
        token: response.body?.accessToken ?? "",
        serverId: response.body?.serverId ?? "",
        serverName: serverResponse.body?.serverName ?? "",
      );
      var imageUrl = ref.read(imageUtilityProvider).urls.user(response.body?.user?.id ?? "");
      AccountModel newUser = AccountModel(
        name: response.body?.user?.name ?? "",
        id: response.body?.user?.id ?? "",
        avatar: imageUrl,
        credentials: credentials,
        lastUsed: DateTime.now(),
      );
      // As kept: signing in again keeps what this device had for the account.
      newUser = await ref.read(sharedUtilityProvider).addAccount(newUser);
      ref.read(userProvider.notifier).userState = newUser;
      final currentAccounts = getSavedAccounts();

      state = state.copyWith(
        accounts: currentAccounts,
      );

      return Response(response.base, newUser);
    }
    return Response(response.base, null);
  }

  Future<Response?> logOutUser() async {
    final currentUser = ref.read(userProvider);
    state = state.copyWith(serverLoginModel: null);
    await forgetAccount(currentUser);

    try {
      await ref.read(seerrApiProvider).logout();
    } catch (e) {
      // Ignore logout errors for seerr
    }
    clearAllProviders();
    return null;
  }

  /// Takes [account] off this device, signed in or picked on the sign-in
  /// page: the account itself, and what was kept of its Home and libraries.
  Future<void> forgetAccount(AccountModel? account) async {
    // Before the account goes: the server may still have to hear of some.
    await ref.container.read(labelsProvider.notifier).forget(account);
    await ref.read(sharedUtilityProvider).removeAccount(account);
    await ref.container.read(homeSnapshotProvider).forget(account);
    await ref.container.read(favouritesSnapshotProvider).forget(account);
    await ref.container.read(libraryCacheProvider).forget(account);
  }

  Future<void> switchUser() async => clearAllProviders();

  /// Empties what the last account left behind. Only providers that exist:
  /// one never made has nothing to clear, and making it here - on the first
  /// sign-in, the dashboard - had it start following the server address,
  /// which follows this provider: a cycle Riverpod refuses in debug builds,
  /// where signing in then never finished.
  ///
  /// Through the container, not [ref]: `ref.exists` and `ref.read` check in
  /// debug builds that this provider could depend on the one asked about, and
  /// those providers do depend on this one (the server address), so every
  /// sign-in after the first threw a cycle error in debug builds. Nothing here
  /// becomes a dependency of this provider either way.
  void clearAllProviders() {
    final container = ref.container;
    if (container.read(dashboardProvider.exists)) container.read(dashboardProvider.notifier).clear();
    if (container.read(viewsProvider.exists)) container.read(viewsProvider.notifier).clear();
    if (container.read(favouritesProvider.exists)) container.read(favouritesProvider.notifier).clear();
    if (container.read(userProvider.exists)) container.read(userProvider.notifier).clear();
    if (container.read(libraryScreenProvider.exists)) container.read(libraryScreenProvider.notifier).clear();
    if (container.read(seerrDashboardProvider.exists)) container.read(seerrDashboardProvider.notifier).clear();
    if (container.read(musicDashboardProvider.exists)) container.read(musicDashboardProvider.notifier).clear();
  }

  Future<void> setServer(String server) async {
    final attempt = ++_connectAttempt;
    final target = state.hasBaseUrl ? FladderConfig.baseUrl! : server.trim();
    if (target.isEmpty) return;
    // Only what no server could answer to is stopped here, before asking
    // the network; anything else is for the server to answer or not.
    final problem = state.hasBaseUrl ? null : checkServerAddress(target);
    if (problem != null) {
      final localized = localContext?.localized;
      state = state.copyWith(
        connecting: false,
        serverLoginModel: null,
        errorMessage: switch (problem) {
          ServerAddressProblem.spaces => localized?.loginAddressHasSpaces,
          ServerAddressProblem.scheme => localized?.loginAddressBadScheme,
          ServerAddressProblem.malformed => localized?.loginAddressMalformed,
        },
      );
      return;
    }
    state = state.copyWith(connecting: true, errorMessage: null);
    if (state.hasBaseUrl) {
      await _fetchServerInfo(target, attempt);
      return;
    }
    final result = await probeAndNormalizeUrl(target, probeJellyfinUrl);
    if (attempt != _connectAttempt) return;
    if (result.httpOnly) {
      // Only plain http answered, at an internet address: say so rather
      // than downgrade silently; typing http:// connects deliberately.
      state = state.copyWith(
        serverLoginModel: null,
        errorMessage: localContext?.localized.loginServerHttpOnly(target.trim()) ?? target,
        connecting: false,
        loading: false,
      );
      return;
    }
    await _fetchServerInfo(result.url, attempt);
  }

  /// Back to the address step, to connect somewhere else.
  void changeServer() {
    _connectAttempt++;
    state = state.copyWith(
      serverLoginModel: null,
      connecting: false,
      errorMessage: null,
      screen: LoginScreenType.login,
    );
  }

  List<AccountModel> getSavedAccounts() {
    state = state.copyWith(accounts: ref.read(sharedUtilityProvider).getAccounts());
    return state.accounts;
  }

  void reOrderUsers(int oldIndex, int newIndex) {
    final accounts = state.accounts.toList();
    accounts.reorderInPlace(oldIndex, newIndex);
    state = state.copyWith(accounts: accounts);
    ref.read(sharedUtilityProvider).saveAccounts(accounts);
  }

  void addNewUser() {
    state = state.copyWith(
      screen: LoginScreenType.login,
    );
  }

  void goUserSelect() {
    if (!state.hasBaseUrl) _connectAttempt++;
    state = state.copyWith(
      connecting: false,
      errorMessage: null,
      serverLoginModel: state.hasBaseUrl ? state.serverLoginModel : null,
      screen: LoginScreenType.users,
    );
  }

  String? _findSeerrUrlForServer(String? serverId) {
    if (FladderConfig.seerrBaseUrl?.isNotEmpty == true) {
      return FladderConfig.seerrBaseUrl;
    }
    if (serverId == null || serverId.isEmpty) return null;
    final matches = state.accounts.where(
      (account) =>
          account.credentials.serverId == serverId && (account.seerrCredentials?.serverUrl.isNotEmpty ?? false),
    );

    if (matches.isEmpty) return null;

    final sorted = matches.toList()..sort((a, b) => b.lastUsed.compareTo(a.lastUsed));

    return sorted.first.seerrCredentials?.serverUrl;
  }

  void setTempSeerrUrl(String? url) {
    state = state.copyWith(tempSeerrUrl: url?.trim().isEmpty == true ? null : url?.trim());
  }

  void setTempSeerrSessionCookie(String? cookie) {
    state = state.copyWith(tempSeerrSessionCookie: cookie?.trim().isEmpty == true ? null : cookie?.trim());
  }
}
