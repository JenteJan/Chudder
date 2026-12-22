// ignore_for_file: public_member_api_docs, sort_constructors_first, invalid_annotation_target

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:local_auth/local_auth.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/bazarr_credentials_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/models/seerr_credentials_model.dart';
import 'package:chudder/util/localization_helper.dart';

part 'account_model.freezed.dart';
part 'account_model.g.dart';

@Freezed(copyWith: true)
abstract class AccountModel with _$AccountModel {
  const AccountModel._();

  const factory AccountModel({
    required String name,
    required String id,
    required String avatar,
    required DateTime lastUsed,
    @Default(Authentication.autoLogin) Authentication authMethod,
    @Default(false) bool askForAuthOnLaunch,
    @Default("") String localPin,
    @CredentialsConverter() required CredentialsModel credentials,
    SeerrCredentialsModel? seerrCredentials,
    BazarrCredentialsModel? bazarrCredentials,
    @Default([]) List<String> latestItemsExcludes,
    @Default([]) List<String> searchQueryHistory,
    @Default(false) bool quickConnectState,

    /// The library filters saved before they travelled with the account; only
    /// read, to take them over (see SavedLibraryFilters).
    @Default([]) List<LibraryFiltersModel> libraryFilters,
    @Default(false) bool updateNotificationsEnabled,
    @Default(false) bool seerrRequestsEnabled,
    @Default(false) bool includeHiddenViews,
    bool? incognitoMode,

    /// Last known [UserPolicy.enableContentDownloading]. The policy itself is
    /// server state and not persisted, so on a cold start without a server the
    /// app knew nothing about this permission and dropped the Downloads tab -
    /// offline, with downloads on disk, on the one screen that still works.
    @Default(false) bool lastKnownCanDownload,

    //Server values not stored in the database
    @JsonKey(includeFromJson: false, includeToJson: false) UserPolicy? policy,
    @JsonKey(includeFromJson: false, includeToJson: false) ServerConfiguration? serverConfiguration,
    @JsonKey(includeFromJson: false, includeToJson: false) UserConfiguration? userConfiguration,
    @JsonKey(includeFromJson: false, includeToJson: false) bool? hasPassword,
    @JsonKey(includeFromJson: false, includeToJson: false) bool? hasConfiguredPassword,
    UserSettings? userSettings,
  }) = _AccountModel;

  factory AccountModel.fromJson(Map<String, dynamic> json) => _$AccountModelFromJson(json);

  bool get canDownload => policy?.enableContentDownloading ?? lastKnownCanDownload;

  /// Whether the server lets this account run it: scan libraries, refresh and
  /// edit metadata. False until the policy has been read.
  bool get isAdmin => policy?.isAdministrator == true;

  /// This account, signed in again as [login]: the new token, name and
  /// avatar, and everything this device keeps for it - its local address
  /// (unless the login gave one), profile, lock, settings and filters - as
  /// they were. Replaced by the login, all of that was lost.
  AccountModel signedInAgain(AccountModel login) => copyWith(
        name: login.name,
        avatar: login.avatar,
        lastUsed: login.lastUsed,
        credentials: login.credentials.copyWith(localUrl: login.credentials.localUrl ?? credentials.localUrl),
      );

  //Check if it's the same account on the same server
  bool sameIdentity(AccountModel other) {
    if (identical(this, other)) return true;
    return other.id == id && other.credentials.serverId == credentials.serverId;
  }
}

//Converter to convert old json to new json formats
class CredentialsConverter implements JsonConverter<CredentialsModel, Object?> {
  const CredentialsConverter();

  @override
  CredentialsModel fromJson(Object? json) {
    if (json is String) {
      return CredentialsModel.fromJsonString(json);
    }
    if (json is Map<String, dynamic>) {
      return CredentialsModel.fromJson(json);
    }
    throw ArgumentError('Invalid credentials JSON: $json');
  }

  @override
  Object? toJson(CredentialsModel object) {
    return object.toJson();
  }
}

@Freezed(copyWith: true)
abstract class UserSettings with _$UserSettings {
  factory UserSettings({
    @Default(Duration(seconds: 30)) Duration skipForwardDuration,
    @Default(Duration(seconds: 10)) Duration skipBackDuration,
  }) = _UserSettings;

  factory UserSettings.fromJson(Map<String, dynamic> json) => _$UserSettingsFromJson(json);
}

enum Authentication {
  autoLogin(0),
  biometrics(1),
  passcode(2),
  none(3);

  const Authentication(this.value);
  final int value;

  static Set<Authentication> get secureOptions => Authentication.values.where((element) => element.shouldLock).toSet();

  bool get shouldLock => switch (this) {
        Authentication.autoLogin => false,
        Authentication.biometrics => true,
        Authentication.passcode => true,
        Authentication.none => false,
      };

  static Future<Set<Authentication>> available() async {
    final hasBiometrics = await _hasBiometrics();
    return {
      Authentication.autoLogin,
      if (hasBiometrics) Authentication.biometrics,
      Authentication.passcode,
      Authentication.none,
    };
  }

  /// Whether this device can check a face or a finger. local_auth has no
  /// Linux side at all - asking there threw, and the lock's options never
  /// opened - so a failed question is a no.
  static Future<bool> _hasBiometrics() async {
    try {
      final localAuthentication = LocalAuthentication();
      if (await localAuthentication.canCheckBiometrics) return true;
      return (await localAuthentication.getAvailableBiometrics()).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  String name(BuildContext context) {
    switch (this) {
      case Authentication.none:
        return context.localized.none;
      case Authentication.autoLogin:
        return context.localized.appLockAutoLogin;
      case Authentication.biometrics:
        return context.localized.appLockBiometrics;
      case Authentication.passcode:
        return context.localized.appLockPasscode;
    }
  }

  IconData get icon {
    switch (this) {
      case Authentication.none:
        return IconsaxPlusBold.arrow_bottom;
      case Authentication.autoLogin:
        return IconsaxPlusLinear.login_1;
      case Authentication.biometrics:
        return IconsaxPlusLinear.finger_scan;
      case Authentication.passcode:
        return IconsaxPlusLinear.password_check;
    }
  }

  static Authentication fromMap(int value) {
    return Authentication.values[value];
  }

  int toMap() {
    return value;
  }
}
