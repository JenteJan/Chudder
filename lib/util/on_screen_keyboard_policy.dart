import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/settings_fields.dart';

/// Which keys tell a controller or a remote from a keyboard.
///
/// Flutter says where a key came from only on Android
/// ([KeyEvent.deviceType]), and there only when the device is one kind of
/// thing: a television's remote is a keyboard and a D-pad at once and is
/// reported as a keyboard. So the keys themselves decide too: a gamepad's
/// buttons and a remote's OK ([LogicalKeyboardKey.select], a D-pad's centre)
/// are on no keyboard. The arrows are on both and decide nothing.
///
/// On Windows, macOS and Linux Flutter hears no controller at all; one used
/// there comes through a mapper (Steam Input and the like) as a keyboard's
/// arrows and Enter, and is told from one only by
/// [ClientSettingsModel.keyboardWithArrowKeys].
abstract final class PadKeys {
  /// A key only a controller or a remote has.
  static bool fromController(KeyEvent event) {
    if (event.deviceType != ui.KeyEventDeviceType.keyboard) return true;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select) return true;
    final id = key.keyId;
    return id >= LogicalKeyboardKey.gameButton1.keyId && id <= LogicalKeyboardKey.gameButtonZ.keyId;
  }

  /// A key only a keyboard has: one that types, Enter, Tab. Pressed, the
  /// keyboard is what is in the user's hand, whatever came before.
  static bool fromKeyboard(KeyEvent event) {
    if (fromController(event)) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.tab) {
      return true;
    }
    final character = event.character;
    return character != null && character.isNotEmpty && character.runes.every((rune) => rune >= 0x20 && rune != 0x7f);
  }
}

/// The one answer to "does OK on a text field open the app's own keyboard",
/// and to where its settings are offered.
///
/// It is the input, not the device: a controller or a remote cannot type, so
/// it gets the app's keys on a computer as on a television; a computer's own
/// arrow keys come with letters, so OK there puts the caret in the field -
/// unless the user asked for the app's keys with the arrows too, for a
/// controller that comes in as a keyboard. A television's layout always gets
/// them (its remote may well send Enter). The system keyboard, when chosen,
/// wins everywhere.
abstract final class OnScreenKeyboardPolicy {
  /// Whether selecting a field opens the app's keyboard. [event] is the key
  /// that selects it, when there is one: it is heard before the layout
  /// catches up with it, and a gamepad's A after a keyboard's arrows is a
  /// controller's. With [watch] the caller is built again when the answer
  /// changes.
  static bool opens(BuildContext context, WidgetRef ref, {KeyEvent? event, bool watch = false}) {
    final layout = AdaptiveLayout.of(context);
    final controllerKey = event != null && PadKeys.fromController(event);
    if (layout.inputDevice != InputDevice.dPad && !controllerKey) return false;
    final (systemKeyboard, withArrows) = watch ? ref.watch(_choices) : ref.read(_choices);
    if (systemKeyboard) return false;
    if (layout.television || controllerKey) return true;
    if (event != null && PadKeys.fromKeyboard(event)) return withArrows;
    return AdaptiveLayout.padSourceOf(context) == PadSource.controller || withArrows;
  }

  static final _choices = clientSettingsProvider.select((value) => (value.useSystemIME, value.keyboardWithArrowKeys));

  /// Whether this device is one a controller or a remote can steer at all,
  /// so its keyboard settings are offered: a television, a computer, and a
  /// phone or tablet a controller has been used on this run (a Bluetooth
  /// keyboard's arrows are not one: it types). Not a pointer in hand right
  /// now hiding them: a computer's controller is put down for the mouse.
  static bool settingsApply(BuildContext context) {
    if (!SettingFields.systemKeyboard.appliesHere) return false;
    final layout = AdaptiveLayout.of(context);
    if (layout.television || _computer) return true;
    return AdaptiveLayout.padSourceOf(context) == PadSource.controller;
  }

  /// Whether "with the arrow keys too" is worth asking: where the arrows can
  /// be a keyboard's. A television's layout opens the keys anyway.
  static bool arrowKeysChoiceApplies(BuildContext context) =>
      settingsApply(context) && !AdaptiveLayout.of(context).television;

  static bool get _computer =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
        _ => false,
      };
}
