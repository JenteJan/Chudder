import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:xid/xid.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/util/application_info.dart';
import 'package:chudder/util/instance_slot.dart';
import 'package:chudder/util/string_extensions.dart';

part 'credentials_model.freezed.dart';
part 'credentials_model.g.dart';

@Freezed(copyWith: true)
abstract class CredentialsModel with _$CredentialsModel {
  const CredentialsModel._();

  factory CredentialsModel.internal({
    @Default("") String token,
    @Default("") String url,
    String? localUrl,
    @Default("") String serverName,
    @Default("") String serverId,
    @Default("") String deviceId,
  }) = _CredentialsModel;

  factory CredentialsModel.createNewCredentials() => CredentialsModel.internal(deviceId: Xid().toString());

  /// The device id this copy of the app goes by on the server: the stored one,
  /// or a second window's own (see [instanceSlot]). Everything that tells the
  /// server who this is, or picks this device out of its sessions, uses it.
  String get serverDeviceId => deviceIdForThisInstance(deviceId);

  Map<String, String> header(Ref ref) {
    final application = ref.read(applicationInfoProvider);
    final leanbackMode = ref.read(argumentsStateProvider).leanBackMode;
    final os = switch (application.platform) {
      TargetPlatform.android => kIsWeb
          ? "${application.platform.name.capitalize()} Web"
          : (leanbackMode ? "${application.platform.name.capitalize()} TV" : application.platform.name.capitalize()),
      _ => !kIsWeb ? application.platform.name.capitalize() : "${application.platform.name.capitalize()} Web",
    };
    final headers = {
      'authorization':
          'MediaBrowser Token="$token", Client="${application.name}", Device="$os", DeviceId="$serverDeviceId", Version="${application.version}"'
    };
    return headers;
  }

  factory CredentialsModel.fromJson(Map<String, dynamic> json) => _$CredentialsModelFromJson(json);

  factory CredentialsModel.fromJsonString(String source) => CredentialsModel.fromMap(json.decode(source));

  factory CredentialsModel.fromMap(Map<String, dynamic> map) {
    return CredentialsModel.internal(
      token: map['token'] ?? '',
      url: map['server'] ?? '',
      serverName: map['serverName'] ?? '',
      serverId: map['serverId'] ?? '',
      deviceId: map['deviceId'] ?? '',
    );
  }
}
