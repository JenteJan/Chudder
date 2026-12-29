import 'package:flutter/material.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/providers/settings/subtitle_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/widget_extensions.dart';
import 'package:chudder/widgets/shared/fladder_slider.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

Future<void> showSubtitleControls({
  required BuildContext context,
  String? label,
}) async {
  // By its button under a mouse, the picture left in view around it.
  final anchor = anchorForSurface(context);
  if (anchor != null) {
    await showAnchoredSurface<void>(
      context: context,
      anchor: anchor,
      width: 440,
      maxHeight: 640,
      builder: (context) => Material(
        type: MaterialType.transparency,
        child: TvDialogSurface(child: VideoSubtitleControls(label: label)),
      ),
    );
    return;
  }
  await showDialog(
    context: context,
    barrierColor: ModalScrim.seeThrough(context),
    // No dialog surface of Material's: the controls draw their own panel,
    // which clears while a slider is dragged so the subtitle shows over the
    // picture.
    builder: (context) => TvDialogFrame(
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
            child: Material(
              type: MaterialType.transparency,
              child: TvDialogSurface(
                child: VideoSubtitleControls(label: label),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return;
}

class VideoSubtitleControls extends ConsumerStatefulWidget {
  final String? label;
  const VideoSubtitleControls({this.label, super.key});

  /// A form's width: on a wide window the labels and their controls stay
  /// together, where the swatches had spread across a thousand pixels.
  static const double maxWidth = 720;

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _VideoSubtitleControlsState();
}

class _VideoSubtitleControlsState extends ConsumerState<VideoSubtitleControls> {
  late final lastSettings = ref.read(subtitleSettingsProvider);
  final controller = ScrollController();

  Key? activeKey;

  bool showPartial = true;
  bool hideControls = false;

  void setOpacity(Key? key) => setState(() {
        activeKey = key;
        showPartial = !(activeKey != null);
      });

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subSettings = ref.watch(subtitleSettingsProvider);
    final provider = ref.read(subtitleSettingsProvider.notifier);
    // Android's own player draws one edge, in a width of its own: the
    // outline, or without one the shadow.
    final nativePlayer = ref.watch(
      videoPlayerSettingsProvider.select((value) => value.wantedPlayer == PlayerOptions.nativePlayer),
    );
    final outlined = subSettings.outlineColor.a > 0;
    final controlsHidden = hideControls ? false : showPartial;
    final localized = context.localized;
    final percent = NumberFormat.percentPattern(Localizations.localeOf(context).toString());

    // While a slider is dragged only it stays up, so the subtitle shows over
    // the picture as it will look.
    bool shown(Key key) => activeKey == null ? controlsHidden : activeKey == key;

    Widget slider(
      Key key, {
      required IconData icon,
      required String label,
      required String value,
      required double current,
      required double min,
      required double max,
      int? divisions,
      required ValueChanged<double> onChanged,
    }) =>
        _StyleRow(
          icon: icon,
          label: label,
          value: value,
          child: FladderSlider(
            min: min,
            max: max,
            divisions: divisions,
            value: current.clamp(min, max),
            onChangeStart: (_) => setOpacity(key),
            onChangeEnd: (_) => setOpacity(null),
            onChanged: onChanged,
          ),
        ).addVisiblity(shown(key));

    // Left-aligned on one grid: spread across the row, a row of four and a
    // row of five had no column in common.
    Widget swatches({required IconData icon, required String label, required List<Widget> children}) => _StyleRow(
          icon: icon,
          label: label,
          child: Wrap(spacing: 12, runSpacing: 12, children: children),
        ).addVisiblity(controlsHidden);

    const colours = [Colors.white, Colors.yellow, Colors.black, Colors.grey];

    final rows = <Widget>[
      // The weight's three choices, as wide as their words.
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<FontWeight>(
          showSelectedIcon: false,
          multiSelectionEnabled: false,
          segments: [
            ButtonSegment(
              label: Text(localized.light, style: const TextStyle(fontWeight: FontWeight.w100)),
              value: FontWeight.w100,
            ),
            ButtonSegment(
              label: Text(localized.normal, style: const TextStyle(fontWeight: FontWeight.w500)),
              value: FontWeight.normal,
            ),
            ButtonSegment(
              label: Text(localized.bold, style: const TextStyle(fontWeight: FontWeight.w900)),
              value: FontWeight.bold,
            ),
          ],
          selected: {subSettings.fontWeight},
          onSelectionChanged: (p0) => provider.setFontWeight(p0.first),
        ),
      ).addVisiblity(controlsHidden),
      slider(
        const Key('fontSize'),
        icon: Icons.format_size_rounded,
        label: localized.fontSize,
        value: localized.subtitleStylePixels(subSettings.fontSize.round()),
        current: subSettings.fontSize,
        min: 8,
        max: 160,
        onChanged: (value) => provider.setFontSize(value.ceilToDouble()),
      ),
      slider(
        const Key('verticalOffset'),
        icon: Icons.height_rounded,
        label: localized.heightOffset,
        value: percent.format(subSettings.verticalOffset),
        current: subSettings.verticalOffset,
        min: 0,
        max: 1,
        divisions: 80,
        onChanged: (value) => provider.setVerticalOffset(value),
      ),
      swatches(
        icon: Icons.color_lens_rounded,
        label: localized.fontColor,
        children: [
          for (final colour in colours)
            _Swatch(colour: colour, selected: subSettings.color == colour, onTap: () => provider.setSubColor(colour)),
        ],
      ),
      swatches(
        icon: Icons.border_color_rounded,
        label: localized.outlineColor,
        children: [
          for (final colour in colours)
            _Swatch(
              colour: colour,
              selected: subSettings.outlineColor == colour.withValues(alpha: 0.85),
              onTap: () => provider.setOutlineColor(colour.withValues(alpha: 0.85)),
            ),
          // No outline.
          _Swatch(
            colour: Colors.white,
            selected: subSettings.outlineColor.a == 0,
            onTap: () => provider.setOutlineColor(Colors.transparent),
            child: const Icon(Icons.disabled_by_default_outlined, color: Colors.red),
          ),
        ],
      ),
      if (!nativePlayer)
        slider(
          const Key('outlineSize'),
          icon: Icons.border_style,
          label: localized.outlineSize,
          value: localized.subtitleStylePixels(subSettings.outlineSize.round()),
          current: subSettings.outlineSize,
          min: 1,
          max: 24,
          divisions: 23,
          onChanged: (value) => provider.setOutlineThickness(value),
        ),
      slider(
        const Key('backGroundOpacity'),
        icon: Icons.square_rounded,
        label: localized.backgroundOpacity,
        value: percent.format(subSettings.backGroundColor.a),
        current: subSettings.backGroundColor.a,
        min: 0,
        max: 1,
        divisions: 20,
        onChanged: (value) => provider.setBackGroundOpacity(value),
      ),
      swatches(
        icon: Icons.format_color_fill_rounded,
        label: localized.backgroundColor,
        children: [
          for (final colour in colours)
            _Swatch(
              colour: colour,
              selected: subSettings.backGroundColor.withValues(alpha: 1) == colour,
              onTap: () => provider.setBackgroundColor(colour),
            ),
        ],
      ),
      if (!nativePlayer || !outlined)
        slider(
          const Key('shadowSlider'),
          icon: Icons.blur_circular_rounded,
          label: localized.shadow,
          value: percent.format(subSettings.shadow),
          current: subSettings.shadow,
          min: 0,
          max: 1,
          divisions: 20,
          onChanged: (value) => provider.setShadowIntensity(value),
        ),
    ];

    final titleShown = activeKey == null ? controlsHidden : activeKey == const Key('title');
    // Glass is the player's pane - see-through, the hairline round it, no
    // live blur over the picture; the other looks keep their see-through
    // surface. Only the colours fade while a slider is held.
    final scheme = Theme.of(context).colorScheme;
    final look = ButtonLookData.of(context).look;
    final glass = look == ButtonLook.glass;
    final hairline = LookPanel.hairlineFor(look, scheme);
    final fill = glass ? LookPanel.unblurredFillFor(look, scheme) : scheme.surfaceContainer.withValues(alpha: 0.8);
    return AnimatedContainer(
      width: VideoSubtitleControls.maxWidth,
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.9),
      duration: const Duration(milliseconds: 250),
      decoration: BoxDecoration(
        borderRadius: glass ? LookPanel.radiusFor(look) : BorderRadius.circular(16),
        color: controlsHidden ? fill : fill.withValues(alpha: 0),
        border: hairline == BorderSide.none
            ? null
            : Border.fromBorderSide(
                controlsHidden ? hairline : hairline.copyWith(color: hairline.color.withValues(alpha: 0)),
              ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The title on the left; the see-the-picture switch and the close
            // at the end of its line, where every panel keeps its tools.
            Row(
              spacing: 4,
              children: [
                Expanded(
                  child: Text(
                    widget.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LookPanel.titleStyle(context),
                  ).addVisiblity(titleShown),
                ),
                LookIconButton(
                  tooltip: localized.subtitleStyleShowPicture,
                  selected: hideControls,
                  onTap: () => setState(() => hideControls = !hideControls),
                  icon: Icon(hideControls ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                ),
                if (widget.label?.isNotEmpty == true)
                  LookCloseButton(onTap: () => context.maybePop()).addVisiblity(titleShown),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: IgnorePointer(
                ignoring: !controlsHidden,
                child: Scrollbar(
                  thumbVisibility: controlsHidden,
                  controller: controller,
                  child: SingleChildScrollView(
                    controller: controller,
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: rows.addPadding(const EdgeInsets.symmetric(vertical: 10)).addInBetween(const Divider()),
                    ),
                  ),
                ),
              ),
            ),
            // The two ways back together at the end, as a form's buttons are.
            Padding(
              padding: const EdgeInsets.only(top: 12, right: 8),
              // Under each other where a phone or a long language leaves no room.
              child: OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                overflowSpacing: 8,
                children: [
                  LookButton(
                    role: LookRole.plain,
                    onTap: subSettings != lastSettings ? () => provider.resetSettings(value: lastSettings) : null,
                    child: Text(localized.clearChanges),
                  ),
                  LookButton(
                    role: LookRole.secondary,
                    autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                    onTap: () => provider.resetSettings(),
                    child: Text(localized.useDefaults),
                  ),
                ],
              ),
            ).addVisiblity(controlsHidden),
          ],
        ),
      ),
    );
  }
}

/// One setting of the subtitle look: its icon and name on the left, its value
/// on the right, the control under them.
class _StyleRow extends StatelessWidget {
  const _StyleRow({required this.icon, required this.label, required this.child, this.value});

  final IconData icon;
  final String label;
  final String? value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          spacing: 10,
          children: [
            Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
            Expanded(
              child: Text(label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            ),
            if (value case final value?)
              Text(
                value,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
        child,
      ],
    );
  }
}

/// A colour to pick: the sample itself is the button, in the look's corners
/// so the focus ring follows it, and the colour in use carries a mark (there
/// was none, so nothing said which one was set).
class _Swatch extends StatelessWidget {
  const _Swatch({required this.colour, required this.selected, required this.onTap, this.child});

  final Color colour;
  final bool selected;
  final VoidCallback onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(ButtonLookData.of(context).pill ? 999 : 8);
    return FocusButton(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        height: 36,
        width: 36,
        decoration: BoxDecoration(
          color: colour,
          borderRadius: radius,
          border: Border.all(
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: 0.2),
            width: selected ? 3 : 1,
          ),
        ),
        // A tick as well as the border: glass's accent is white, and a white
        // border round the white sample said nothing.
        child: child ??
            (selected
                ? Icon(
                    Icons.check_rounded,
                    size: 20,
                    color: colour.computeLuminance() > 0.4 ? Colors.black : Colors.white,
                  )
                : null),
      ),
    );
  }
}
