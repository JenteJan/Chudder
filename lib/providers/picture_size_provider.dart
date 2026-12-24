import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/video_player_provider.dart';

/// Whether the film playing was pinched to fill the screen (true) or to be
/// whole (false); null follows the setting. The next film starts from the
/// setting again.
final pictureFilledProvider = NotifierProvider<PictureFilled, bool?>(PictureFilled.new);

class PictureFilled extends Notifier<bool?> {
  @override
  bool? build() {
    var film = ref.read(playBackModel)?.item.id;
    ref.listen(playBackModel.select((model) => model?.item.id), (_, next) {
      // Nothing for a moment is a film loading again, not another one.
      if (next == null || next == film) return;
      film = next;
      state = null;
    });
    return null;
  }

  void pinched({required bool filled}) => state = filled;

  void clear() => state = null;
}
