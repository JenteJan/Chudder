import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/widgets/shared/anchored_surface.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/screens/video_player/components/player_side_panel.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/navigation_scaffold/components/shared/player_bar_shared.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/syncplay/syncplay_button.dart';

/// The chrome pair currently on screen, for [GlobalFallbackTraversalPolicy].
///
/// The corner pair floats over the content rather than sitting above it in any
/// list, so pressing up from the top of a page has no reading order leading to
/// it and the selection simply stops. The policy asks here instead.
///
/// A plain node and deliberately not a [FocusScopeNode]: directional traversal
/// only ever considers the nearest enclosing scope, so putting these two
/// buttons in one of their own trapped the selection on them with nothing to
/// move to. This one holds nothing and is skipped by traversal - it exists only
/// so the buttons beneath it can be found.
///
/// Whichever pair is up, newest first. Pages stack: an actor's page pushed over
/// a show brings its own row, and when it pops the show's must be the one
/// found again. One variable could not do that - the actor page's dispose
/// cleared it, and back on the show nothing went up to SyncPlay and Cast.
final List<FocusNode> _chromeAnchors = [];
FocusNode? get chromeActionsAnchor => _chromeAnchors.isEmpty ? null : _chromeAnchors.last;

/// SyncPlay and Cast, side by side, for the app's chrome.
///
/// Both start sessions that outlive whatever screen you happen to be on — you
/// can join a group or connect to a device before choosing anything to play —
/// so they belong in the chrome rather than on the one screen that thought to
/// offer them. Inside the video player the two buttons are used bare instead:
/// the controls provide their own backdrop there.
class PlaybackChromeActions extends StatefulWidget {
  const PlaybackChromeActions({super.key, this.background = true, this.axis = Axis.horizontal, this.extended = false});

  /// Gives each button the same faint surface fill the app bar's other icon
  /// buttons have, so they read as chrome over artwork.
  final bool background;

  /// Stacked for a navigation rail, which is 90px wide collapsed: two icon
  /// buttons side by side do not fit in it.
  final Axis axis;

  /// Labelled rows, for an expanded rail where every other entry is one.
  final bool extended;

  @override
  State<PlaybackChromeActions> createState() => _PlaybackChromeActionsState();
}

class _PlaybackChromeActionsState extends State<PlaybackChromeActions> {
  final FocusNode _anchor = FocusNode(debugLabel: 'chromeActions', skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    _chromeAnchors.add(_anchor);
  }

  @override
  void dispose() {
    _chromeAnchors.remove(_anchor);
    _anchor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final background = widget.background;
    final extended = widget.extended;
    final axis = widget.axis;
    final buttons = [
      SyncPlayButton(background: background, extended: extended),
      CastButton(background: background, extended: extended),
    ];
    // Two round buttons with nothing between them read as one lozenge.
    const gap = 8.0;
    return Focus(
      focusNode: _anchor,
      canRequestFocus: false,
      skipTraversal: true,
      child: axis == Axis.horizontal
          ? Row(mainAxisSize: MainAxisSize.min, spacing: gap, children: buttons)
          : Column(mainAxisSize: MainAxisSize.min, spacing: gap, children: buttons),
    );
  }
}

/// Classic's backing for a chrome button over the page: the raised surface
/// the details page's top-row buttons wear. It was the page's own surface at
/// 80 %, which over the page was no backing at all and over scrolled posters
/// a smudge.
Color chromeClassicRest(ColorScheme colors) => colors.surfaceContainerHigh.withValues(alpha: 0.9);

/// The app bar's own button: the same faint surface fill, and the same 50px
/// square its menu button occupies, so the row reads as one set rather than
/// three sizes. The fill follows the look - the faint surface in classic, the
/// look's quiet pane otherwise - and lights up with the look on focus.
/// The pill looks' backing for a chrome button in a light theme: the look's
/// pane over a light base. A light theme's icons are dark, and on the bare
/// pane over dark artwork they all but vanished. Null in a dark theme, where
/// the pane's own wash under white icons reads.
///
/// Glass in a dark theme gets a dark base under its pane for the same reason
/// the other way round: its white icons on the clear pane went with the
/// artwork whenever that was light - a bright sky behind a details page's top
/// row, and its back, SyncPlay and Cast buttons were gone.
Color? chromeLightRest(BuildContext context) {
  final look = ButtonLookData.of(context);
  if (Theme.of(context).brightness != Brightness.light) {
    if (look.look != ButtonLook.glass) return null;
    return Color.alphaBlend(look.secondaryFill, Colors.black.withValues(alpha: 0.38));
  }
  return Color.alphaBlend(look.secondaryFill, Colors.white.withValues(alpha: 0.62));
}

/// The pane of a control that floats over scrolling artwork with nothing
/// behind it - a library's search field and toolbar squares: classic's
/// raised surface, the pill looks' pane on a base that holds in either
/// theme. The page puts no shade behind its top chrome (see
/// [ChromeVeil.top]), so each control's own pane is what keeps it readable.
Color chromeOverArtFill(BuildContext context) {
  final look = ButtonLookData.of(context);
  if (look.look == ButtonLook.classic) return chromeClassicRest(Theme.of(context).colorScheme);
  return chromeLightRest(context) ?? Color.alphaBlend(look.secondaryFill, Colors.black.withValues(alpha: 0.38));
}

/// The look for a bar whose controls float over scrolling posters: with blur
/// effects off, their see-through panes stand on the page's own colour. At the
/// top of a page that looks as it did; over a bright poster a chip's words are
/// no longer lost in the picture.
class ChromeOverArt extends ConsumerStatefulWidget {
  const ChromeOverArt({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ChromeOverArt> createState() => _ChromeOverArtState();
}

class _ChromeOverArtState extends ConsumerState<ChromeOverArt> {
  /// Kept while the theme is the same: a new one each time the page is built
  /// would build every chip of the bar again with it.
  ThemeData? _from;
  ThemeData? _solid;

  ThemeData _solidOf(ThemeData theme) {
    if (!identical(theme, _from) || _solid == null) {
      _from = theme;
      _solid = theme.copyWith(
        extensions: [
          ...theme.extensions.values.where((extension) => extension is! ButtonLookData),
          ButtonLookData.of(context).onBase(theme.colorScheme.surface.withValues(alpha: 0.92)),
        ],
      );
    }
    return _solid!;
  }

  @override
  Widget build(BuildContext context) {
    final blur = ref.watch(clientSettingsProvider.select((value) => value.enableBlurEffects));
    final theme = Theme.of(context);
    // The same widgets either way, so switching does not build the bar anew
    // and drop what is typed in it.
    return Theme(data: blur ? theme : _solidOf(theme), child: widget.child);
  }
}

/// The top bar's round buttons in glass frost what scrolls under them, in
/// either theme: a soft shade is all that is behind them once the page
/// scrolls. The other looks' panes are solid enough as they are; over video
/// ([LookPanelBlur] off) nothing frosts. Round, or - with [radius] - a pill.
Widget frostChrome(BuildContext context, Widget child, {BorderRadius? radius}) {
  final look = ButtonLookData.of(context);
  if (look.look != ButtonLook.glass || !look.blur || !LookPanelBlur.of(context)) return child;
  final frosted = ChromeFrost(child: child);
  return radius == null ? ClipOval(child: frosted) : ClipRRect(borderRadius: radius, child: frosted);
}

/// The live blur of what is always on screen: off while memory is short (see
/// [LowMemoryPart.chromeBlur]), with the same widgets, so a button keeps the
/// remote's focus.
class ChromeFrost extends ConsumerWidget {
  const ChromeFrost({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => BackdropFilter.grouped(
    enabled: !ref.watch(lowMemoryProvider.select((value) => value.uses(LowMemoryPart.chromeBlur))),
    filter: ImageFilter.blur(sigmaX: LookPanel.blurSigma, sigmaY: LookPanel.blurSigma),
    child: child,
  );
}

ButtonStyle chromeButtonStyle(BuildContext context) {
  final look = ButtonLookData.of(context);
  final rest = look.look == ButtonLook.classic
      ? chromeClassicRest(Theme.of(context).colorScheme)
      : chromeLightRest(context);
  return lookTonalIconStyle(context, rest: rest, fixedSize: const Size.square(50));
}

/// SyncPlay's and Cast's button in the chrome: the look's button, a circle.
/// With [background] it is the app bar's 50 px tonal square (the menu button
/// beside it wears [chromeButtonStyle]); bare it is a plain 40 px icon button,
/// the size of the icon buttons it sits among on a details page's top row.
class ChromeIconButton extends StatelessWidget {
  const ChromeIconButton({
    required this.tooltip,
    required this.onTap,
    required this.icon,
    this.background = false,
    this.content,
    super.key,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget icon;
  final bool background;

  /// A colour of the icon's own at rest: the accent while casting.
  final Color? content;

  /// The square with the app bar's fill, and the bare one.
  static const double backgroundSize = 50;
  static const double bareSize = 40;

  @override
  Widget build(BuildContext context) {
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    final colors = Theme.of(context).colorScheme;
    final size = background ? backgroundSize : bareSize;
    final button = LookButton(
      role: background ? LookRole.secondary : LookRole.plain,
      tooltip: tooltip,
      onTap: onTap,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      radius: BorderRadius.circular(size / 2),
      // Classic's raised surface, as [chromeButtonStyle] has it; the other
      // looks' secondary pane (glass's with its hairline) is the role's own.
      fill: !background
          ? null
          : classic
          ? chromeClassicRest(colors)
          : chromeLightRest(context),
      content: content ?? (background && classic ? colors.onSurface : null),
      child: IconTheme.merge(data: const IconThemeData(size: 24), child: icon),
    );
    return background ? frostChrome(context, button) : button;
  }
}

/// Opens a sheet of the chrome's - SyncPlay's group, the cast picker - the
/// one way for both.
///
/// From the player it is the player's side panel, like the episodes and the
/// queue (up from the bottom on a phone held upright), so the picture keeps
/// playing beside it. Anywhere else it is the app's bottom sheet, on the root
/// navigator so it is above the bottom navigation and the mini player.
/// [header] is the same in both, a [PlayerSidePanelHeader] in practice; it is
/// told whether to draw its own close button (the bottom sheet has its own
/// way away). [name] keeps a second press from the floating window from
/// stacking a copy (see [sheetHost]).
Future<void> showChromeSheet(
  BuildContext context, {
  required String name,
  required Widget Function(bool showClose) header,
  required Widget child,
}) async {
  // The app's own theme: from the floating window the button sits under the
  // window's theme for controls on a picture (white text), which the sheet
  // carried along - white words on a light sheet.
  final appTheme = MediaControlsTheme.appThemeOf(context);
  // Taken before anything else: the control that was pressed, for a mouse
  // to find the panel where it already is.
  final anchor = anchorForSurface(context);
  final host = sheetHost(context, name: name);
  if (host == null) return;
  context = host;
  // With a mouse, a panel hanging off the button - in the player too: the
  // picture plays on around it, and nothing slides in from the edge.
  if (anchor != null) {
    await showAnchoredSurface<void>(
      context: context,
      anchor: anchor,
      width: 400,
      routeSettings: RouteSettings(name: name),
      builder: (context) => Theme(
        data: appTheme,
        child: AnchoredPanel(
          header: header(false),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 8), children: [child]),
        ),
      ),
    );
    return;
  }
  final inPlayer = ProviderScope.containerOf(context, listen: false).read(isVideoPlayerRouteOpenProvider);
  if (inPlayer) {
    await showPlayerSidePanel(
      context,
      builder: (context) => PlayerSidePanel(
        header: header(true),
        child: ListView(padding: const EdgeInsets.only(top: 12), children: [child]),
      ),
    );
    return;
  }
  await showLookModalBottomSheet<void>(
    context: context,
    routeSettings: RouteSettings(name: name),
    builder: (context) => Theme(
      data: appTheme,
      child: LookSheet(
        // The header stays put over what scrolls, as on every sheet; it is a
        // widget of the caller's (its words follow the state it shows), so it
        // is the sheet's own header slot: the same line under the handle, and
        // on a television the close at its end.
        header: header(false),
        child: ListView(shrinkWrap: true, children: [child]),
      ),
    ),
  );
}
