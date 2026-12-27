import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/seerr/seerr_dashboard_model.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/settings_fields.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/modal_side_sheet.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
Future<void> showMediaManagementSheet({
  required BuildContext context,
  required SeerrDashboardPosterModel mediaInfo,
  required VoidCallback onActionComplete,
}) async {
  if (AdaptiveLayout.viewSizeOf(context) != ViewSize.phone) {
    await showModalSideSheet(
      context,
      header: Column(
        spacing: 2,
        mainAxisAlignment: MainAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        // What is being managed is the title; what the sheet is, the
        // quieter line under it.
        children: [
          Flexible(child: Text(mediaInfo.title)),
          Flexible(child: Text(context.localized.settings, style: LookPanel.subtitleStyle(context))),
        ],
      ),
      content: _MediaManagementActions(
        poster: mediaInfo,
        onActionComplete: onActionComplete,
      ),
    );
  } else {
    await showBottomSheetPill(
      context: context,
      // Its subject on top, as the side sheet has it: a bare band over the
      // first row said nothing of what the actions were for.
      title: mediaInfo.title,
      content: (context, scrollController) => _MediaManagementActions(
        poster: mediaInfo,
        onActionComplete: onActionComplete,
        scrollController: scrollController,
      ),
    );
  }
}

class _MediaManagementActions extends ConsumerStatefulWidget {
  final SeerrDashboardPosterModel poster;
  final VoidCallback onActionComplete;
  final ScrollController? scrollController;

  const _MediaManagementActions({
    required this.poster,
    required this.onActionComplete,
    this.scrollController,
  });

  @override
  ConsumerState<_MediaManagementActions> createState() => _MediaManagementActionsState();
}

class _MediaManagementActionsState extends ConsumerState<_MediaManagementActions> {
  bool _isLoading = false;
  String? _errorMessage;

  late final isTvSeries = widget.poster.type == SeerrMediaType.tvshow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final canManageRequest = ref.watch(seerrUserProvider.select((value) => value?.canManageRequests ?? false));

    final mediaInfo = widget.poster.mediaInfo;
    final itemModel = widget.poster.itemBaseModel;

    if (mediaInfo == null) {
      return Center(
        child: Text(context.localized.unknown),
      );
    }

    final actions = [
      if (DeviceCan.openLinks)
        ItemActionButton(
          icon: const Icon(IconsaxPlusBold.discover),
          label: Text(context.localized.openInSeerr),
          backgroundColor: Colors.deepPurpleAccent.shade700,
          action: () {
            final seerrUrl = ref.read(userProvider.select((value) => value?.seerrCredentials?.serverUrl));
            if (isTvSeries) {
              launchUrl(context, '$seerrUrl/tv/${widget.poster.tmdbId}');
            } else {
              launchUrl(context, '$seerrUrl/movie/${widget.poster.tmdbId}');
            }
          },
        ),
      if (itemModel != null)
        ItemActionButton(
          icon: Icon(itemModel.type.icon),
          label: Text(context.localized.showDetails),
          action: () {
            itemModel.navigateTo(context);
          },
        ),
      if (canManageRequest) ...[
        if (mediaInfo.serviceUrl != null) ...[
          ItemActionDivider(),
          if (DeviceCan.openLinks)
            ItemActionButton(
              icon: const Icon(IconsaxPlusLinear.export_1),
              label: Text(isTvSeries ? context.localized.openInSonarr : context.localized.openInRadarr),
              action: _isLoading ? null : _openInExternalService,
            ),
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.close_circle),
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
            label: Text(isTvSeries ? context.localized.removeFromSonarr : context.localized.removeFromRadarr),
            action: _isLoading ? null : _removeFromService,
          ),
        ],
        ItemActionDivider(),
        if (widget.poster.mediaStatus != SeerrMediaStatus.available)
          ItemActionButton(
            icon: const Icon(IconsaxPlusLinear.tick_circle),
            backgroundColor: Colors.green.shade900,
            label: Text(isTvSeries ? context.localized.markAllSeasonsAsAvailable : context.localized.markAsAvailable),
            action: _isLoading ? null : _markAsAvailable,
          ),
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.trash),
          label: Text(context.localized.deleteData),
          backgroundColor: theme.colorScheme.errorContainer,
          foregroundColor: theme.colorScheme.onErrorContainer,
          action: _isLoading ? null : _deleteData,
        ),
      ],
    ];

    return ListView(
      controller: widget.scrollController,
      shrinkWrap: true,
      padding: const EdgeInsets.all(16),
      children: [
        if (_errorMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Material(
              color: theme.colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Icon(
                      IconsaxPlusLinear.danger,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_isLoading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: LookSpinner(),
            ),
          )
        else
          ...actions
              .listTileItems(
                context,
                useIcons: true,
                shouldPop: false,
              )
              .addInBetween(const SizedBox(height: 6)),
      ],
    );
  }

  /// Asks Seerr for [action] on this title. Refused, the sheet stays open and
  /// says so.
  Future<void> _handleAction(Future<Response> Function(int mediaId) action, String successMessage) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final mediaId = widget.poster.mediaInfo?.id;
      if (mediaId == null) throw Exception('Media ID is null');
      final response = await action(mediaId);
      if (!mounted) return;
      if (!response.isSuccessful) {
        setState(() => _errorMessage = response.refusal(context.localized));
        return;
      }
      FladderSnack.show(successMessage);
      Navigator.of(context).pop();
      widget.onActionComplete();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _openInExternalService() async {
    final serviceUrl = widget.poster.mediaInfo?.serviceUrl;
    if (serviceUrl == null) return;

    launchUrl(context, serviceUrl);
  }

  Future<void> _removeFromService() async {
    final seerrService = ref.read(seerrApiProvider);
    final confirmed = await showLookConfirm(
      context,
      danger: true,
      title: context.localized.delete,
      message:
          isTvSeries ? context.localized.removeSeriesFromSonarrConfirm : context.localized.removeMovieFromRadarrConfirm,
      confirmLabel: context.localized.delete,
    );

    if (confirmed != true || !mounted) return;

    await _handleAction(
      (mediaId) => seerrService.deleteMediaFile(mediaId: mediaId),
      isTvSeries ? context.localized.removedFromSonarr : context.localized.removedFromRadarr,
    );
  }

  Future<void> _markAsAvailable() async {
    final seerrService = ref.read(seerrApiProvider);
    final confirmed = await showLookConfirm(
      context,
      title: isTvSeries ? context.localized.markAllSeasonsAsAvailable : context.localized.markAsAvailable,
      message:
          isTvSeries ? context.localized.markAllSeasonsAsAvailableConfirm : context.localized.markAsAvailableConfirm,
      confirmLabel: context.localized.ok,
    );

    if (confirmed != true || !mounted) return;

    await _handleAction(
      (mediaId) => seerrService.updateMediaStatus(mediaId: mediaId, status: 'available', body: {}),
      context.localized.markedAsAvailable,
    );
  }

  Future<void> _deleteData() async {
    final seerrService = ref.read(seerrApiProvider);
    final confirmed = await showLookConfirm(
      context,
      danger: true,
      title: context.localized.delete,
      message: context.localized.deleteSeerrDataConfirm(isTvSeries ? "Sonarr" : "Radarr"),
      confirmLabel: context.localized.delete,
    );

    if (confirmed != true || !mounted) return;

    await _handleAction(
      (mediaId) => seerrService.deleteMedia(mediaId: mediaId),
      context.localized.dataDeleted,
    );
  }
}
