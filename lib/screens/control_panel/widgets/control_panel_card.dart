import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class ControlPanelCard extends StatelessWidget {
  final String? title;
  final Function()? onTapTitle;
  final Widget child;
  final bool navigationChild;
  const ControlPanelCard({
    this.title,
    this.onTapTitle,
    required this.child,
    this.navigationChild = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) ...[
          SettingsListGroupTitle(
            label: ExcludeFocusTraversal(
              excluding: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
              child: Builder(builder: (context) {
                final heading = DefaultTextStyle(
                  style: Theme.of(context).textTheme.titleMedium!.copyWith(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                  child: SettingsLabelDivider(label: title ?? ""),
                );
                // A title that leads somewhere is the look's plain button; one
                // that does not is only words, not a dimmed button.
                if (onTapTitle == null) return Align(alignment: Alignment.centerLeft, child: heading);
                // Its words in line with the other cards' titles: the
                // button's own padding stands out to the left of them.
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Transform.translate(
                    offset: Offset(Directionality.of(context) == TextDirection.rtl ? 8 : -8, 0),
                    child: LookButton(
                      role: LookRole.plain,
                      height: null,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      onTap: onTapTitle,
                      onFocusChanged: (value) {
                        if (value) context.ensureVisible();
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          heading,
                          const Icon(IconsaxPlusLinear.arrow_right_3, size: 14),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
        // The button inside the card's own shape, so the remote's ring runs
        // round the card's corners (square under its title, 24 below) instead
        // of a 12 px box four pixels outside it.
        SettingsListChild(
          isLast: true,
          child: FocusButton(
            onTap: navigationChild && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad
                ? onTapTitle ?? () {}
                : null,
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(24)),
            onFocusChanged: (value) {
              if (value) {
                context.ensureVisible();
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Material(
                color: Colors.transparent,
                textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                child: child,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
