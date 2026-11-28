import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// "Button style" in the client settings: the three looks side by side (one
/// above the other on a phone), each a small live sample of itself - the real
/// buttons, drawn in that look - so the choice is made by seeing it rather
/// than by reading about it.
class ButtonLookPicker extends ConsumerWidget {
  const ButtonLookPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(clientSettingsProvider.select((value) => value.buttonLook));
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Text(context.localized.buttonLook, style: theme.textTheme.titleMedium),
          Text(
            context.localized.buttonLookDesc,
            style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.65)),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            final cards = [
              for (final look in ButtonLook.values)
                _LookCard(
                  look: look,
                  selected: look == current,
                  onTap: () => ref.read(clientSettingsProvider.notifier).setButtonLook(look),
                ),
            ];
            // Side by side wherever three samples fit with room for their
            // words; stacked on a phone and a narrow pane, where three cards
            // of 150 px wrapped each description to four lines.
            if (constraints.maxWidth < 720) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: cards);
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [for (final card in cards) Expanded(child: card)],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _LookCard extends StatelessWidget {
  const _LookCard({required this.look, required this.selected, required this.onTap});

  final ButtonLook look;
  final bool selected;
  final VoidCallback onTap;

  static const _radius = BorderRadius.all(Radius.circular(20));

  /// Each sample's theme, worked out once per app theme rather than on every
  /// build of the settings page.
  static final _previews = Expando<Map<ButtonLook, ThemeData>>('ButtonLookPreviews');

  /// The app's theme drawn in [look]. Glass takes the accent out of the
  /// scheme's primary (it is white there), so with glass chosen the other
  /// two samples get it back from the scheme's fixed tones, or they showed
  /// glass's white Play.
  static ThemeData previewTheme(ThemeData theme, ButtonLook look) =>
      (_previews[theme] ??= {}).putIfAbsent(look, () {
        var base = theme;
        final current = theme.extension<ButtonLookData>()?.look ?? ButtonLook.classic;
        if (current == ButtonLook.glass && look != ButtonLook.glass) {
          final scheme = theme.colorScheme;
          final dark = scheme.brightness == Brightness.dark;
          base = theme.copyWith(
            colorScheme: scheme.copyWith(
              primary: dark ? scheme.primaryFixedDim : scheme.onPrimaryFixedVariant,
              onPrimary: dark ? scheme.onPrimaryFixed : scheme.primaryFixed,
              surfaceTint: dark ? scheme.primaryFixedDim : scheme.onPrimaryFixedVariant,
            ),
          );
        }
        return applyButtonLook(base, look);
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = ButtonLookData.of(context);
    // The chosen card marked the way the chosen look marks a chosen row: a
    // brighter pane in glass (white, not the accent), a tint in the others,
    // and the card is the look's own button, with its focus mark.
    return Semantics(
      selected: selected,
      label: look.label(context),
      child: LookButton(
        role: LookRole.tile,
        onTap: onTap,
        radius: _radius,
        height: null,
        padding: const EdgeInsets.all(10),
        fill: selected ? current.rowSelectedFill : scheme.surfaceContainer,
        border: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.5),
        onFocusChanged: (value) {
          if (value) context.ensureVisible();
        },
        child: Builder(builder: (context) {
          // The colour the card gave its words: dark on a lit card.
          final ink = DefaultTextStyle.of(context).style.color ?? scheme.onSurface;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The sample is a picture of the look, not a set of controls: the
              // card is the one stop, so nothing inside takes the pad or a tap.
              ExcludeFocus(
                child: IgnorePointer(
                  child: Theme(
                    data: previewTheme(theme, look),
                    child: const _LookSample(),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      look.label(context),
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, color: ink),
                    ),
                  ),
                  // The chosen card's tick in the look's "on" colour, as a
                  // chosen row's: in the words' grey it was easy to miss.
                  if (selected)
                    Icon(
                      IconsaxPlusBold.tick_circle,
                      size: 22,
                      color: ink == current.focusContent && current.focusMark == FocusMark.light
                          ? ink
                          : LookStateMark.onColor(context),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                look.description(context),
                style: theme.textTheme.bodySmall?.copyWith(color: ink.withValues(alpha: 0.7)),
              ),
            ],
          );
        }),
      ),
    );
  }
}

/// A strip over a picture - Play, a value and an icon button, the way the
/// player and the banners carry them - and below it a main and a secondary
/// button and a picked and an unpicked chip.
class _LookSample extends StatelessWidget {
  const _LookSample();

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    void noop() {}
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(look.cardRadius),
          child: SizedBox(
            height: 96,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const CustomPaint(painter: _ScenePainter()),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Row(
                    spacing: 6,
                    children: [
                      LookButton(
                        role: LookRole.primary,
                        overMedia: true,
                        width: 36,
                        height: 36,
                        padding: EdgeInsets.zero,
                        radius: BorderRadius.circular(999),
                        onTap: noop,
                        child: const ChudderPlayIcon(size: 18),
                      ),
                      // Gives way on a narrow card: the strip is a picture,
                      // and three cards side by side in a settings pane left
                      // it a few pixels short.
                      Flexible(
                        child: LookButton(
                          role: LookRole.secondary,
                          overMedia: true,
                          height: 32,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          onTap: noop,
                          child: const Text('1.25×', maxLines: 1, softWrap: false, overflow: TextOverflow.clip),
                        ),
                      ),
                      const Spacer(),
                      LookButton(
                        role: LookRole.plain,
                        overMedia: true,
                        width: 32,
                        height: 32,
                        padding: EdgeInsets.zero,
                        onTap: noop,
                        child: const Icon(IconsaxPlusLinear.subtitle, size: 18),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            LookButton(
              role: LookRole.primary,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onTap: noop,
              child: Text(context.localized.play('').trim()),
            ),
            // Shown as the remote's mark shows it in this look - a ring, a
            // glow, or lit - which is what tells the looks apart most.
            LookButton(
              role: LookRole.secondary,
              forceFocused: true,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onTap: noop,
              child: Text(context.localized.info),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            LookButton(
              role: LookRole.chip,
              selected: true,
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onTap: noop,
              child: const Text('4K'),
            ),
            LookButton(
              role: LookRole.chip,
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onTap: noop,
              child: const Text('HDR'),
            ),
          ],
        ),
      ],
    );
  }
}

/// A small dusk landscape to stand in for a film still: something with light
/// and dark in it, so glass has a picture to let through.
class _ScenePainter extends CustomPainter {
  const _ScenePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2B2A5C), Color(0xFFB8577A), Color(0xFFF2A65A)],
          stops: [0, 0.6, 1],
        ).createShader(rect),
    );
    canvas.drawCircle(Offset(size.width * 0.7, size.height * 0.62), size.height * 0.2, Paint()..color = const Color(0xFFFFD58A));
    final far = Path()
      ..moveTo(0, size.height * 0.7)
      ..quadraticBezierTo(size.width * 0.25, size.height * 0.5, size.width * 0.5, size.height * 0.68)
      ..quadraticBezierTo(size.width * 0.8, size.height * 0.85, size.width, size.height * 0.6)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(far, Paint()..color = const Color(0xFF5A2E4F));
    final near = Path()
      ..moveTo(0, size.height * 0.85)
      ..quadraticBezierTo(size.width * 0.4, size.height * 0.7, size.width, size.height * 0.9)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(near, Paint()..color = const Color(0xFF26162B));
  }

  @override
  bool shouldRepaint(covariant _ScenePainter oldDelegate) => false;
}
