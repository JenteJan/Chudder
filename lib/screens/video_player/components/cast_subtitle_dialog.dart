import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/profiles/cast_subtitle_plan.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_option_labels.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// Asks whether a subtitle is worth converting the film for; null when closed
/// without an answer.
Future<CastSubtitleAnswer?> showCastSubtitleDialog(BuildContext context, CastSubtitleQuestion question) =>
    showTvDialog<CastSubtitleAnswer>(
      context: context,
      builder: (context) => CastSubtitleDialog(question: question),
    );

class CastSubtitleDialog extends ConsumerWidget {
  const CastSubtitleDialog({required this.question, super.key});

  final CastSubtitleQuestion question;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.localized;
    final cultures = ref.watch(culturesProvider);

    // The film it is about is gone, or the cast is.
    void closeIfOver(bool over) {
      final route = ModalRoute.of(context);
      if (over && route != null && route.isActive) route.navigator?.removeRoute(route);
    }

    ref.listen(castProvider.select((state) => state.status), (_, status) {
      closeIfOver(status == CastConnectionStatus.idle || status == CastConnectionStatus.disconnecting);
    });
    ref.listen(playBackModel.select((model) => model?.item.id), (_, id) => closeIfOver(id != question.itemId));

    Widget row(CastSubtitleAnswer answer, IconData icon, String title, String subtitle, {bool autofocus = false}) =>
        LookActionRow(
          leading: Icon(icon),
          title: title,
          subtitle: subtitle,
          autofocus: autofocus,
          onTap: () => Navigator.of(context).pop(answer),
        );

    final text = question.text;
    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.subtitle),
      title: Text(l10n.castSubtitleAskTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.castSubtitleAskBody(
              '${trackLanguage(context, question.subtitle, cultures)} (${codecName(question.subtitle.codec)})',
            ),
          ),
          const SizedBox(height: 12),
          if (text != null)
            row(
              CastSubtitleAnswer.text,
              IconsaxPlusLinear.text,
              l10n.castSubtitleAskText('${trackLanguage(context, text, cultures)} (${codecName(text.codec)})'),
              l10n.castSubtitleKeepsPicture,
              autofocus: true,
            ),
          row(
            CastSubtitleAnswer.draw,
            IconsaxPlusLinear.arrow_2,
            l10n.castSubtitleAskDraw,
            question.losesHdr ? l10n.castSubtitleConvertsHdr : l10n.castSubtitleConverts,
            autofocus: text == null,
          ),
          row(
            CastSubtitleAnswer.without,
            IconsaxPlusLinear.eye_slash,
            l10n.castSubtitleAskWithout,
            l10n.castSubtitleKeepsPicture,
          ),
        ],
      ),
      actions: const [],
    );
  }
}
