// A channel's own page and the guide of all channels: a week of programmes is
// built as it scrolls in, and a remote still reaches every one of them, down
// and back up; a programme's panel is there once it opens; and the cells the
// guide has scrolled past stand still.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:collection/collection.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/providers/items/channel_details_provider.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/details_screens/components/channel_program_item.dart';
import 'package:chudder/screens/live_tv/live_tv_guide.dart';

import '../dpad/dpad_walk.dart' show focusNodeIn;
import 'harness/screen_app.dart';

const _programmes = 200;

ChannelModel _channel() {
  final start = DateTime.now().subtract(const Duration(minutes: 30));
  return ChannelModel.fromBaseDto(
    const BaseItemDto(id: 'ch-0', name: 'Channel', type: BaseItemKind.tvchannel),
    null,
  ).copyChannelWith(
    programs: [
      for (var i = 0; i < _programmes; i++)
        ChannelProgram.fromBaseDto(
          BaseItemDto(
            id: '$i',
            channelId: 'ch-0',
            name: 'Programme $i',
            overview: 'About number $i.',
            startDate: start.add(Duration(hours: i)),
            endDate: start.add(Duration(hours: i + 1)),
          ),
          null,
        ),
    ],
  );
}

class _Guide extends ChannelDetails {
  @override
  ChannelModel? build(String id) => _channel();

  @override
  Future<void> fetchDetails(String id) async {}
}

/// Half an hour each, all day: what a real channel sends.
class _BusyChannels extends LiveTv {
  List<int> get minutes => List.filled(34, 30);

  @override
  Future<Map<String, List<ChannelProgram>>> fetchProgramsOf(List<ChannelModel> channels) async => {
    for (final channel in channels)
      channel.id: [
        for (final (i, length) in minutes.indexed)
          ChannelProgram.fromBaseDto(
            BaseItemDto(
              id: '${channel.id}-$i',
              channelId: channel.id,
              name: 'Programme $i',
              startDate: state.startDate.add(Duration(minutes: minutes.take(i).sum)),
              endDate: state.startDate.add(Duration(minutes: minutes.take(i).sum + length)),
            ),
            null,
          ),
      ],
  };
}

class _LongFilms extends _BusyChannels {
  @override
  List<int> get minutes => const [30, 240, 30, 30, 240, 30, 240, 60, 30];
}

void main() {
  renderScreen('channel page', sizes: [ScreenSize.tv], (r) async {
    await r.open('/dashboard', overrides: [channelDetailsProvider('ch-0').overrideWith(_Guide.new)]);
    await r.push(DetailsRoute(id: 'ch-0', item: _channel()));

    Finder about(int index) => find.textContaining('About number $index.', findRichText: true, skipOffstage: false);
    int? selected() => int.tryParse(
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ChannelProgramItem>()?.program.id ?? '',
    );
    Future<void> press(LogicalKeyboardKey key) async {
      await r.tester.sendKeyEvent(key);
      for (var i = 0; i < 4; i++) {
        await r.tester.pump(const Duration(milliseconds: 100));
      }
    }

    final built = find.byType(ChannelProgramItem, skipOffstage: false);
    expect(built, findsWidgets);
    expect(built.evaluate().length, lessThan(_programmes ~/ 2));
    expect(about(1), findsNothing, reason: 'its panel is closed');

    focusNodeIn(built.first).requestFocus();
    await r.tester.pump();
    expect(selected(), 0);
    await press(LogicalKeyboardKey.arrowDown);
    expect(about(1), findsWidgets, reason: 'the selected programme unfolds');
    expect(about(0), findsNothing, reason: 'and the one before it folds away');

    const far = 30;
    for (var i = 2; i <= far; i++) {
      await press(LogicalKeyboardKey.arrowDown);
      expect(selected(), i);
    }
    for (var i = far - 1; i >= 0; i--) {
      await press(LogicalKeyboardKey.arrowUp);
      expect(selected(), i);
    }
    await press(LogicalKeyboardKey.arrowUp);
    expect(selected(), isNull, reason: 'on to the buttons above the guide');
  });

  // Sixteen hours of them in every row, of which a television shows an hour or
  // two: the rest keep their place, for the remote and the layout, and are
  // filled in as they come near.
  renderScreen('guide cells far off', sizes: [ScreenSize.tvSmall], (r) async {
    await r.open('/libraries/live-tv?viewId=lib-livetv', overrides: [liveTvProvider.overrideWith(_BusyChannels.new)]);
    final guide = r.tester.widget<LiveTvGuide>(find.byType(LiveTvGuide)).horizontalScrollController;
    final cells = find.byWidgetPredicate((widget) => '${widget.runtimeType}' == '_ProgramCell', skipOffstage: false);
    final width = r.tester.view.physicalSize.width / r.tester.view.devicePixelRatio;
    bool filled(Element cell) =>
        collectAllElementsFrom(cell, skipOffstage: false).any((element) => element.widget is Text);

    void check(String when) {
      var away = 0;
      for (final cell in cells.evaluate()) {
        final box = cell.renderObject! as RenderBox;
        final left = box.localToGlobal(Offset.zero).dx;
        if (left < width && left + box.size.width > 48 && box.size.width >= 48) {
          expect(filled(cell), isTrue, reason: '$when: an empty cell in view, at $left');
        } else if (left > width * 2 && !filled(cell)) {
          away++;
        }
      }
      expect(away, greaterThan(20), reason: '$when: the far ones are built in full');
    }

    check('opened');
    // At once, as a jump along the ruler goes: filled in the same frame.
    guide.jumpTo(3000);
    await r.tester.pump();
    for (final cell in cells.evaluate()) {
      final box = cell.renderObject! as RenderBox;
      final left = box.localToGlobal(Offset.zero).dx;
      if (left > 200 && left < width && box.size.width >= 48) {
        expect(filled(cell), isTrue, reason: 'jumped: an empty cell in view, at $left');
      }
    }
  });

  // A film of four hours reaches over screens of the row: what comes after it
  // is far off, and still the next stop.
  renderScreen('guide walked with the remote', sizes: [ScreenSize.tvSmall], (r) async {
    await r.open('/libraries/live-tv?viewId=lib-livetv', overrides: [liveTvProvider.overrideWith(_LongFilms.new)]);
    final cells = find.byWidgetPredicate((widget) => '${widget.runtimeType}' == '_ProgramCell', skipOffstage: false);
    String? selected() {
      final cell = cells.evaluate().where((cell) {
        final primary = FocusManager.instance.primaryFocus?.context;
        var inside = false;
        primary?.visitAncestorElements((element) => !(inside = element == cell));
        return inside;
      }).firstOrNull;
      if (cell == null) return null;
      final words = [
        for (final element in collectAllElementsFrom(cell, skipOffstage: false))
          if (element.widget case Text(:final data?)) data,
      ];
      expect(words, isNotEmpty, reason: 'the selected cell is empty');
      return words.first;
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await r.tester.sendKeyEvent(key);
      for (var i = 0; i < 5; i++) {
        await r.tester.pump(const Duration(milliseconds: 100));
      }
    }

    focusNodeIn(cells.first).requestFocus();
    await r.tester.pump(const Duration(milliseconds: 400));
    await r.tester.pump();
    expect(selected(), 'Programme 0');
    await press(LogicalKeyboardKey.arrowRight);
    expect(selected(), 'Programme 1');
    // Two presses before the first is drawn, both onto far ones.
    await r.tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowRight);
    expect(selected(), 'Programme 3');
    for (var i = 4; i <= 7; i++) {
      await press(LogicalKeyboardKey.arrowRight);
      expect(selected(), 'Programme $i');
    }
    await press(LogicalKeyboardKey.arrowDown);
    expect(selected(), 'Programme 7', reason: 'down is the row below, at the same hour');
    for (var i = 6; i >= 0; i--) {
      await press(LogicalKeyboardKey.arrowLeft);
      expect(selected(), 'Programme $i');
    }
  });

  renderScreen('guide cells gone by', sizes: [ScreenSize.desktop], (r) async {
    await r.open('/libraries/live-tv?viewId=lib-livetv');
    final guide = r.tester.widget<LiveTvGuide>(find.byType(LiveTvGuide)).horizontalScrollController;
    // Past the last programme: every cell has gone by.
    expect(guide.position.maxScrollExtent, greaterThan(5100));
    guide.jumpTo(5000);
    await r.settle();

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if ('${element.widget.runtimeType}' == '_ProgramCell') rebuilt++;
    };
    try {
      for (var i = 1; i <= 20; i++) {
        guide.jumpTo(5000.0 + i * 4);
        await r.tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    // Room for the minute turning over, which draws the guide once.
    expect(rebuilt, lessThan(100));
  });
}
