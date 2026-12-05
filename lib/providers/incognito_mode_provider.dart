import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/user_provider.dart';

/// Incognito where the profile does not say: a debug build reports nothing
/// to the server unless told to, so trying things out moves nobody's progress.
final incognitoModeProvider = Provider<bool>((ref) => kDebugMode);

final incognitoProvider = Provider<bool>((ref) {
  final userOverride = ref.watch(userProvider.select((value) => value?.incognitoMode));
  return userOverride ?? ref.watch(incognitoModeProvider);
});
