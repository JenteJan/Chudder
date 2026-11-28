import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/key_combinations.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

// Only use for actively checking if a shortcut is being changed
bool changingShortCut = false;

class KeyCombinationWidget extends StatelessWidget {
  final KeyCombination? currentKey;
  final KeyCombination defaultKey;
  final Function(KeyCombination value) onChanged;

  const KeyCombinationWidget({
    required this.currentKey,
    required this.defaultKey,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final comboKey = currentKey ?? defaultKey;
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 50),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              KeyListenerWidget(
                currentKey: comboKey,
                onChanged: (value) => onChanged(comboKey.setKeys(
                  value?.key,
                  modifier: value?.modifier,
                )),
              ),
              if (comboKey.key != null) ...[
                // The second key that does the same.
                Text(
                  context.localized.loginOr,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                ),
                KeyListenerWidget(
                  currentKey: comboKey.altSet,
                  onChanged: (value) => onChanged(comboKey.setKeys(
                    value?.key,
                    modifier: value?.modifier,
                    alt: true,
                  )),
                ),
              ],
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: LookIconButton(
                  iconSize: 20,
                  tooltip: context.localized.shortcutResetDefault,
                  onTap: currentKey == defaultKey || currentKey == null ? null : () => onChanged(defaultKey),
                  icon: const Icon(IconsaxPlusLinear.rotate_left),
                ),
              )
            ],
          ),
        ),
      ],
    );
  }
}

class KeyListenerWidget extends ConsumerStatefulWidget {
  final KeyCombination? currentKey;
  final Function(KeyCombination? value) onChanged;

  KeyListenerWidget({
    required this.currentKey,
    required this.onChanged,
    super.key,
  });

  @override
  KeyListenerWidgetState createState() => KeyListenerWidgetState();
}

class KeyListenerWidgetState extends ConsumerState<KeyListenerWidget> {
  final focusNode = FocusNode();
  final buttonFocus = FocusNode();
  bool _isListening = false;
  bool _showClearButton = false;
  LogicalKeyboardKey? _pressedKey;
  LogicalKeyboardKey? _pressedModifier;

  bool _isFocused = false;

  void setIsListening(bool value) {
    changingShortCut = value;
    _isListening = value;
    if (value) {
      focusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    changingShortCut = false;
    _isListening = false;
    _pressedKey = null;
    _pressedModifier = null;
    super.dispose();
  }

  void _startListening() {
    if (changingShortCut) return;
    setState(() {
      setIsListening(true);
      _pressedKey = null;
      _pressedModifier = null;
    });
  }

  void _stopListening() {
    setState(() {
      setIsListening(false);
      if (_pressedKey != null) {
        final newKeyComb = KeyCombination(
          key: _pressedKey!,
          modifier: _pressedModifier,
        );
        widget.onChanged(newKeyComb);
      }
      _pressedKey = null;
      _pressedModifier = null;
      buttonFocus.requestFocus();
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final videoHotKeys = ref.read(videoPlayerSettingsProvider.select((value) => value.currentShortcuts)).values;
    final clientHotKeys = ref.read(clientSettingsProvider.select((value) => value.currentShortcuts)).values;
    final activeHotKeys = [...videoHotKeys, ...clientHotKeys].toList();

    if (_isListening) {
      node.requestFocus();
      setState(() {
        if (event is KeyDownEvent) {
          if (KeyCombination.modifierKeys.contains(event.logicalKey)) {
            _pressedModifier = event.logicalKey;
          } else {
            final currentHotKey = KeyCombination(key: event.logicalKey, modifier: _pressedModifier);
            bool isExistingHotkey = activeHotKeys.any((element) {
              return element.containsSameSet(currentHotKey) && currentHotKey != widget.currentKey;
            });

            if (!isExistingHotkey) {
              _pressedKey = event.logicalKey;
              _stopListening();
            } else {
              if (context.mounted) {
                FladderSnack.show(context.localized.shortCutAlreadyAssigned(currentHotKey.label), context: context);
              }
              _stopListening();
            }
          }
        } else if (event is KeyUpEvent) {
          if (KeyCombination.modifierKeys.contains(event.logicalKey) && _pressedModifier == event.logicalKey) {
            _pressedModifier = null;
          } else if (_pressedKey == event.logicalKey) {
            _pressedKey = null;
          }
        }
      });
      return KeyEventResult.handled;
    } else {
      _pressedKey = null;
      _pressedModifier = null;
      return KeyEventResult.ignored;
    }
  }

  void showClearButton(bool value) {
    setState(() {
      _showClearButton = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentModifier = _pressedModifier ?? (widget.currentKey?.modifier);
    final currentKey = _pressedKey ?? widget.currentKey?.key;
    final currentHotKey = currentKey == null ? null : KeyCombination(key: currentKey, modifier: currentModifier);
    final look = ButtonLookData.of(context);
    final ink = Theme.of(context).colorScheme.onSurface;
    final lit = _isFocused && look.focusMark == FocusMark.light;
    final keycap = Focus(
      focusNode: focusNode,
      onKeyEvent: _handleKeyEvent,
      onFocusChange: (value) {
        setState(() {
          _isFocused = value;
        });
        if (value) {
          context.ensureVisible();
        }
      },
      child: MouseRegion(
        onEnter: (event) => showClearButton(true),
        onExit: (event) => showClearButton(false),
        child: ClipRRect(
          borderRadius: _keycapRadius,
          child: InkWell(
            focusNode: buttonFocus,
            canRequestFocus: false,
            onTap: _isListening ? _stopListening : _startListening,
            onSecondaryTap: () {
              setState(() {
                setIsListening(false);
                widget.onChanged(null);
              });
            },
            // A keycap in every look: a faint pane with a hairline, the
            // look's own focus mark (the ring, the glow, or lit). The theme's
            // tonal fill was mauve on mauve in classic and spotlight - the
            // keys read as plain text - and a purple tint in glass.
            child: LookFocusMark(
              visible: _isFocused,
              radius: _keycapRadius,
              child: Ink(
                decoration: BoxDecoration(
                  color: lit ? look.focusFill : ink.withValues(alpha: 0.08),
                  border: Border.all(color: lit ? Colors.transparent : ink.withValues(alpha: 0.18)),
                  borderRadius: _keycapRadius,
                ),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 125),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          spacing: 8,
                          children: [
                            if (_showClearButton && currentHotKey != null)
                              GestureDetector(
                                onTap: () {
                                  setIsListening(false);
                                  widget.onChanged(null);
                                },
                                child: Icon(
                                  IconsaxPlusLinear.trash,
                                  size: 17,
                                  color: lit ? look.focusContent : ink,
                                ),
                              ),
                            Text(
                              currentHotKey?.label ?? "+",
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: lit ? look.focusContent : ink,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      if (_isListening)
                        const Positioned.fill(
                          child: Opacity(
                            opacity: 0.25,
                            child: LinearProgressIndicator(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // An empty slot is a place to add another key: say so to the pointer
    // and to a screen reader.
    return currentHotKey == null ? Tooltip(message: context.localized.shortcutAddAlternative, child: keycap) : keycap;
  }

  static const _keycapRadius = BorderRadius.all(Radius.circular(6));
}
