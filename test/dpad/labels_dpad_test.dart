// Labels by remote: the menu starts on Watch later and back again, the list
// to choose from, a label's page from its play button to its posters and the
// line under them, a card taken out from under the selection, and every
// button on the page with all labels.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_picker.dart';
import 'package:chudder/screens/labels/label_row.dart';
import 'package:chudder/screens/labels/label_screen.dart';
import 'package:chudder/screens/labels/labels_screen.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/screens/shared/media/components/poster_image.dart';
import 'package:chudder/widgets/shared/subtle_icon_button.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';

import '../screens_render/harness/screen_app.dart';
import 'dpad_walk.dart';

const _tv = [ScreenSize.tvSmall];

LabelsNotifier _labels(ScreenRender r) => r.container.read(labelsProvider.notifier);
bool _has(ScreenRender r, String label, String item) => r.container.read(labelsProvider).contains(label, item);

T? _around<T extends Widget>() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<T>();

Future<void> _hold(ScreenRender r) async {
  await r.tester.sendKeyDownEvent(LogicalKeyboardKey.select);
  await r.tester.pump(const Duration(milliseconds: 700));
  await r.tester.sendKeyUpEvent(LogicalKeyboardKey.select);
  await r.settle();
}

void main() {
  renderScreen('labels by remote: a page, its cards and their menu', sizes: _tv, (r) async {
    await r.open('/dashboard');
    _labels(r).setItems(kWatchLaterId, [
      for (final i in const [0, 1, 2, 3, 4, 5]) 'movie-$i',
    ], inside: true);
    await r.settle();
    await r.push(LabelRoute(labelId: kWatchLaterId));
    await r.settle();
    expect(find.byType(LabelScreen), findsOneWidget);
    expect(_around<SubtleIconButton>()?.icon, IconsaxPlusLinear.shuffle, reason: 'it opens on all of it, mixed');

    // Down: the row that lays out the grid, then the grid.
    for (var i = 0; i < 4 && _around<PosterImage>() == null; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    expect(_around<PosterImage>(), isNotNull, reason: 'down reaches the posters');
    final first = _around<PosterImage>()!.poster.id;

    // The menu opens on Watch later; pressing it takes the film out and the
    // selection stays among the posters.
    await _hold(r);
    expect(_around<LookActionRow>()?.title, 'Watch later');
    await press(r, LogicalKeyboardKey.select);
    await r.settle();
    expect(_has(r, kWatchLaterId, first), isFalse);
    final now = _around<PosterImage>();
    expect(now, isNotNull, reason: 'the selection is on a poster still, not on ${FocusManager.instance.primaryFocus}');
    expect(now!.poster.id, isNot(first));

    // And under the posters, what was watched.
    for (var i = 0; i < 6; i++) {
      await press(r, LogicalKeyboardKey.arrowDown);
    }
    await press(r, LogicalKeyboardKey.select);
    expect(find.byType(LabelScreen), findsOneWidget);
    // All the way back up, past the posters to the title for today.
    for (var i = 0; i < 10 && _around<PosterImage>() == null; i++) {
      await press(r, LogicalKeyboardKey.arrowUp);
    }
    await press(r, LogicalKeyboardKey.arrowUp, 2);
    for (var i = 0; i < 3 && _around<MediaPlayButton>() == null; i++) {
      await press(r, LogicalKeyboardKey.arrowLeft);
    }
    expect(_around<MediaPlayButton>(), isNotNull, reason: 'and back to play');
  });

  renderScreen('labels by remote: the list to choose from', sizes: _tv, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    await r.settle();
    await r.push(const LabelsRoute());
    showLabelPicker(r.tester.element(find.byType(LabelsScreen)), const LabelTarget(id: 'movie-1', name: 'Film'));
    await r.settle();
    expect(_around<LookChoiceRow>()?.title, 'Watch later', reason: 'on the labels, not on the keyboard');
    await press(r, LogicalKeyboardKey.select);
    expect(_has(r, kWatchLaterId, 'movie-1'), isTrue);
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.select);
    expect(_has(r, kids, 'movie-1'), isTrue);
    expect(find.byType(LabelPicker), findsOneWidget, reason: 'it stays for the next one');
    // A suggested one, and then everything in it can be reached.
    await press(r, LogicalKeyboardKey.arrowDown);
    await press(r, LogicalKeyboardKey.select);
    expect(r.container.read(labelsProvider).labels, hasLength(3));
    expect(r.container.read(labelsProvider).labelsOf('movie-1'), hasLength(3));
    expect((await walkDpad(r.tester)).unreached(find.byType(LabelPicker)), isEmpty);
  });

  renderScreen('labels by remote: all of them', sizes: _tv, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    _labels(r).setItems(kids, ['movie-0', 'movie-1'], inside: true);
    _labels(r).delete(_labels(r).create('Gone'));
    await r.settle();
    await r.push(const LabelsRoute());
    await r.settle();
    expect((await walkDpad(r.tester)).unreached(find.byType(LabelsScreen)), isEmpty);
  });

  renderScreen('labels by remote: the last card of a row on Home', sizes: _tv, (r) async {
    await r.open('/dashboard');
    final kids = _labels(r).create('Kids');
    _labels(r).setItems(kids, ['movie-0', 'movie-1'], inside: true);
    await r.settle();
    expect(await r.scrollTo(find.byType(LabelRow)), isTrue);
    final card = find.descendant(of: find.byType(LabelRow), matching: find.byType(PosterImage));
    focusNodeIn(card.first).requestFocus();
    await r.settle();
    for (final left in const [1, 0]) {
      await _hold(r);
      for (var i = 0; i < 4 && _around<LookActionRow>()?.title != 'Remove from Kids'; i++) {
        await press(r, LogicalKeyboardKey.arrowDown);
      }
      expect(_around<LookActionRow>()?.title, 'Remove from Kids');
      await press(r, LogicalKeyboardKey.select);
      await r.settle();
      expect(r.container.read(labelsProvider).contents(kids), hasLength(left));
      expect(_around<PosterImage>(), isNotNull, reason: 'the selection stays on the page, $left left');
    }
    expect(find.byType(LabelRow), findsNothing);
  });
}
