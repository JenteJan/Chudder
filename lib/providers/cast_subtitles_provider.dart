import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/cast_subtitle_dialog.dart';
import 'package:chudder/util/item_base_model/loading_cards.dart';

/// Asks the viewer about a subtitle that would cost the picture; null when
/// closed without an answer, or with nowhere to ask.
///
/// A film started on the device it is cast to brings the question up while it
/// loads: it waits for the player's page, not to end up behind it.
final castSubtitleAskProvider = Provider<Future<CastSubtitleAnswer?> Function(CastSubtitleQuestion question)>(
  (ref) => (question) async {
    await LoadingCards.settled();
    if (ref.read(playBackModel)?.item.id != question.itemId) return null;
    final context = ref.read(routerProvider)?.navigatorKey.currentContext;
    if (context == null || !context.mounted) return null;
    return showCastSubtitleDialog(context, question);
  },
);
