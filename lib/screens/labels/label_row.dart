import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/labels/label_items_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/labels/label_actions.dart';
import 'package:chudder/screens/labels/label_text.dart';
import 'package:chudder/screens/shared/media/poster_row.dart';

/// A label's row on Home, or on the page of a [library] with only what is in
/// that: its first titles, and its page behind its name. It
/// watches its own label only, so a change to one is no news to the others,
/// nor to the page they are on.
class LabelRow extends ConsumerWidget {
  const LabelRow({required this.id, required this.contentPadding, this.library, super.key});

  final String id;
  final EdgeInsets contentPadding;
  final LibraryKey? library;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contents = switch (library) {
      final library? => ref.watch(libraryLabelProvider((id: id, library: library))),
      null => ref.watch(labelContentsProvider((id: id, row: true))),
    };
    if (contents == null || contents.items.isEmpty) return const SizedBox.shrink();
    return LabelScope(
      id: id,
      child: PosterRow(
        contentPadding: contentPadding,
        label: contents.label.title(context),
        homeRow: '${HomeRowKeys.label}$id',
        seeAll: contents.more || contents.marked > contents.items.length + contents.watched.length,
        posters: contents.items,
        onLabelClick: () => context.router.push(LabelRoute(labelId: id)),
      ),
    );
  }
}
