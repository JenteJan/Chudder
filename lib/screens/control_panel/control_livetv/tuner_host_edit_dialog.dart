import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/control_panel/control_tuner_edit_provider.dart';
import 'package:chudder/screens/control_panel/control_livetv/device_discovery_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

class TunerHostEditDialog extends ConsumerWidget {
  final TunerHostInfo? tunerHost;

  const TunerHostEditDialog({super.key, this.tunerHost});

  Future<void> _discoverDevices(BuildContext context, WidgetRef ref) async {
    final selected = await showTvDialog<TunerHostInfo>(
      context: context,
      barrierDismissible: false,
      builder: (context) => DeviceDiscoveryDialog(
        onDiscover: () => ref.read(controlTunerEditProvider(tunerHost).notifier).discoverDevices(),
      ),
    );

    if (selected != null) {
      ref.read(controlTunerEditProvider(tunerHost).notifier).addDiscoveredDevice(selected);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(controlTunerEditProvider(tunerHost));
    final notifier = ref.read(controlTunerEditProvider(tunerHost).notifier);

    return LookAlertDialog(
      title: Text(tunerHost == null ? context.localized.addTunerDevice : context.localized.editTunerDevice),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!state.isEditMode) ...[
              LookButton(
                role: LookRole.secondary,
                onTap: () => _discoverDevices(context, ref),
                icon: const Icon(Icons.search),
                child: Text(context.localized.detectDevices),
              ),
              const SizedBox(height: 16),
            ],
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.localized.type(1),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                EnumBox(
                  current: state.selectedType.displayName,
                  itemBuilder: (context) => state.isEditMode
                      ? []
                      : TunerType.values
                          .map(
                            (type) => ItemActionButton(
                              label: Text(type.displayName),
                              action: () => notifier.updateType(type),
                            ),
                          )
                          .toList(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _StateTextField(
              text: state.friendlyName,
              label: context.localized.friendlyName,
              onChanged: notifier.updateFriendlyName,
            ),
            const SizedBox(height: 8),
            if (state.selectedType == TunerType.m3u) ..._buildM3uFields(context, state, notifier),
            if (state.selectedType == TunerType.hdhomerun) ..._buildHdhomerunFields(context, state, notifier),
          ],
        ),
      ),
      actions: [
        LookDialogAction.cancel(
          label: context.localized.cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
        LookDialogAction(
          label: context.localized.save,
          onTap: () {
            final tunerHost = notifier.buildTunerHostInfo();
            Navigator.of(context).pop(tunerHost);
          },
        ),
      ],
    );
  }

  List<Widget> _buildM3uFields(BuildContext context, ControlTunerEditModel state, ControlTunerEdit notifier) {
    return [
      _StateTextField(
        text: state.url,
        label: context.localized.fileOrUrl,
        onChanged: notifier.updateUrl,
      ),
      const SizedBox(height: 8),
      _StateTextField(
        text: state.userAgent,
        label: context.localized.userAgentOptional,
        onChanged: notifier.updateUserAgent,
      ),
      const SizedBox(height: 8),
      _StateTextField(
        text: state.tunerCount.toString(),
        label: context.localized.concurrentStreams,
        placeHolder: context.localized.concurrentStreamsHint,
        keyboardType: TextInputType.number,
        onChanged: notifier.updateTunerCount,
      ),
      const SizedBox(height: 8),
      _StateTextField(
        text: state.fallbackBitrateMbps.toString(),
        label: context.localized.fallbackMaxBitrate,
        keyboardType: TextInputType.number,
        onChanged: notifier.updateFallbackBitrate,
      ),
      const SizedBox(height: 8),
      LookTile.toggle(
        value: state.allowFmp4Container,
        title: Text(context.localized.allowFmp4Container),
        onTap: () => notifier.updateAllowFmp4Container(!state.allowFmp4Container),
      ),
      LookTile.toggle(
        value: state.allowStreamSharing,
        title: Text(context.localized.allowStreamSharing),
        onTap: () => notifier.updateAllowStreamSharing(!state.allowStreamSharing),
      ),
      LookTile.toggle(
        value: state.enableStreamLooping,
        title: Text(context.localized.enableStreamLooping),
        onTap: () => notifier.updateEnableStreamLooping(!state.enableStreamLooping),
      ),
      LookTile.toggle(
        value: state.ignoreDts,
        title: Text(context.localized.ignoreDts),
        onTap: () => notifier.updateIgnoreDts(!state.ignoreDts),
      ),
      LookTile.toggle(
        value: state.readAtNativeFramerate,
        title: Text(context.localized.readAtNativeFramerate),
        onTap: () => notifier.updateReadAtNativeFramerate(!state.readAtNativeFramerate),
      ),
    ];
  }

  List<Widget> _buildHdhomerunFields(BuildContext context, ControlTunerEditModel state, ControlTunerEdit notifier) {
    return [
      _StateTextField(
        text: state.url,
        label: context.localized.tunerIpAddress,
        onChanged: notifier.updateUrl,
      ),
      const SizedBox(height: 8),
      _StateTextField(
        text: state.fallbackBitrateMbps.toString(),
        label: context.localized.fallbackMaxBitrate,
        keyboardType: TextInputType.number,
        onChanged: notifier.updateFallbackBitrate,
      ),
      const SizedBox(height: 8),
      _StateTextField(
        text: state.tunerCount.toString(),
        label: context.localized.concurrentStreams,
        placeHolder: context.localized.concurrentStreamsHint,
        keyboardType: TextInputType.number,
        onChanged: notifier.updateTunerCount,
      ),
      const SizedBox(height: 8),
      LookTile.toggle(
        value: state.importFavoritesOnly,
        title: Text(context.localized.importFavoritesOnly),
        onTap: () => notifier.updateImportFavoritesOnly(!state.importFavoritesOnly),
      ),
      LookTile.toggle(
        value: state.allowHWTranscoding,
        title: Text(context.localized.allowHWTranscoding),
        onTap: () => notifier.updateAllowHWTranscoding(!state.allowHWTranscoding),
      ),
    ];
  }
}

/// A field showing [text] from the editor's state. Its controller lives with
/// it: one made in build was a new controller on every keystroke (the state
/// changes with each), never disposed, and it put the caret back at the end
/// - typing in the middle of an address jumped away.
class _StateTextField extends StatefulWidget {
  const _StateTextField({
    required this.text,
    required this.label,
    required this.onChanged,
    this.placeHolder,
    this.keyboardType,
  });

  final String text;
  final String label;
  final String? placeHolder;
  final TextInputType? keyboardType;
  final ValueChanged<String> onChanged;

  @override
  State<_StateTextField> createState() => _StateTextFieldState();
}

class _StateTextFieldState extends State<_StateTextField> {
  late final TextEditingController _controller = TextEditingController(text: widget.text);

  @override
  void didUpdateWidget(_StateTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only a change from elsewhere (another tuner type picked); what was typed
    // is already there, with the caret where it was.
    if (widget.text != _controller.text && widget.text != oldWidget.text) {
      _controller.value = TextEditingValue(
        text: widget.text,
        selection: TextSelection.collapsed(offset: widget.text.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OutlinedTextField(
        controller: _controller,
        label: widget.label,
        placeHolder: widget.placeHolder,
        keyboardType: widget.keyboardType,
        onChanged: widget.onChanged,
      );
}
