import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/control_panel/control_device_discovery_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class DeviceDiscoveryDialog extends ConsumerStatefulWidget {
  final Future<List<TunerHostInfo>> Function() onDiscover;

  const DeviceDiscoveryDialog({super.key, required this.onDiscover});

  @override
  ConsumerState<DeviceDiscoveryDialog> createState() => _DeviceDiscoveryDialogState();
}

class _DeviceDiscoveryDialogState extends ConsumerState<DeviceDiscoveryDialog> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(controlDeviceDiscoveryProvider.notifier).discoverDevices(widget.onDiscover);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(controlDeviceDiscoveryProvider);

    return LookAlertDialog(
      title: Text(context.localized.discoveredDevices),
      content: SizedBox(
        width: double.maxFinite,
        height: 300,
        child: state.isLoading
            ? const Center(child: LookSpinner())
            : state.devices.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.devices_other, size: 48),
                        const SizedBox(height: 16),
                        Text(context.localized.noDevicesFound),
                      ],
                    ),
                  )
                : ListView.builder(
                    itemCount: state.devices.length,
                    itemBuilder: (context, index) {
                      final device = state.devices[index];
                      return LookTile(
                        title: Text(device.friendlyName ?? device.url ?? context.localized.unknown),
                        subtitle: Text('${device.type?.toUpperCase() ?? ''} • ${device.url ?? ''}'),
                        onTap: () => Navigator.of(context).pop(device),
                      );
                    },
                  ),
      ),
      actions: [
        LookDialogAction.cancel(
          label: context.localized.cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
