import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

class ExpandingText extends ConsumerStatefulWidget {
  final String text;
  final bool showTitle;
  final Function(bool onFocus)? onFocusChange;
  final bool disableBottomButton;
  const ExpandingText({
    required this.text,
    this.showTitle = true,
    this.disableBottomButton = false,
    this.onFocusChange,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ExpandingTextState();
}

class _ExpandingTextState extends ConsumerState<ExpandingText> {
  bool expanded = false;

  void toggleState() {
    setState(() {
      expanded = !expanded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDpad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    final useFlatButton = isDpad || widget.disableBottomButton;
    final int maxLength = 200;
    // Counted on the words it shows, not on its marks and tags.
    final bool canExpand = (OverviewReading.plain(widget.text).length - maxLength) > maxLength * 0.1;
    return FlatButton(
      // Only something to select when there is something to do: a short
      // summary used to take the selection on a pad with nothing to press.
      onTap: canExpand && useFlatButton ? toggleState : null,
      // Room round the words inside the mark, the text staying in line with
      // the rest of the page.
      focusOutset: const EdgeInsets.all(8),
      onFocusChange: widget.onFocusChange ??
          (value) {
            if (value) {
              context.ensureVisible();
            }
          },
      child: AnimatedSize(
        duration: const Duration(milliseconds: 250),
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // The same heading every row on the page has: bold, with the
            // row header's small gap under it.
            if (widget.showTitle)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  context.localized.overview,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            // All of it when open. Folded, the cut is made in what it shows:
            // cut in the source, it split a Markdown mark or an HTML tag and
            // showed the broken half.
            SafeHtml.overview(
              widget.text,
              maxLength: expanded || !canExpand ? null : maxLength,
              ellipsis: ' ....',
              textStyle: Theme.of(context).textTheme.bodyLarge,
            ),
            if (canExpand && !useFlatButton)
              Transform.translate(
                offset: const Offset(-10, 0),
                child: LookButton(
                  role: LookRole.plain,
                  onTap: toggleState,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      Text(expanded ? context.localized.showLess : context.localized.showMore),
                      Icon(expanded ? IconsaxPlusLinear.arrow_up_1 : IconsaxPlusLinear.arrow_down),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
