import 'package:flutter/material.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';

class ListingProviderCard extends StatelessWidget {
  final ListingsProviderInfo provider;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const ListingProviderCard({
    super.key,
    required this.provider,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return FocusButton(
      onTap: onEdit,
      onLongPress: onDelete,
      // The card's own corners, so the ring follows them.
      borderRadius: BorderRadius.circular(8),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: Theme.of(context).colorScheme.surfaceContainer,
        ),
        child: ListTile(
          title: Text(provider.type ?? 'XMLTV'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (provider.path != null) Text('${context.localized.path}: ${provider.path}'),
              if (provider.username != null) Text('${context.localized.username}: ${provider.username}'),
            ],
          ),
        ),
      ),
    );
  }
}
