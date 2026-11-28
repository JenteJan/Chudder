import 'package:flutter/material.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/localization_helper.dart';

Future<ApiResult<dynamic>?> showDeleteDialog(BuildContext context, ItemBaseModel item, WidgetRef ref) async {
  Response<dynamic>? response;
  await showLookConfirm(
    context,
    barrierDismissible: false,
    scrollable: true,
    danger: true,
    title: context.localized.deleteItem(item.type.label(context.localized)),
    message: context.localized.deleteFileFromSystem(item.name),
    confirmLabel: context.localized.delete,
    onConfirm: (_) async => response = await ref.read(jellyApiProvider).deleteItem(item.id),
  );
  return response?.apiResult;
}
