import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

/// What a page shows in place of its content when that content lives on the
/// server and the server cannot be reached: the app's [EmptyState], saying
/// so.
///
/// Calm on purpose. Being offline is a state the app is built to work in, not
/// an error: the page says what is missing, that it comes back by itself, and
/// - when there is something downloaded - where the things that do work are.
/// A spinner that never stops or a raw connection error said none of that.
class OfflineEmptyState extends ConsumerWidget {
  const OfflineEmptyState({
    this.title,
    this.body,
    this.showDownloads = true,
    this.icon = IconsaxPlusLinear.cloud_cross,
    super.key,
  });

  /// A cloud with a cross; another state can bring its own.
  final IconData icon;

  /// Defaults to saying the page is not available offline.
  final String? title;

  /// Defaults to saying it comes back with the connection.
  final String? body;

  /// Offers the way to the downloads, when there are any. Off on the
  /// downloads' own page, and anywhere the button would lead nowhere new.
  final bool showDownloads;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasDownloads =
        showDownloads && DeviceCan.download && ref.watch(syncProvider.select((value) => value.items.isNotEmpty));
    return EmptyState(
      icon: icon,
      title: title ?? context.localized.offlinePageTitle,
      hint: body ?? context.localized.offlinePageBody,
      actions: [
        if (hasDownloads)
          EmptyStateAction(
            label: context.localized.offlineOpenDownloads,
            icon: IconsaxPlusLinear.document_download,
            onTap: () => showHomeTab(context.router.root, HomeTabs.sync),
          ),
      ],
    );
  }
}
