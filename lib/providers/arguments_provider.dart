import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:chudder/models/settings/arguments_model.dart';

final argumentsStateProvider = StateProvider<ArgumentsModel>((ref) => ArgumentsModel());

/// Whether this session is driven from a sofa: a television, or a computer
/// started as a media centre. Not whether the input this minute is a pad - a
/// desktop's arrow keys are no television. In a widget, ask
/// AdaptiveLayout.televisionOf instead.
final televisionProvider = Provider<bool>((ref) {
  return ref.watch(argumentsStateProvider.select((value) => value.television));
});
