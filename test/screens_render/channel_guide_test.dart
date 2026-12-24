// A channel's own page and the guide of all channels: a week of programmes is
// built as it scrolls in, and a remote still reaches every one of them, down
// and back up; a programme's panel is there once it opens; and the cells the
// guide has scrolled past stand still.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/providers/items/channel_details_provider.dart';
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
