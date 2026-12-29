import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';
import 'package:chudder/util/focus_helper.dart';
import 'package:chudder/util/input_handler.dart';

/// W puts the poster that is pointed at in Watch later or takes it out, L
/// opens the list of labels for it. Fixed keys, that give way to a shortcut
/// someone put on the same one.
class LabelKeys extends ConsumerStatefulWidget {
  const LabelKeys({required this.child, super.key});

  static const later = LogicalKeyboardKey.keyW;
  static const labels = LogicalKeyboardKey.keyL;

  final Widget child;

  @override
  ConsumerState<LabelKeys> createState() => _LabelKeysState();
}

class _LabelKeysState extends ConsumerState<LabelKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    final key = event.logicalKey;
    if (event is! KeyDownEvent || (key != LabelKeys.later && key != LabelKeys.labels)) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed || keys.isShiftPressed) return false;
    if (isEditableTextFocused() || KeyGuard.holdingFocus) return false;
    final taken = ref
        .read(clientSettingsProvider)
        .currentShortcuts
        .values
        .any((own) => (own.key == key && own.modifier == null) || (own.altKey == key && own.altModifier == null));
    if (taken) return false;
    final pointed = PosterImage.pointedAt();
    if (pointed == null) return false;
    final (at, item) = pointed;
    final target = LabelTarget.of(item);
    if (target == null) return false;
    if (key == LabelKeys.labels) {
      showLabelPicker(at, target);
    } else {
      toggleLabel(at, kWatchLaterId, target, inside: !ref.read(labelsProvider).contains(kWatchLaterId, target.id));
    }
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
