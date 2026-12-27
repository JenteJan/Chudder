import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/routes/page_transition.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/navigation_scaffold/components/navigation_body.dart' show debugTraceFocusMoves;
import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' show PersonKind;
import 'package:chudder/models/labels/label_contents.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/watched_state.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/screens/details_screens/components/media_stream_information.dart';
import 'package:chudder/screens/details_screens/person_detail_screen.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/components/chip_button.dart';
import 'package:chudder/screens/shared/media/components/media_header.dart';
import 'package:chudder/screens/shared/media/components/track_picker_button.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/title_line_breaking.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/position_provider.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/shared/separated_wrap.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/focus_row.dart';
import 'package:chudder/widgets/shared/size_select.dart';
import 'package:chudder/widgets/shared/scroll_when_short.dart';
import 'package:chudder/widgets/shared/selectable_label.dart';

/// What the header's row of buttons stands at once the play button and the
/// stream pickers have arrived - reserved from the first frame so their arrival
/// does not move the page.
const double _actionRowHeight = 48;

/// One row of genre chips. Held open while a page is still fetching the item
/// whose genres they are, so that their arrival does not shove the page down.
const double _genreRowHeight = lookChipHeight;

/// One line of credits - "Directed by A, Written by B". Held open on a page
/// whose credits arrive after the page itself does.
const double _creditsRowHeight = 20;

/// What [CreditsLine] puts between two rows of itself, for the pages that hold
/// room for both.
const double _creditsRowSpacing = 4;

/// The line the name and original title share. Held open from the first frame,
/// because the original title is not known until the item has been fetched and
/// a line that appears later moves everything under it.
const double _titleRowHeight = 28;

/// The artwork play button's spot in the focus tree, while a page has one.
///
/// Registered so the page's traversal can find it by name: it sits alone in
/// the middle of the artwork, in no horizontal band with anything, and
/// directional focus walked past it - down from the chrome buttons went to
/// wherever focus had last been instead. See [GlobalFallbackTraversalPolicy].
final List<FocusNode> _artworkPlayAnchors = [];

/// The one on the page on top - pages stack, and a film opened from an
/// actor's page must not leave the actor's page, or the show under it, with
/// no anchor once it pops. The page's policy still checks that whatever it
/// finds here is on the current route: an actor's page registers nothing, so
/// the show's stays the newest while it is up.
FocusNode? get artworkPlayAnchor => _artworkPlayAnchors.isEmpty ? null : _artworkPlayAnchors.last;

/// The header's row of buttons - play, shuffle, the stream pickers, the menu -
/// while a page has one, newest page last, as [_artworkPlayAnchors].
///
/// Down from the artwork play button goes here. The genre and studio chips
/// stand between the two, and the directional search took the one nearest
/// the button's middle, the last chip on the line, over the play button at
/// the start of the row under it.
final List<FocusNode> _actionRowAnchors = [];

/// The row on the page on top: see [_actionRowAnchors].
FocusNode? get actionRowAnchor => _actionRowAnchors.isEmpty ? null : _actionRowAnchors.last;

/// Holds a node of [anchors] round [child] while it is built, for a page's
/// traversal to find by name. The node takes no focus itself.
class _RegisteredAnchor extends StatefulWidget {
  const _RegisteredAnchor({required this.anchors, required this.debugLabel, required this.child, this.onFocusChange});

  final List<FocusNode> anchors;
  final String debugLabel;
  final ValueChanged<bool>? onFocusChange;
  final Widget child;

  @override
  State<_RegisteredAnchor> createState() => _RegisteredAnchorState();
}

class _RegisteredAnchorState extends State<_RegisteredAnchor> {
  late final FocusNode _anchor = FocusNode(debugLabel: widget.debugLabel, skipTraversal: true, canRequestFocus: false);

  @override
  void initState() {
    super.initState();
    widget.anchors.add(_anchor);
  }

  @override
  void dispose() {
    widget.anchors.remove(_anchor);
    _anchor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _anchor,
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: widget.onFocusChange,
        child: widget.child,
      );
}

/// Holds [artworkPlayAnchor] for the button it wraps, and brings the artwork
/// back when the button is selected again.
///
/// Every other control on the page rests at the television focus line, a
/// little above centre, and for this one that scrolls the artwork it stands on
/// off the top. Once you had moved away you could never see it again. The
/// button is the top of the page; selecting it shows the top of the page.
class _ArtworkPlayAnchor extends StatefulWidget {
  final Widget child;

  const _ArtworkPlayAnchor({required this.child});

  @override
  State<_ArtworkPlayAnchor> createState() => _ArtworkPlayAnchorState();
}

class _ArtworkPlayAnchorState extends State<_ArtworkPlayAnchor> {
  void _revealArtwork() {
    final position = Scrollable.maybeOf(context)?.position;
    if (debugTraceFocusMoves) debugPrint('[reveal] artwork focused, scroll=${position?.pixels.round()}');
    if (position == null || position.pixels == 0) return;
    // At once and as the only movement: whatever the button and its row asked
    // for in this same moment is replaced before a frame shows it, and what
    // they ask for later stands aside (see [claimScroll]). Left for the frame
    // after, it cut into their glides and the page came up in hops.
    claimScroll(position, 0);
  }

  @override
  Widget build(BuildContext context) {
    return _RegisteredAnchor(
      anchors: _artworkPlayAnchors,
      debugLabel: 'artworkPlay',
      onFocusChange: (focused) {
        if (focused) _revealArtwork();
      },
      child: widget.child,
    );
  }
}

class OverviewHeader extends ConsumerWidget {
  final String name;
  final double? minHeight;
  final bool disableheader;
  final ImagesData? image;
  final Widget? mainButton;

  /// A second play button, stood out on the artwork itself, for remotes only.
  ///
  /// The one in the action row is the right size and the right place for a
  /// mouse: it sits with the stream pickers it belongs to, at the left edge
  /// where the rest of the page starts. Across a room it is a small dark
  /// rectangle low in the corner of a picture, and it is the first thing the
  /// page wants you to press - people looked straight past it and went hunting
  /// down the page for something to click.
  ///
  /// So on a remote the page grows a second one, up under the logo where the
  /// eye already is, and hands it the first frame's focus instead. Both play
  /// the same thing; the one below stays because the row it is in is still how
  /// you reach the audio and subtitle pickers.
  final Widget? artworkButton;
  final Widget? poster;
  final Widget? centerButtons;

  /// The page's overflow menu, at the end of the action row.
  ///
  /// Its own slot rather than one more thing in [centerButtons], because a
  /// phone stands it beside the play button while everything else in the row
  /// wraps underneath - and [centerButtons] is a whole wrap of buttons on the
  /// pages that have one.
  final Widget? menuButton;
  final EdgeInsets? padding;
  final String? subTitle;
  final String? originalTitle;
  final Alignment logoAlignment;

  /// Whether the artwork carries the name - its logo, or the name written
  /// large where a logo would be. Off, that space stays clear and the name
  /// goes on the title line, as it does under a logo.
  final bool nameOnArtwork;
  final Function()? onTitleClicked;
  final List<SimpleLabel> additionalLabels;
  final String? productionYear;
  final Widget? summary;
  final Duration? runTime;

  /// How far into it the viewer is, in percent: with [runTime] it gives
  /// when it would end if played now ("ends at 23:41") on the facts line.
  final double? progress;
  final String? officialRating;
  final double? communityRating;
  final List<Studio> studios;
  final Function(Studio value)? onStudioClicked;
  final List<GenreItems> genres;

  /// Whose labels stand before the genres.
  final LabelTarget? labelled;
  final Function(GenreItems value)? onGenreClicked;
  final MediaStreamHelper? mediaStreamHelper;

  /// The scores the rating sites give it, drawn under the metadata line.
  final Widget? ratings;

  /// Who made it: the directors, writers and creators get a line of their own
  /// under the genres, each name opening the person.
  final List<Person> people;

  /// What a name in [people] opens instead of the person's page - for people
  /// who are not the server's, like the cast of a film only Seerr knows.
  final void Function(Person person)? onPersonTap;

  /// Short facts that belong on the metadata line after the runtime - a
  /// show's "3 seasons, 24 episodes" and whether it is still running.
  final List<String> infoLabels;

  /// Where else it can be opened, as a row of small chips.
  final Widget? links;

  /// Whether to hold a line for [people] whether or not there is anything to
  /// write on it.
  ///
  /// An episode's credits come with the episode's own request, a moment after
  /// it is selected, and plenty of shows credit nobody at series level - so
  /// there is nothing to fall back on and the line is simply absent until it
  /// suddenly is not, taking the whole page down with it.
  final bool reserveCredits;

  /// How many lines of credits [reserveCredits] holds: by default two on a
  /// phone (a show's "Created by" and "Written by" rarely share one) and one
  /// anywhere wider.
  final int? reserveCreditsLines;

  /// Stand-ins for the facts the metadata line does not have yet, while the
  /// item is still being fetched - see [MetadataStandIns].
  final MetadataStandIns? pendingFacts;

  /// Whether to hold a genre row's worth of space while there are none yet.
  ///
  /// Genres belong to the show, not to the episode you opened it from, so they
  /// are the one thing in the header that cannot be known before its own
  /// request comes back. Set while that request is in flight, the row is the
  /// right size from the first frame and the genres simply appear in it.
  final bool reserveGenres;

  /// Whether the header sits below a detail page's artwork and should start
  /// where that artwork ends. The home banner draws its own artwork behind the
  /// header instead of above it, and passes false.
  final bool belowArtwork;

  /// Whether [artworkButton] would be drawn, for a page that has to know
  /// before it builds one.
  ///
  /// The action row's own play button gives up the first frame's focus only
  /// when there is something else to take it. Asking this rather than assuming
  /// matters on a television running at phone width, where there is no artwork
  /// to stand a button on and the action row has to keep the focus itself.
  ///
  /// A television's only: at a desk steered with the arrow keys the action
  /// row's play is reached as easily, and the two read as two Resume buttons.
  static bool showsArtworkButton(BuildContext context) =>
      AdaptiveLayout.televisionOf(context) && AdaptiveLayout.viewSizeOf(context) != ViewSize.phone;

  const OverviewHeader({
    required this.name,
    this.minHeight,
    this.disableheader = false,
    this.image,
    this.mainButton,
    this.artworkButton,
    this.poster,
    this.centerButtons,
    this.menuButton,
    this.padding,
    this.subTitle,
    this.originalTitle,
    this.logoAlignment = Alignment.bottomCenter,
    this.nameOnArtwork = true,
    this.onTitleClicked,
    this.additionalLabels = const [],
    this.productionYear,
    this.summary,
    this.runTime,
    this.progress,
    this.officialRating,
    this.communityRating,
    this.genres = const [],
    this.labelled,
    this.studios = const [],
    this.onStudioClicked,
    this.mediaStreamHelper,
    this.onGenreClicked,
    this.ratings,
    this.people = const [],
    this.onPersonTap,
    this.infoLabels = const [],
    this.links,
    this.reserveCredits = false,
    this.reserveCreditsLines,
    this.pendingFacts,
    this.reserveGenres = false,
    this.belowArtwork = true,
    super.key,
  });

  /// "ends at 23:41": when it would end if played from where it was left,
  /// started now. Nothing without a running time and a [progress].
  String? _endsAt(BuildContext context) {
    final total = runTime;
    final watched = progress;
    // Without a progress there is nothing it is the ending of: a show's page
    // with no episode chosen.
    if (total == null || total <= Duration.zero || watched == null) return null;
    final left = total * (1 - (watched / 100).clamp(0.0, 1.0));
    return context.localized.endsAt(DateTime.now().add(left));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labels = switch (labelled) {
      final target? => labelChips(context, ref.watch(labelsOfItemProvider(target.id))),
      _ => const <Widget>[],
    };
    final mainStyle = Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold);
    final subStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 18);

    final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;

    final crossAlignment = !isPhone ? CrossAxisAlignment.start : CrossAxisAlignment.stretch;

    // Every control in the action row stands at the play button's own
    // height, so the pickers beside or under it read as one row of the same
    // thing.
    const streamHeight = lookActionHeight;

    // Roughly what one of these is once it has a resolution or a language in
    // it. Held from the start so that filling them in changes their labels
    // rather than the shape of the row they are in.
    final streamMinWidth = 110.0;

    // A logo means the name is a picture, and is not written anywhere. With
    // nothing on the artwork the name is written the same way.
    final hasLogo = image?.logo != null || !nameOnArtwork;
    final showsOriginalTitle =
        originalTitle != null && originalTitle!.isNotEmpty && name.toLowerCase() != originalTitle!.toLowerCase();

    // A picker is only a picker when there is something to pick. One version
    // of a film is a fact, not a choice: it goes on the metadata line as
    // "4K HDR" instead of standing in the row as a button that does nothing.
    // The same for subtitles when there are none. A single audio track stays
    // in the row, greyed out (see [TrackPickerButton.offers]).
    final streams = mediaStreamHelper?.mediaStream;
    final hasVersionChoice = (streams?.versionStreams.length ?? 0) > 1;
    final versionLabel = streams?.currentVersionStream?.detailedResolutionLabel;
    final qualityFact = !hasVersionChoice && versionLabel != null && !versionLabel.contains('Unknown')
        ? versionLabel
        : null;

    // Before the streams arrive: the audio and subtitle pickers nearly every
    // item has, greyed in their places, so the row has its final shape from
    // the first frame and the streams only fill in the labels.
    final streamsPending = mediaStreamHelper?.pending ?? false;
    final pickerKinds = streamsPending
        ? const [TrackPickerKind.audio, TrackPickerKind.subtitle]
        : [
            for (final kind in TrackPickerKind.values)
              if (TrackPickerButton.offers(kind, streams, canFind: mediaStreamHelper?.onFindSubtitles != null)) kind,
          ];
    final streamPickers = <Widget>[
      for (final kind in pickerKinds)
        if (streamsPending)
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: streamMinWidth, minHeight: streamHeight, maxHeight: streamHeight),
            child: TrackPickerButton.standIn(kind: kind),
          )
        else
          ConstrainedBox(
            constraints: BoxConstraints(minWidth: streamMinWidth, minHeight: streamHeight, maxHeight: streamHeight),
            child: TrackPickerButton(
              kind: kind,
              streams: streams!,
              onChanged: mediaStreamHelper!.onItemChanged,
              onFindSubtitles: mediaStreamHelper!.onFindSubtitles,
              onManageSubtitles: mediaStreamHelper!.onManageSubtitles,
            ),
          ),
    ];

    // Each one a pill in its own right, on every layout, so the row of them
    // breaks across lines wherever it runs out of width - the way the genre
    // chips above it do. Welded into one strip they were a single lump that
    // either fitted beside the play button or did not, and a strip that breaks
    // across lines leaves square corners hanging in mid-air.
    final streamOptionsButtons = streamPickers
        .map((picker) => PositionProvider(position: PositionContext.single, child: picker))
        .toList(growable: false);

    // A show page hands the header a stream helper before the episode's own
    // request has been answered, and pickers arriving afterwards push the page
    // down under the reader. A phone gives them a line of their own, so that
    // line is held open; every other layout stands them in the action row,
    // which is already held at [_actionRowHeight].
    final creditsLines = reserveCreditsLines ?? (isPhone ? 2 : 1);

    final reserveStreamLine = isPhone && mediaStreamHelper != null && (streams?.versionStreams.isEmpty ?? true);

    // A phone bottom-aligned this inside a box nearly as tall as the screen, so
    // the title, the play button and the overview all opened below the fold. It
    // begins just inside the bottom of the artwork instead — far enough in to
    // land in the fade rather than under a hard edge — and the page reads
    // downwards from there.
    final offsetForArtwork = belowArtwork && isPhone && minHeight == null;

    // Desktop equivalent: the title/logo zone spans the artwork's height
    // (bottom-aligned, so they draw on top of the art) and the info section
    // starts right below the artwork's end. When the viewport is too short
    // for that, the sticky layout slides the whole block up over the artwork
    // by exactly the overflow — continuously, no mode jump — so the play
    // button always stays above the fold.
    final desktopArtwork = belowArtwork && !isPhone && minHeight == null;

    // Only where there is artwork to stand it on, and only for a remote — see
    // [artworkButton].
    final showArtworkButton = artworkButton != null && desktopArtwork && showsArtworkButton(context);

    final titleSection = !isPhone
        ? Row(
            spacing: 16,
            mainAxisSize: MainAxisSize.min,
            // On the artwork the whole row hugs its bottom edge; the banner
            // path keeps the old vertical centering.
            crossAxisAlignment: desktopArtwork ? CrossAxisAlignment.end : CrossAxisAlignment.center,
            children: [
              ?poster,
              Flexible(
                child: Align(
                  alignment: desktopArtwork ? Alignment.bottomCenter : Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 20,
                    children: [
                      // The excluded part is the logo alone. It used to wrap
                      // everything down to here, which is fine while the only
                      // thing under it is a picture of the title and wrong the
                      // moment a button joins it.
                      if (nameOnArtwork)
                        ExcludeFocus(
                          child: WindowSized(
                            // Overlaid on the artwork the logo reads as a
                            // caption, not a poster — cap it well below
                            // MediaHeader's own 700px ceiling.
                            constraints: (context) => desktopArtwork
                                ? BoxConstraints(
                                    maxWidth: (MediaQuery.sizeOf(context).width * 0.32).clamp(240.0, 440.0),
                                    maxHeight: detailArtworkHeight(context) * 0.32,
                                  )
                                : const BoxConstraints(),
                            child: DetailTitleLine(
                              child: MediaHeader(
                                name: name,
                                logo: image?.logo,
                                onTap: onTitleClicked,
                                alignment: logoAlignment,
                              ),
                            ),
                          ),
                        ),
                      if (showArtworkButton) _ArtworkPlayAnchor(child: artworkButton!),
                    ],
                  ),
                ),
              ),
            ],
          )
        : Column(
            spacing: 16,
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ?poster,
              if (nameOnArtwork)
                ExcludeFocus(
                  child: Center(
                    child: DetailTitleLine(
                      child: MediaHeader(name: name, logo: image?.logo, onTap: onTitleClicked, alignment: logoAlignment),
                    ),
                  ),
                ),
            ],
          );

    final infoChildren = <Widget>[
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlignment,
        children: [
          // The item's name, with its original-language title beside it on the
          // same line when the two differ.
          //
          // Always drawn, and drawn from the name — which every page has before
          // it has fetched anything. The original title used to sit here on a
          // line of its own, with nothing to say what it was the original of,
          // and it appeared only once the item's own request came back: a line
          // that was not there while the page was being read and then pushed
          // everything under it down. Arriving into a line that already exists
          // costs no height at all.
          Flexible(
            child: ConstrainedBox(
              // Holds its line whether or not there is anything in it yet, so
              // an original title arriving with the item's own request lands in
              // a row that is already there.
              constraints: const BoxConstraints(minHeight: _titleRowHeight),
              // Written, not selectable: selectable text in a box shorter than
              // it is scrolls inside that box, and a title you have to scroll
              // to read is not a title.
              child: DetailTitleLine(
                child: Text.rich(
                  TextSpan(
                    children: [
                      // Only where the header above is a picture. Without a logo
                      // [MediaHeader] writes the name itself, and writing it
                      // again underneath is not a title, it is an echo.
                      if (hasLogo) TextSpan(text: name.keepPunctuationWithWord, style: mainStyle),
                      if (showsOriginalTitle)
                        TextSpan(
                          text: hasLogo ? '  ($originalTitle)' : originalTitle,
                          style: subStyle?.copyWith(
                            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          if (subTitle != null && name.toLowerCase() != subTitle!.toLowerCase())
            Flexible(
              child: Text(
                subTitle ?? "",
                textAlign: TextAlign.center,
                style: mainStyle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ].addInBetween(const SizedBox(height: 4)),
      ),
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: crossAlignment,
        spacing: 10,
        children: [
          // Once a minute, for the "ends at" it carries.
          _EveryMinute(
            builder: (context) {
              final endsAt = _endsAt(context);
              MetadataLabels line({MetadataStandIns? standIns}) => MetadataLabels(
                officialRating: officialRating ?? standIns?.officialRating,
                productionYear: productionYear ?? standIns?.productionYear,
                runTime: runTime ?? standIns?.runTime,
                // The rating sites' row shows the server's score itself when
                // it has nothing better, so the plain line does not repeat it.
                communityRating: ratings == null ? communityRating : null,
                extraLabels: [
                  ?(qualityFact ?? standIns?.quality),
                  ...((standIns?.infoLabels.length ?? 0) > infoLabels.length ? standIns!.infoLabels : infoLabels),
                  ?endsAt,
                ],
                alignment: isPhone ? WrapAlignment.center : WrapAlignment.start,
              );
              final standIns = pendingFacts;
              if (standIns == null) return line();
              // The line with its stand-ins holds the height; the line as it
              // is is what shows. See [MetadataStandIns].
              return Stack(
                alignment: isPhone ? Alignment.topCenter : AlignmentDirectional.topStart,
                fit: StackFit.passthrough,
                children: [
                  Visibility(
                    visible: false,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: line(standIns: standIns),
                  ),
                  line(),
                ],
              );
            },
          ),
          ?ratings,
          if (genres.isNotEmpty || studios.isNotEmpty || reserveGenres || labels.isNotEmpty)
            // One row that scrolls sideways rather than wrapping: a film with
            // four genres and two studios took three rows of chips before
            // the play button. Centred on a phone while they fit.
            ScrollWhenShort(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _genreRowHeight),
                child: Row(
                  spacing: 8,
                  mainAxisAlignment: isPhone ? MainAxisAlignment.center : MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ...labels,
                    // Once each: a server that lists a genre twice (its own
                    // and a provider's spelling) drew two "Drama" chips.
                    ...{for (final genre in genres) genre.name.toLowerCase(): genre}.values
                        .take(6)
                        .map(
                          (genre) => ChipButton(
                            onPressed: onGenreClicked != null ? () => onGenreClicked!(genre) : null,
                            label: genre.name.capitalize(),
                          ),
                        ),
                    // The studio after the genres, with a mark of its own so it
                    // is not mistaken for one. It opens the studio's page.
                    ...studios
                        .take(3)
                        .map(
                          (studio) => ChipButton(
                            icon: IconsaxPlusLinear.buildings,
                            onPressed: onStudioClicked != null ? () => onStudioClicked!(studio) : null,
                            label: studio.name,
                          ),
                        ),
                  ],
                ),
              ),
            ),
          if (CreditsLine.credits(people) || reserveCredits)
            ConstrainedBox(
              // Two rows of them on a phone, one anywhere wider. "Directed by
              // A, Written by B" is around forty characters with the names,
              // which a phone cannot fit on one line and everything else can -
              // so a phone holds the pair and only ever has to fill them.
              constraints: BoxConstraints(
                minHeight: reserveCredits
                    ? _creditsRowHeight * creditsLines + _creditsRowSpacing * (creditsLines - 1)
                    : 0,
              ),
              child: CreditsLine(
                people: people,
                onPersonTap: onPersonTap,
                alignment: isPhone ? WrapAlignment.center : WrapAlignment.start,
              ),
            ),
          ?links,
          if (additionalLabels.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              direction: Axis.horizontal,
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: additionalLabels,
            ),
        ],
      ),
      ?summary,
      if (isPhone)
        // The one thing to press across the page, with the menu beside it,
        // and everything else wrapped underneath the way the genres above
        // wrap. These used to stand one under another down the middle, the
        // pickers shrunk by a FittedBox until their labels were smaller than
        // the words anywhere else on the page.
        Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            // Play (and restart), then shuffle, then the menu: centred, the
            // play button at its own size.
            if (mainButton != null || menuButton != null || centerButtons != null)
              _RegisteredAnchor(
                anchors: _actionRowAnchors,
                debugLabel: 'actionRow',
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 8,
                  children: [
                    if (mainButton != null) Flexible(child: mainButton!),
                    ?centerButtons,
                    ?menuButton,
                  ],
                ),
              ),
            if (streamOptionsButtons.isNotEmpty || reserveStreamLine)
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: reserveStreamLine ? streamHeight : 0),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Centred under the play row, each at its own label's
                    // width: stretched across the screen, a language took
                    // half again the room of the "Off" beside it for nothing.
                    // On one line while they fit, a long name shortened
                    // before the line breaks.
                    final count = streamOptionsButtons.length;
                    final needed = streamOptionsButtons.length * streamMinWidth + 8 * (count - 1);
                    if (streamOptionsButtons.isNotEmpty && needed <= constraints.maxWidth) {
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: 8,
                        children: [for (final picker in streamOptionsButtons) Flexible(child: picker)],
                      );
                    }
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      runAlignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: streamOptionsButtons,
                    );
                  },
                ),
              ),
          ],
        )
      else
        Flexible(
          child: _RegisteredAnchor(
            anchors: _actionRowAnchors,
            debugLabel: 'actionRow',
            child: FocusRow(
              ensureVisibleAlignment: 1.0,
              // Held at the height it will have once everything has arrived.
              // The play button and the stream pickers are not known on the
              // first frame, and a row that grows when they turn up pushes the
              // whole page down under the reader.
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _actionRowHeight),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    // Play (and restart), shuffle, the pickers, the menu.
                    children: [mainButton, centerButtons, ...streamOptionsButtons, menuButton].nonNulls.toList(),
                  ),
                ),
              ),
            ),
          ),
        ),
    ];

    if (desktopArtwork) {
      return Padding(
        padding: padding ?? EdgeInsets.zero,
        child: _StickyArtworkHeader(
          crossAxisAlignment: crossAlignment,
          title: titleSection,
          children: infoChildren,
        ),
      );
    }

    return WindowSized(
      // Starts where the backdrop begins fading out rather than below it: the
      // bottom fifth of the artwork is a fade into the page, and leaving it
      // clear only pushed the logo and the play button down for nothing.
      padding: (context) => EdgeInsets.only(top: offsetForArtwork ? detailArtworkHeight(context) * 0.74 : 0),
      constraints: (context) => BoxConstraints(
        minHeight: minHeight ??
            (offsetForArtwork
                ? 0
                : (MediaQuery.sizeOf(context).height - (MediaQuery.paddingOf(context).top + 50))
                    .clamp(50, 1250)
                    .toDouble()),
      ),
      child: Padding(
        padding: padding ?? EdgeInsets.zero,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: crossAlignment,
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            if (!isPhone) Flexible(child: titleSection) else titleSection,
            ...infoChildren,
          ],
        ),
      ),
    );
  }
}

/// The line of facts under a title: age rating, year, runtime and the like.
///
/// Plain text with a dot between each, in a slightly quieter colour than the
/// title. These used to be a row of little bordered boxes, which read as a row
/// of buttons - and a runtime is not something you press.
/// Rebuilds [builder] once a minute: a clock on the page ("ends at") that
/// would otherwise keep the time the page was opened at.
class _EveryMinute extends StatefulWidget {
  const _EveryMinute({required this.builder});

  final WidgetBuilder builder;

  @override
  State<_EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends State<_EveryMinute> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  /// On the minute, so the clock turns over when the phone's does.
  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(Duration(seconds: 60 - now.second), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class MetadataLabels extends StatelessWidget {
  final bool? favourite;
  final String? officialRating;
  final String? productionYear;
  final Duration? runTime;
  final double? communityRating;
  final WatchedState? playLabel;
  final List<String> extraLabels;
  final List<Widget> additionalLabels;
  final WrapAlignment alignment;

  /// Under the text and its icons, for labels laid over a picture.
  final List<Shadow>? shadows;

  const MetadataLabels({
    this.favourite,
    this.officialRating,
    this.productionYear,
    this.runTime,
    this.communityRating,
    this.playLabel,
    this.extraLabels = const [],
    this.additionalLabels = const [],
    this.alignment = WrapAlignment.center,
    this.shadows,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final playState = playLabel;
    final colors = Theme.of(context).colorScheme;
    final textColor = colors.onSurface.withValues(alpha: 0.78);
    final style = Theme.of(
      context,
    ).textTheme.bodyLarge?.copyWith(color: textColor, fontWeight: FontWeight.w500, shadows: shadows);

    Widget text(String value, {IconData? icon, Color? iconColor}) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        if (icon != null) Icon(icon, size: 17, color: iconColor ?? textColor, shadows: shadows),
        // Gives way rather than overflowing when one label is wider than
        // the line on its own.
        Flexible(child: SelectableLabel(value, style: style, maxLines: 1)),
      ],
    );

    final items = <Widget>[
      // An age rating keeps a hairline box: on its own it is a code, and the
      // box is what makes "PG-13" read as a certificate rather than a word.
      if (officialRating != null && officialRating!.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(color: textColor.withValues(alpha: 0.5), width: 1.2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            officialRating!,
            style: style?.copyWith(fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.3),
          ),
        ),
      if (productionYear != null && productionYear!.isNotEmpty) text(productionYear!),
      if (runTime != null && (runTime?.inSeconds ?? 0) > 1) text(runTime.humanize.toString()),
      ...extraLabels.where((label) => label.isNotEmpty).map(text),
      if (communityRating != null && communityRating != 0.0)
        text(communityRating!.toStringAsFixed(1), icon: IconsaxPlusBold.star_1, iconColor: const Color(0xFFF5C518)),
      if (favourite != null)
        Icon(
          favourite == true ? IconsaxPlusBold.heart : IconsaxPlusLinear.heart,
          size: 17,
          color: favourite == true ? kFavouriteRed : textColor,
        ),
      if (playState case PartiallyPlayed(:final label)) text(label, icon: IconsaxPlusLinear.timer_1),
      if (playState case Played()) Icon(Icons.check_rounded, size: 18, color: colors.primary),
      ...additionalLabels,
    ];

    // A dot only between two labels on the same line: a line that breaks
    // never ends on one ("4K HDR10 ·") nor starts on one.
    return SeparatedWrap(
      spacing: 8,
      runSpacing: 6,
      alignment: alignment,
      separator: () => Text('·', style: style?.copyWith(color: textColor.withValues(alpha: 0.5))),
      children: items,
    );
  }
}

/// Stand-ins for the facts a metadata line is still waiting on, each of about
/// the width the real one will have.
///
/// A page writes its metadata line invisibly with these filled in, under the
/// line as it is, so the line already has the height the late facts will give
/// it. It is centred and wraps on a phone, and a fact arriving into it - the
/// "1080p SDR" of a film's streams, a show's "3 seasons · 24 episodes" - was
/// what tipped "ends at" onto a second line and pushed the whole page down.
/// The reader only ever sees the facts that are actually known.
///
/// Each is used only where the real fact is still missing, and in the real
/// fact's own place on the line, so the line wraps where it is going to.
class MetadataStandIns {
  const MetadataStandIns({
    this.officialRating,
    this.productionYear,
    this.runTime,
    this.quality,
    this.infoLabels = const [],
  });

  final String? officialRating;
  final String? productionYear;
  final Duration? runTime;

  /// The version's "1080p SDR", while the streams are not known.
  final String? quality;

  /// The whole of [OverviewHeader.infoLabels] as it will be, for while it
  /// has fewer than that.
  final List<String> infoLabels;
}

/// "Directed by A, B - Written by C": the people behind something, each name
/// opening their page.
class CreditsLine extends StatelessWidget {
  /// Whether [people] has anyone this line names. A cast of actors alone has
  /// nobody, and a line for them was an empty row's worth of spacing that
  /// turned up with the item's people and moved the page.
  static bool credits(List<Person> people) => people.any(
    (person) => const [PersonKind.director, PersonKind.creator, PersonKind.writer].contains(person.type),
  );

  final List<Person> people;
  final WrapAlignment alignment;

  /// See [OverviewHeader.onPersonTap].
  final void Function(Person person)? onPersonTap;

  const CreditsLine({required this.people, this.alignment = WrapAlignment.start, this.onPersonTap, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final labelStyle = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: colors.onSurface.withValues(alpha: 0.55));
    final nameStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600);

    List<Person> ofKind(PersonKind kind) => people.where((person) => person.type == kind).take(3).toList();
    final groups = <(String, List<Person>)>[
      (context.localized.directedBy, ofKind(PersonKind.director)),
      (context.localized.createdBy, ofKind(PersonKind.creator)),
      (context.localized.writtenBy, ofKind(PersonKind.writer)),
    ].where((group) => group.$2.isNotEmpty).toList();
    if (groups.isEmpty) return const SizedBox.shrink();

    return Wrap(
      spacing: 12,
      runSpacing: 4,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: groups
          .map(
            (group) => Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(group.$1, style: labelStyle),
                ...group.$2.map(
                  (person) => ClickableText(
                    text: person == group.$2.last ? person.name : '${person.name},',
                    style: nameStyle,
                    onTap: onPersonTap != null
                        ? () => onPersonTap!(person)
                        : () => Navigator.of(
                            context,
                          ).push(AppPageRoute(builder: (context) => PersonDetailScreen(person: person))),
                  ),
                ),
              ],
            ),
          )
          .toList(),
    );
  }
}

class SimpleLabel extends StatelessWidget {
  final IconData? icon;
  final Widget? iconWidget;
  final Widget? label;
  final Color? color;
  final Color? iconColor;
  const SimpleLabel({this.icon, this.iconWidget, this.label, this.color, this.iconColor, super.key});

  @override
  Widget build(BuildContext context) {
    final backgroundColor = (color ?? Theme.of(context).colorScheme.surfaceBright).harmonizeWith(
      Theme.of(context).colorScheme.primaryContainer,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: FladderTheme.smallShape.borderRadius,
        color: backgroundColor.withAlpha(200),
        border: Border.all(color: backgroundColor.withAlpha(255)),
      ),
      child: DefaultTextStyle(
        style: Theme.of(
          context,
        ).textTheme.bodyMedium!.copyWith(color: iconColor ?? Theme.of(context).colorScheme.onSurface),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (icon != null) Icon(icon, size: 21, color: iconColor ?? Theme.of(context).colorScheme.onSurface),
            ?iconWidget,
            ?label,
          ],
        ),
      ),
    );
  }
}

/// Reports its child's laid-out size after each frame, so [_StickyArtworkHeader]
/// can size the title zone from the real height of the info section.
class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onChange, required Widget super.child});

  final ValueChanged<Size> onChange;

  @override
  RenderObject createRenderObject(BuildContext context) => _MeasureSizeRenderObject(onChange);

  @override
  void updateRenderObject(BuildContext context, _MeasureSizeRenderObject renderObject) {
    renderObject.onChange = onChange;
  }
}

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject(this.onChange);

  ValueChanged<Size> onChange;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final newSize = child?.size ?? Size.zero;
    if (_reported == newSize) return;
    _reported = newSize;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(newSize));
  }
}

/// The desktop detail header: [title] pinned to the bottom of the artwork and
/// [children] (the info section — buttons, genres, summary) flowing right
/// below the artwork's end. When the viewport is too short for the info
/// section to fit below the art, the whole block slides up over the artwork
/// by exactly the overflow — continuously, so window resizes never cause a
/// layout jump — keeping the actions above the fold. With enough overlap the
/// info section's bottom lands on the fold, so the next page section starts
/// cleanly off screen.
class _StickyArtworkHeader extends StatefulWidget {
  const _StickyArtworkHeader({
    required this.crossAxisAlignment,
    required this.title,
    required this.children,
  });

  final CrossAxisAlignment crossAxisAlignment;
  final Widget title;
  final List<Widget> children;

  @override
  State<_StickyArtworkHeader> createState() => _StickyArtworkHeaderState();
}

class _StickyArtworkHeaderState extends State<_StickyArtworkHeader> {
  static const _spacing = 12.0;

  /// Breathing room between the info section and whatever follows (or the
  /// fold, when the block is overlapping the artwork).
  static const _bottomPadding = 16.0;
  double _infoHeight = 0;

  /// How far the block must slide up over the artwork for the info section
  /// (plus bottom padding) to end at the fold. Zero while everything fits
  /// below the art; capped so a very long info section scrolls instead of
  /// burying the art entirely.
  double _overflowFor(double infoHeight, double artworkHeight) {
    final viewport = MediaQuery.sizeOf(context).height;
    final maxShift = artworkHeight * 0.7;
    return (artworkHeight + _spacing + infoHeight + _bottomPadding - viewport).clamp(0.0, maxShift);
  }

  @override
  Widget build(BuildContext context) {
    // Measured here rather than handed in, so that a window being resized
    // builds this header again and not the whole page round it: the title
    // and the rows under it come in made, and are left as they were.
    final artworkHeight = detailArtworkHeight(context);
    final overflow = _overflowFor(_infoHeight, artworkHeight);
    return Padding(
      padding: const EdgeInsets.only(bottom: _bottomPadding),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: widget.crossAxisAlignment,
        spacing: _spacing,
        children: [
          SizedBox(
            height: (artworkHeight - overflow).clamp(0.0, double.infinity),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: widget.crossAxisAlignment,
              children: [Flexible(child: widget.title)],
            ),
          ),
          _MeasureSize(
            onChange: (size) {
              if (!mounted || (size.height - _infoHeight).abs() < 0.5) return;
              // Only rebuild when the new height visibly moves the layout —
              // with no overlap active (the common case), a changed info
              // height changes nothing on screen and a relayout would be
              // wasted work every time the section reflows.
              final changesLayout =
                  (_overflowFor(size.height, artworkHeight) - _overflowFor(_infoHeight, artworkHeight)).abs() >= 0.5;
              _infoHeight = size.height;
              if (changesLayout) setState(() {});
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: widget.crossAxisAlignment,
              spacing: _spacing,
              children: widget.children,
            ),
          ),
        ],
      ),
    );
  }
}
