import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/discovery_consent_provider.dart';
import 'package:chudder/providers/discovery_provider.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/fladder_config.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/theme_extensions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class DiscoverServersWidget extends ConsumerStatefulWidget {
  final List<CredentialsModel> serverCredentials;
  final Function(DiscoveryInfo server) onPressed;
  const DiscoverServersWidget({
    required this.serverCredentials,
    required this.onPressed,
    super.key,
  });

  @override
  ConsumerState<DiscoverServersWidget> createState() => _DiscoverServersWidgetState();
}

class _DiscoverServersWidgetState extends ConsumerState<DiscoverServersWidget> {
  bool _requested = false;

  Future<void> _scan() async {
    final scannedBefore = _requested;
    // The system asks here, when the user has pressed the button, and the scan
    // starts once it has.
    await ref.read(serverDiscoveryWaitsProvider.notifier).prepare();
    if (!mounted) return;
    setState(() => _requested = true);
    // The first press starts the provider; a later one scans again.
    if (scannedBefore) {
      ref.invalidate(serverDiscoveryProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverCredentials = widget.serverCredentials;
    final onPressed = widget.onPressed;
    if (FladderConfig.baseUrl?.isNotEmpty == true) return const SizedBox.shrink();
    final existingServers = serverCredentials
        .map(
          (credentials) => DiscoveryInfo(
            id: credentials.serverId,
            name: credentials.serverName,
            address: credentials.url,
            endPointAddress: null,
          ),
        )
        .toSet()
        .toList();
    // Scanning is what makes iOS, macOS and Windows ask for local network access
    // or firewall rights, and Android from version 17, so there it waits until
    // the user asks, or has asked before.
    final waits = ref.watch(serverDiscoveryWaitsProvider);
    final scanning = _requested || waits == false;
    final discoverdServersStream = scanning ? ref.watch(serverDiscoveryProvider) : null;
    // A plain column: the list never scrolls, and a nested scrollable hides its
    // cards from a remote moving down from the address field.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (existingServers.isNotEmpty) ...[
          Row(
            children: [
              Text(
                context.localized.saved,
                style: context.textTheme.bodyLarge,
              ),
            ],
          ),
          const SizedBox(height: 4),
          ...existingServers
              .map(
                (server) => _ServerInfoCard(
                  server: server,
                  onPressed: onPressed,
                ),
              )
              .toList()
              .addInBetween(const SizedBox(height: 8)),
        ],
        if (!kIsWeb) ...[
          const Divider(),
          Row(
            children: [
              Text(
                context.localized.discovered,
                style: context.textTheme.bodyLarge,
              ),
              const Spacer(),
              // Only the way to look again, once there has been a look; a
              // lone glyph beside the heading said nothing.
              if (scanning)
                LookIconButton(
                  tooltip: context.localized.findServers,
                  onTap: discoverdServersStream?.isLoading == true ? null : _scan,
                  icon: const Icon(IconsaxPlusBold.airdrop),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (discoverdServersStream == null && waits == null)
            const Center(
              child: SizedBox.square(
                dimension: 24.0,
                child: LookSpinner(),
              ),
            )
          else if (discoverdServersStream == null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LookButton(
                  role: LookRole.secondary,
                  onTap: _scan,
                  icon: const Icon(IconsaxPlusBold.airdrop),
                  child: Text(context.localized.findServers),
                ),
                const SizedBox(height: 8),
                Opacity(
                  opacity: 0.65,
                  child: Text(
                    context.localized.findServersHint,
                    textAlign: TextAlign.center,
                    style: context.textTheme.bodyMedium,
                  ),
                ),
              ],
            )
          else
            discoverdServersStream.when(
            data: (data) {
              final servers = data.where((discoverdServer) => !existingServers.contains(discoverdServer));
              return servers.isNotEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ...servers.map(
                          (serverInfo) => _ServerInfoCard(
                            server: serverInfo,
                            onPressed: onPressed,
                          ),
                        )
                      ].toList().addInBetween(const SizedBox(height: 8)),
                    )
                  : Center(
                      child: Opacity(
                      opacity: 0.65,
                      child: Text(
                        context.localized.noServersFound,
                        style: context.textTheme.bodyLarge,
                      ),
                    ));
            },
            error: (error, stackTrace) => Text(context.localized.error),
            loading: () => const Center(
              child: SizedBox.square(
                dimension: 24.0,
                child: LookSpinner(),
              ),
            ),
          ),
        ],
        const SizedBox(height: 32),
      ],
    );
  }
}

class _ServerInfoCard extends StatelessWidget {
  final Function(DiscoveryInfo server) onPressed;
  final DiscoveryInfo server;
  const _ServerInfoCard({
    required this.server,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    // Selected, a card keeps its colours and wears the ring, as the account
    // cards do. A button turned inside out left this text pale on pale.
    // Glass: its see-through pane with the hairline and the server's picture
    // white on a faint pane - no opaque slab, no accent.
    final scheme = Theme.of(context).colorScheme;
    final look = ButtonLookData.of(context).look;
    final glass = look == ButtonLook.glass;
    return FocusButton(
      onTap: () => onPressed(server),
      darkOverlay: false,
      borderRadius: FladderTheme.defaultShape.borderRadius,
      child: Card(
        margin: EdgeInsets.zero,
        color: glass ? LookPanel.fillFor(look, scheme) : null,
        shape: glass
            ? RoundedRectangleBorder(
                borderRadius: FladderTheme.defaultShape.borderRadius,
                side: LookPanel.hairlineFor(look, scheme),
              )
            : FladderTheme.defaultShape,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.max,
            children: [
              Card(
                color: glass ? scheme.onSurface.withValues(alpha: 0.10) : scheme.primaryContainer,
                elevation: glass ? 0 : null,
                child: Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Icon(
                    IconsaxPlusBold.driver,
                    // The page's own ink: white on white in a light theme.
                    color: glass ? scheme.onSurface : scheme.onPrimaryContainer,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      server.name,
                      style: context.textTheme.bodyLarge,
                    ),
                    Opacity(
                      opacity: 0.6,
                      child: Text(
                        server.address,
                        style: context.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const Opacity(opacity: 0.7, child: Icon(IconsaxPlusLinear.arrow_right_3, size: 20))
            ].addInBetween(const SizedBox(width: 12)),
          ),
        ),
      ),
    );
  }
}
