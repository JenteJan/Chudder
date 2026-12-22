import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';

import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';

/// The viewer's answer to [CastSubtitleQuestion].
enum CastSubtitleAnswer { draw, text, without }

const _textCodecs = {'srt', 'subrip', 'ass', 'ssa', 'vtt', 'webvtt', 'mov_text', 'text', 'ttml'};
const _styledCodecs = {'ass', 'ssa'};

extension SubtitleKind on SubStreamModel {
  /// Whether it can go beside the film as text; an image one (PGS, VobSub,
  /// DVB) cannot.
  bool get isText => _textCodecs.contains(codec.toLowerCase());

  /// Text with fonts and places of its own, which go when it is sent as text.
  bool get isStyled => _styledCodecs.contains(codec.toLowerCase());

  String get _titles => '$displayTitle $title'.toLowerCase();

  /// Whether the server's title says it carries the sounds as well, or only
  /// the foreign lines. The stream model keeps no flags of its own for these.
  bool get isSdh => RegExp(r'\bsdh\b|hearing|\bcc\b').hasMatch(_titles);
  bool get isForced => _titles.contains('forced');
  bool get isCommentary => _titles.contains('commentary');

  /// Whether a cast device this app feeds gets it as part of the picture;
  /// [styled] when subtitles keep their own look.
  bool isDrawnIn({required bool styled}) => index >= 0 && (!isText || (styled && isStyled));
}

/// The text subtitle that says what [picked] says: its language, and like it
/// the whole film or only the foreign lines. [all] is what the server has.
SubStreamModel? textSubtitleLike(SubStreamModel picked, Iterable<SubStreamModel> all) {
  final language = picked.language.toLowerCase();
  if (language.isEmpty || language == 'und' || language == 'unknown') return null;
  final same = all.where(
    (sub) =>
        sub.index >= 0 &&
        sub.isText &&
        sub.language.toLowerCase() == language &&
        sub.isForced == picked.isForced &&
        sub.isCommentary == picked.isCommentary,
  );
  return same.firstWhereOrNull((sub) => sub.isSdh == picked.isSdh) ?? same.firstOrNull;
}

/// What is asked when a subtitle would cost the picture: whether to show
/// [subtitle] all the same, or [text] instead.
@immutable
class CastSubtitleQuestion {
  const CastSubtitleQuestion({required this.itemId, required this.subtitle, this.text, this.losesHdr = false});

  final String itemId;
  final SubStreamModel subtitle;
  final SubStreamModel? text;
  final bool losesHdr;

  @override
  bool operator ==(Object other) =>
      other is CastSubtitleQuestion && other.itemId == itemId && other.subtitle.index == subtitle.index;

  @override
  int get hashCode => Object.hash(itemId, subtitle.index);
}

/// What becomes of the subtitle that is on.
enum CastSubtitleStep {
  /// As picked, in whichever way its kind goes.
  asPicked,

  /// The text subtitle like it instead.
  text,

  /// None, and nothing is asked.
  without,

  /// None until the viewer has answered.
  ask,
}

/// Whether [picked], which has to be drawn in, is worth a conversion of a
/// film that would otherwise keep its picture.
///
/// [byHand] when the viewer just picked it: then nothing else is shown in its
/// place without asking. [drawAnswer] is what they said of it earlier in this
/// cast.
CastSubtitleStep planDrawnSubtitle({
  required CastSubtitleChoice choice,
  required bool byHand,
  required bool hasText,
  bool? drawAnswer,
}) {
  if (choice == CastSubtitleChoice.alwaysShow || drawAnswer == true) return CastSubtitleStep.asPicked;
  if (byHand) return CastSubtitleStep.ask;
  if (choice == CastSubtitleChoice.keepQuality && hasText) return CastSubtitleStep.text;
  return drawAnswer == false ? CastSubtitleStep.without : CastSubtitleStep.ask;
}
