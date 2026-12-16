// ignore_for_file: depend_on_referenced_packages

import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/util/localization_helper.dart';

class AuthService {
  static Future<bool> authenticateUser(
    BuildContext context,
    AccountModel user, {
    bool stickyAuth = true,
    bool sensitiveTransaction = false,
  }) async {
    final localized = context.localized;
    final LocalAuthentication localAuthentication = LocalAuthentication();
    bool isAuthenticated = false;
    bool isBiometricSupported = await localAuthentication.isDeviceSupported();

    if (isBiometricSupported) {
      try {
        isAuthenticated = await localAuthentication.authenticate(
          localizedReason:
              localized.authenticateWithBiometrics("(${user.name} - ${user.credentials.serverName})"),
          authMessages: <AuthMessages>[
            AndroidAuthMessages(
              signInTitle: 'Chudder',
              signInHint: localized.scanBiometricHint,
            ),
            IOSAuthMessages(
              cancelButton: localized.cancel,
            )
          ],
          persistAcrossBackgrounding: stickyAuth,
          sensitiveTransaction: sensitiveTransaction,
        );
      } on LocalAuthException catch (e) {
        debugPrint('Error during authentication: $e');
      } on PlatformException catch (e) {
        debugPrint('Error during authentication: $e');
      }
    } else {
      log('Biometric authentication is not supported on this device.');
      return false;
    }
    return isAuthenticated;
  }
}
