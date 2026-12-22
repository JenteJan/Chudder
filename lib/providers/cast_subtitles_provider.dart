import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/screens/video_player/components/cast_subtitle_dialog.dart';

/// Asks the viewer about a subtitle that would cost the picture; null when
/// closed without an answer, or with nowhere to ask.
final castSubtitleAskProvider = Provider<Future<CastSubtitleAnswer?> Function(CastSubtitleQuestion question)>(
  (ref) => (question) async {
    final context = ref.read(routerProvider)?.navigatorKey.currentContext;
    if (context == null || !context.mounted) return null;
    return showCastSubtitleDialog(context, question);
  },
);
