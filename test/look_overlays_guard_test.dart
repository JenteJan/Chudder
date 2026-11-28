// Every dialog, sheet and menu of the app is the look's panel (LookPanel,
// LookDialog / LookAlertDialog, LookSheet, showLookMenu / LookMenuButton /
// showItemActions). Material's own can't frost, so in glass they are a
// nearly solid slab. This reads lib/ for them and fails on any outside the
// shared Look widgets and the deliberate exceptions listed here, so a new
// one can't slip back in.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What is looked for: a name, and the code that makes one.
final Map<String, RegExp> _raw = {
  'AlertDialog': RegExp(r'(?<![\w.])AlertDialog(\.adaptive)?\s*\('),
  'SimpleDialog': RegExp(r'(?<![\w.])SimpleDialog\s*\('),
  'Dialog': RegExp(r'(?<![\w.])Dialog\s*\('),
  'Dialog.fullscreen': RegExp(r'(?<![\w.])Dialog\.fullscreen\s*\('),
  'showMenu': RegExp(r'(?<![\w.])showMenu\s*[<(]'),
  'PopupMenuButton': RegExp(r'(?<![\w.])PopupMenuButton\s*[<(]'),
  'MenuAnchor': RegExp(r'(?<![\w.])MenuAnchor\s*[<(]'),
  'DropdownButton': RegExp(r'(?<![\w.])DropdownButton(FormField)?\s*[<(]'),
  'DropdownMenu': RegExp(r'(?<![\w.])DropdownMenu\s*[<(]'),
  'showModalBottomSheet': RegExp(r'(?<![\w.])showModalBottomSheet\s*[<(]'),
  'showDatePicker': RegExp(r'(?<![\w.])show(Date|DateRange|Time)Picker\s*[<(]'),
  'showAboutDialog': RegExp(r'(?<![\w.])showAboutDialog\s*[<(]'),
  'showLicensePage': RegExp(r'(?<![\w.])showLicensePage\s*[<(]'),
  'Cupertino': RegExp(
    r'(?<![\w.])(CupertinoAlertDialog|CupertinoActionSheet|showCupertinoDialog|showCupertinoModalPopup)\s*[<(]',
  ),
};

/// The ones that are meant, by file: how many of each, and why.
const Map<String, Map<String, int>> _allowed = {
  // The shared Look widgets themselves.
  'lib/widgets/shared/look_panel.dart': {'Dialog': 1}, // LookDialog is a see-through Dialog round a LookPanel.
  'lib/widgets/shared/look_menu.dart': {'showMenu': 1}, // classic and spotlight keep Material's menu, their panel.
  'lib/widgets/shared/modal_bottom_sheet.dart': {'showModalBottomSheet': 1}, // the route under every LookSheet.
  // Full-screen pages opened as dialogs, not panels floating over the app:
  // nothing round them to frost, and a whole-screen blur would be redone
  // with every frame of what they show.
  'lib/screens/shared/adaptive_dialog.dart': {'Dialog.fullscreen': 1}, // a phone's full page; a LookDialog above it.
  'lib/screens/book_viewer/book_viewer_screen.dart': {'Dialog.fullscreen': 1}, // the reader.
  'lib/screens/settings/widgets/subtitle_editor.dart': {'Dialog.fullscreen': 1}, // the live subtitle preview.
  // The error logs: a full page too, kept on Material's plainest surface,
  // with no frost to fail, as it is read when something has gone wrong.
  'lib/screens/crash_screen/crash_screen.dart': {'Dialog.fullscreen': 1},
  // Overlays of their own that no route can frost; styled with
  // LookPanel.anchorMenuStyle (the pane without the blur over video).
  'lib/widgets/navigation_scaffold/components/shared/player_bar_shared.dart': {
    'MenuAnchor': 1, // above the router, where no Navigator is for a route.
  },
  'lib/screens/metadata/edit_item.dart': {'DropdownMenu': 1}, // a type-to-filter field.
  // Material's calendar and the licence page: no surface of theirs to swap.
  'lib/widgets/shared/adaptive_date_picker.dart': {'showDatePicker': 1},
  'lib/screens/metadata/edit_screens/edit_fields.dart': {'showDatePicker': 1},
  'lib/screens/settings/about_settings_page.dart': {'showLicensePage': 1},
};

/// [source] without its comments, so a doc line naming a widget is not one.
String _code(String source) => source
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('//'))
    .map((line) => line.replaceFirst(RegExp(r'\s//\s.*$'), ''))
    .join('\n');

void main() {
  test('no raw Material dialog, sheet or menu outside the Look widgets', () {
    final found = <String, Map<String, int>>{};
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where((file) => !RegExp(r'\.(g|gr|freezed|mapper|mapped)\.dart$').hasMatch(file.path))
        .where((file) => !file.path.replaceAll('\\', '/').startsWith('lib/jellyfin/'))
        .where((file) => !file.path.replaceAll('\\', '/').startsWith('lib/l10n/'));
    for (final file in files) {
      final path = file.path.replaceAll('\\', '/');
      final code = _code(file.readAsStringSync());
      for (final MapEntry(key: name, value: pattern) in _raw.entries) {
        final count = pattern.allMatches(code).length;
        if (count > 0) (found[path] ??= {})[name] = count;
      }
    }

    final problems = <String>[];
    for (final MapEntry(key: path, value: kinds) in found.entries) {
      for (final MapEntry(key: name, value: count) in kinds.entries) {
        final allowed = _allowed[path]?[name] ?? 0;
        if (count > allowed) {
          problems.add('$path: $count x $name${allowed > 0 ? ' (allowed $allowed)' : ''}');
        }
      }
    }
    expect(
      problems,
      isEmpty,
      reason:
          'Use the Look widgets: LookAlertDialog / LookDialog / showLookConfirm for a dialog, '
          'showLookModalBottomSheet + LookSheet for a sheet, LookMenuButton / showItemActions / '
          'showLookMenu for a menu. Only a deliberate exception goes in _allowed, with its reason.',
    );

    // An exception that is gone is taken off the list, so it can't cover a
    // new one later.
    final stale = <String>[
      for (final MapEntry(key: path, value: kinds) in _allowed.entries)
        for (final MapEntry(key: name, value: count) in kinds.entries)
          if ((found[path]?[name] ?? 0) < count) '$path: $name',
    ];
    expect(stale, isEmpty, reason: 'allowed but no longer there: take them off _allowed');
  });
}
