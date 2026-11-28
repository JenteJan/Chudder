import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/screens/shared/media/external_urls.dart' as ext;
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/clipboard_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// Sign-in by Quick Connect, on the page: asks the server for a code as soon
/// as it is shown, puts the code up large, and keeps asking whether someone
/// has approved it. [onApproved] gets the secret to sign in with.
class QuickConnectPanel extends ConsumerStatefulWidget {
  final Future<void> Function(String secret) onApproved;
  const QuickConnectPanel({required this.onApproved, super.key});

  @override
  ConsumerState<QuickConnectPanel> createState() => _QuickConnectPanelState();
}

enum _CodeState { requesting, waiting, expired, failed, approved }

class _QuickConnectPanelState extends ConsumerState<QuickConnectPanel> {
  QuickConnectResult? info;
  _CodeState codeState = _CodeState.requesting;
  RestartableTimer? timer;

  @override
  void initState() {
    super.initState();
    requestCode();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> requestCode() async {
    timer?.cancel();
    setState(() => codeState = _CodeState.requesting);
    try {
      final response = await ref.read(jellyApiProvider).quickConnectInitiate();
      if (!mounted) return;
      final body = response.body;
      if (response.isSuccessful && body?.code != null && body?.secret != null) {
        setState(() {
          info = body;
          codeState = _CodeState.waiting;
        });
        timer = RestartableTimer(const Duration(seconds: 1), poll);
      } else {
        setState(() => codeState = _CodeState.failed);
      }
    } catch (_) {
      if (mounted) setState(() => codeState = _CodeState.failed);
    }
  }

  Future<void> poll() async {
    final secret = info?.secret;
    if (secret == null || !mounted || codeState != _CodeState.waiting) return;
    try {
      final result = await ref.read(jellyApiProvider).quickConnectConnectGet(secret: secret);
      if (!mounted || secret != info?.secret || codeState != _CodeState.waiting) return;
      final newSecret = result.body?.secret;
      if (result.isSuccessful && result.body?.authenticated == true && newSecret != null) {
        setState(() => codeState = _CodeState.approved);
        await widget.onApproved(newSecret);
        // Sign-in failed after all: start over with a fresh code.
        if (mounted && codeState == _CodeState.approved) requestCode();
        return;
      }
      if (!result.isSuccessful) {
        // The server forgets a code once it runs out.
        setState(() => codeState = _CodeState.expired);
        return;
      }
    } catch (_) {
      // A dropped request is not an expired code; ask again.
    }
    timer?.reset();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = info?.code;
    final touch = AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch;
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    final showCode = code != null && (codeState == _CodeState.waiting || codeState == _CodeState.approved);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        // A label under the step's one heading ("Sign in"), not a second
        // heading of its own.
        Text(
          context.localized.loginSignInWithCode,
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          textAlign: TextAlign.center,
        ),
        Opacity(
          opacity: 0.8,
          child: Text(
            context.localized.loginCodeInstructions,
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 96,
          child: switch (codeState) {
            _CodeState.requesting => const Center(child: LookSpinner()),
            _ when showCode => _CodeBox(code: code, pressable: !dPad),
            _CodeState.expired => _CodeNotice(
              icon: IconsaxPlusLinear.timer_1,
              text: context.localized.loginCodeExpired,
            ),
            _ => _CodeNotice(icon: IconsaxPlusLinear.danger, text: context.localized.quickConnectPostFailed),
          },
        ),
        SizedBox(
          height: 20,
          child: switch (codeState) {
            _CodeState.waiting || _CodeState.approved => Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 10,
              children: [
                const SizedBox.square(
                  dimension: 18,
                  child: LookSpinner(),
                ),
                Flexible(
                  child: Opacity(
                    opacity: 0.75,
                    child: Text(
                      codeState == _CodeState.approved
                          ? context.localized.loginSigningIn
                          : context.localized.loginCodeWaiting,
                      style: theme.textTheme.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
            _ => const SizedBox.shrink(),
          },
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            // The look's buttons: the new code a filled one once it is what
            // is needed, plain beside the code while it is still good.
            if (!dPad && codeState == _CodeState.waiting)
              LookButton(
                role: LookRole.plain,
                onTap: openWebQuickConnect,
                child: _iconLabel(IconsaxPlusLinear.export_1, context.localized.openJellyfinQuickConnect),
              ),
            if (codeState == _CodeState.expired || codeState == _CodeState.failed)
              LookButton(
                role: LookRole.secondary,
                autofocus: !touch,
                onTap: requestCode,
                child: _iconLabel(IconsaxPlusLinear.refresh, context.localized.loginNewCode),
              )
            else
              LookButton(
                role: LookRole.plain,
                onTap: codeState == _CodeState.waiting ? requestCode : null,
                child: _iconLabel(IconsaxPlusLinear.refresh, context.localized.loginNewCode),
              ),
          ],
        ),
      ],
    );
  }

  Widget _iconLabel(IconData icon, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Icon(icon, size: 18),
          Flexible(child: Text(label)),
        ],
      );

  Future<void> openWebQuickConnect() async {
    final baseUrl = ref.read(serverUrlProvider);
    if (baseUrl == null || baseUrl.isEmpty) return;
    final url = buildServerUriFromBase(baseUrl, pathSegments: ['web'], relativeUrl: '#/quickconnect')?.toString();
    if (url != null && url.isNotEmpty) {
      await ext.launchUrl(context, url);
    }
  }
}

/// The code, large. Something to read, so on a remote it is not a stop -
/// the first press landed on it and did nothing anyone could see; with a
/// mouse or a finger a tap copies it. A quiet pane with a hairline in every
/// look, not the tonal fill a disabled button wears.
class _CodeBox extends StatelessWidget {
  final String code;
  final bool pressable;
  const _CodeBox({required this.code, required this.pressable});

  static const _radius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final fill = ink.withValues(alpha: 0.06);
    final border = ink.withValues(alpha: 0.14);
    Widget digits(BuildContext context) => Text(
          code,
          style: theme.textTheme.displaySmall?.copyWith(
            color: DefaultTextStyle.of(context).style.color ?? ink,
            fontWeight: FontWeight.w700,
            letterSpacing: 10,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          semanticsLabel: code.split('').join(' '),
        );
    const padding = EdgeInsets.symmetric(horizontal: 28, vertical: 14);
    if (!pressable) {
      return Center(
        child: Container(
          padding: padding,
          decoration: BoxDecoration(color: fill, borderRadius: _radius, border: Border.all(color: border)),
          child: DefaultTextStyle.merge(style: TextStyle(color: ink), child: Builder(builder: digits)),
        ),
      );
    }
    return Center(
      child: LookButton(
        role: LookRole.secondary,
        radius: _radius,
        height: null,
        padding: padding,
        fill: fill,
        content: ink,
        border: border,
        tooltip: MaterialLocalizations.of(context).copyButtonLabel,
        onTap: () => context.copyToClipboard(code),
        child: Builder(builder: digits),
      ),
    );
  }
}

class _CodeNotice extends StatelessWidget {
  final IconData icon;
  final String text;
  const _CodeNotice({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          Icon(icon, color: theme.colorScheme.error),
          Flexible(
            child: Text(text, style: theme.textTheme.bodyLarge, textAlign: TextAlign.start),
          ),
        ],
      ),
    );
  }
}
