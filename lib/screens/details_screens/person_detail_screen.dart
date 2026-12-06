import 'dart:math';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/items/person_details_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/seerr/widgets/seerr_poster_row.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/expanding_text.dart';
import 'package:chudder/screens/shared/media/external_links_row.dart';
import 'package:chudder/screens/shared/media/people_row.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/horizontal_list.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/widgets/shared/size_select.dart';

/// An actor, a director, anyone: who they are at the top and what they were
/// in underneath.
///
/// The top used to be a poster the size of the screen with three lines of
/// text beside it, and everything worth scrolling to was a screen down. It is
/// a header now: a round portrait, the name, the facts in a line, the sites
/// they are on, and their biography - the same shape as a film's page.
class PersonDetailScreen extends ConsumerStatefulWidget {
  final Person person;
  const PersonDetailScreen({required this.person, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends ConsumerState<PersonDetailScreen> {
  /// Which of the credits lends its backdrop, chosen once. It was shuffled
  /// on every build, so the page re-resolved a new picture each rebuild.
  final int _backdropPick = Random().nextInt(1 << 20);

  late final providerID = personDetailsProvider(widget.person.id);

  ImagesData? _backdropOf(List<ItemBaseModel> credits) =>
      credits.isEmpty ? null : credits[_backdropPick % credits.length].images;

  @override
  Widget build(BuildContext context) {
    final details = ref.watch(providerID);
    final isPhone = AdaptiveLayout.viewSizeOf(context) == ViewSize.phone;
    final name = details?.name ?? widget.person.name;
    final image = details?.images?.primary ?? widget.person.image;
    final locale = context.localized.localeName;
    // Someone only Seerr knows: the server has nothing to favourite.
    final inLibrary = seerrPersonTmdbId(widget.person.id) == null;

    final facts = <String>[
      if (details?.dateOfBirth != null)
        context.localized.personBirthday(DateFormat.yMMMd(locale).format(details!.dateOfBirth!)),
      if (details?.dateOfDeath != null)
        context.localized.personDied(DateFormat.yMMMd(locale).format(details!.dateOfDeath!)),
      if (details?.age != null) context.localized.personAge(details!.age!),
      if (details?.birthPlace.isNotEmpty ?? false) context.localized.personBirthPlace(details!.birthPlace.join(", ")),
    ];

    return DetailScaffold(
      label: name,
      item: details,
      onRefresh: () async {
        await ref.read(providerID.notifier).fetchPerson(widget.person);
      },
      backDrops: _backdropOf([...?details?.movies, ...?details?.series]),
      content: (context, padding) => Padding(
        padding: EdgeInsets.only(bottom: 64 + MediaQuery.paddingOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Into the backdrop's fade rather than below it, like every other
            // page.
            DetailArtworkGap(share: isPhone ? 0.6 : 0.45),
            Padding(
              padding: padding,
              child: _PersonHeader(
                name: name,
                image: image,
                facts: facts,
                isPhone: isPhone,
                links: details == null ? const [] : details.externalLinks(),
                favourite: details?.userData.isFavourite ?? false,
                showFavourite: inLibrary,
                onFavourite: details == null
                    ? null
                    : () async =>
                        await ref.read(userProvider.notifier).setAsFavorite(!details.userData.isFavourite, details.id),
              ),
            ),
            if (details?.overview.summary.isNotEmpty ?? false)
              Padding(
                padding: padding.copyWith(top: 20),
                // A reading measure: across a desktop the biography ran as
                // one line a thousand pixels long.
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ExpandingText(text: details!.overview.summary),
                  ),
                ),
              ),
            const SizedBox(height: 24),
            // A section's gap between the rows, as on every other page: they
            // sat a few pixels apart and read as one block.
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: sectionSpacing,
              children: [
                if (details?.movies.isNotEmpty ?? false)
                  PosterRow(
                    contentPadding: padding,
                    posters: details?.movies ?? [],
                    label: context.localized.mediaTypeMovie(details?.movies.length ?? 2),
                  ),
                if (details?.series.isNotEmpty ?? false)
                  PosterRow(
                    contentPadding: padding,
                    posters: details?.series ?? [],
                    label: context.localized.mediaTypeSeries(details?.series.length ?? 2),
                  ),
                if (details?.seerrMovies.isNotEmpty ?? false)
                  SeerrPosterRow(
                    contentPadding: padding,
                    posters: details?.seerrMovies ?? [],
                    label: context.localized.seerrMovies,
                  ),
                if (details?.seerrSeries.isNotEmpty ?? false)
                  SeerrPosterRow(
                    contentPadding: padding,
                    posters: details?.seerrSeries ?? [],
                    label: context.localized.seerrSeries,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PersonHeader extends StatelessWidget {
  final String name;
  final ImageData? image;
  final List<String> facts;
  final bool isPhone;
  final List<ExternalLink> links;
  final bool favourite;
  final bool showFavourite;
  final Future<void> Function()? onFavourite;

  const _PersonHeader({
    required this.name,
    required this.image,
    required this.facts,
    required this.isPhone,
    required this.links,
    required this.favourite,
    this.showFavourite = true,
    required this.onFavourite,
  });

  @override
  Widget build(BuildContext context) {
    // Sized below this header rather than in it, so a window being resized
    // builds the portrait's box again and not the whole header.
    final portrait = WindowSized(
      constraints: (context) => BoxConstraints.tight(
        Size.square(isPhone ? 150.0 : (MediaQuery.sizeOf(context).width * 0.16).clamp(160.0, 240.0)),
      ),
      child: PersonAvatar(person: Person(id: '', name: name, image: image)),
    );

    final text = Column(
      crossAxisAlignment: isPhone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: isPhone ? MainAxisAlignment.center : MainAxisAlignment.start,
          spacing: 12,
          children: [
            Flexible(
              child: SelectableText(
                name,
                textAlign: isPhone ? TextAlign.center : TextAlign.start,
                // The title scale of the other details pages: at the
                // headline size a name sat small under a full backdrop.
                style: Theme.of(context)
                    .textTheme
                    .headlineLarge
                    ?.copyWith(fontSize: isPhone ? 32 : 40, fontWeight: FontWeight.bold, height: 1.15),
              ),
            ),
            if (showFavourite)
              SelectableIconButton(
                // The first thing a remote can press here, the way the play
                // button is on a film. Without it the page opened with nothing
                // selected.
                autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                tooltip: favourite ? context.localized.removeAsFavorite : context.localized.addAsFavorite,
                onPressed: onFavourite,
                selected: favourite,
                backgroundColor: favourite ? kFavouriteRed : null,
                iconColor: favourite ? Colors.white : null,
                selectedIcon: IconsaxPlusBold.heart,
                icon: IconsaxPlusLinear.heart,
              ),
            if (links.isNotEmpty) LinksMenuButton(links: links),
          ],
        ),
        if (facts.isNotEmpty)
          MetadataLabels(
            extraLabels: facts,
            alignment: isPhone ? WrapAlignment.center : WrapAlignment.start,
          ),
      ],
    );

    if (isPhone) {
      return Column(
        spacing: 16,
        children: [portrait, text],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      spacing: 28,
      children: [
        portrait,
        Expanded(child: text),
      ],
    );
  }
}
