import 'package:flutter/services.dart';

const _rowDigits = [
  LogicalKeyboardKey.digit0,
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

const _numpadDigits = [
  LogicalKeyboardKey.numpad0,
  LogicalKeyboardKey.numpad1,
  LogicalKeyboardKey.numpad2,
  LogicalKeyboardKey.numpad3,
  LogicalKeyboardKey.numpad4,
  LogicalKeyboardKey.numpad5,
  LogicalKeyboardKey.numpad6,
  LogicalKeyboardKey.numpad7,
  LogicalKeyboardKey.numpad8,
  LogicalKeyboardKey.numpad9,
];

/// The digit a key types, from the row above the letters or the numpad, or
/// null for any other key.
///
/// By the key rather than by its label: a numpad key's label is "Numpad 1",
/// which reads as no number at all, so a PIN typed on the numpad went nowhere.
int? digitOfKey(LogicalKeyboardKey key) {
  final row = _rowDigits.indexOf(key);
  if (row != -1) return row;
  final pad = _numpadDigits.indexOf(key);
  return pad != -1 ? pad : null;
}
