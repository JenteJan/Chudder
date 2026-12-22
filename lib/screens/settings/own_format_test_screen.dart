import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/device_formats_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/wrappers/players/format_tester.dart';

/// Runs the test of this device's own player full screen, the picture where
/// a film's is: a television shows it in a layer under the app, whose decoder
/// takes less than the one drawn by the app.
Future<void> showOwnFormatTest(BuildContext context, PlaybackDevice device) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => OwnFormatTestScreen(device: device),
      ),
    );

class OwnFormatTestScreen extends ConsumerStatefulWidget {
  const OwnFormatTestScreen({required this.device, super.key});

  final PlaybackDevice device;

  @override
  ConsumerState<OwnFormatTestScreen> createState() => _OwnFormatTestScreenState();
}

class _OwnFormatTestScreenState extends ConsumerState<OwnFormatTestScreen> {
  late final FormatTester _tester = ref.read(formatTesterProvider(widget.device));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_run()));
  }

  Future<void> _run() async {
    final settings = ref.read(clientSettingsProvider.notifier);
    if (await _tester.run()) settings.setFormatTests(widget.device, _tester.results);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Back stops the test, which then closes the screen.
    canPop: false,
    onPopInvokedWithResult: (popped, _) {
      if (popped) return;
      if (_tester.running) {
        _tester.cancel();
      } else {
        Navigator.of(context).pop();
      }
    },
    child: Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: _tester,
            builder: (context, _) =>
                _tester.player?.videoWidget(const ValueKey('format-test'), BoxFit.contain) ??
                const ColoredBox(color: Colors.black),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              minimum: const EdgeInsets.all(32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: LookPanel(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: ListenableBuilder(
                      listenable: _tester,
                      builder: (context, _) => FormatTestControls(tester: _tester, device: widget.device),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
