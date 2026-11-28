import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:square_progress_indicator/square_progress_indicator.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class BannerPlayButton extends ConsumerWidget {
  final ItemBaseModel item;
  const BannerPlayButton({super.key, required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const size = 48.0;
    final look = ButtonLookData.of(context);
    // The look's button corner, a circle where the look's buttons are pills;
    // the progress runs round the same shape.
    final radius = look.pill ? size / 2 : look.buttonRadius;
    return Align(
      alignment: Alignment.bottomRight,
      child: Opacity(
        opacity: 0.9,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LookButton(
            role: LookRole.secondary,
            overMedia: true,
            width: size,
            height: size,
            padding: EdgeInsets.zero,
            radius: BorderRadius.circular(radius),
            onTap: () => item.play(context, ref),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: SquareProgressIndicator(
                    value: item.userData.progress / 100,
                    borderRadius: radius,
                    strokeWidth: 6,
                    strokeAlign: SquareStrokeAlign.inside,
                    strokeCap: StrokeCap.round,
                    color: look.primaryFill,
                  ),
                ),
                const ChudderPlayIcon(size: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
