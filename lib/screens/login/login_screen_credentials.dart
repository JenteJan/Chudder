import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/widgets/shared/safe_html.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/seerr_api_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/login/lock_screen.dart';
import 'package:chudder/screens/login/login_user_grid.dart';
import 'package:chudder/screens/login/widgets/advanced_login_options_dialog.dart';
import 'package:chudder/screens/login/widgets/connect_link_dialog.dart';
import 'package:chudder/screens/login/widgets/discover_servers_widget.dart';
import 'package:chudder/screens/login/widgets/quick_connect_panel.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/screens/shared/passcode_input.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/auth_service.dart';
import 'package:chudder/util/deep_link_helper.dart';
import 'package:chudder/util/fladder_config.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// Adding an account, in two steps: first the server's address, then - once
/// that server has answered - signing in to it. Quick Connect is the first
/// way offered when the server has it on; a password is the way around it.
class LoginScreenCredentials extends ConsumerStatefulWidget {
  final AuthLinkData? authLinkData;
  const LoginScreenCredentials({
    this.authLinkData,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _LoginScreenCredentialsState();
}

class _LoginScreenCredentialsState extends ConsumerState<LoginScreenCredentials> {
  TextEditingController serverTextController = TextEditingController(text: '');
  TextEditingController usernameController = TextEditingController();
  TextEditingController passwordController = TextEditingController();
  final FocusNode passwordFocusNode = FocusNode();

  bool loggingIn = false;

  /// Password sign-in chosen over the code on this server.
  bool usePassword = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (widget.authLinkData != null) {
        // A link that arrived from outside the app (browser, QR code, another
        // app) only fills the form: any web page can open a chudder:// link,
        // and signing in on its own would put the user on a server the page
        // chose. The server card shows where Sign in will go.
        loginUsingAuthLink(widget.authLinkData!, autoSubmit: false);
      }
    });
  }

  Future<void> loginUsingAuthLink(AuthLinkData link, {bool autoSubmit = true}) async {
    final pendingLink = link;
    serverTextController.text = pendingLink.serverUrl;
    usernameController.text = pendingLink.userName;
    passwordController.text = pendingLink.password ?? "";
    setState(() => usePassword = true);
    await ref.read(authProvider.notifier).setServer(pendingLink.serverUrl);
    if (!mounted || ref.read(authProvider).serverLoginModel == null) return;
    try {
      if (autoSubmit && passwordController.text.isNotEmpty) {
        await loginUsingCredentials();
      } else {
        passwordFocusNode.requestFocus();
      }
    } catch (e) {
      log("Error during auto-login with auth link: $e");
      if (mounted) FladderSnack.show(context.localized.error);
    } finally {
      if (mounted) setState(() => loggingIn = false);
    }
  }

  @override
  void dispose() {
    serverTextController.dispose();
    usernameController.dispose();
    passwordController.dispose();
    passwordFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final serverCredentials = ref.watch(authProvider.select((value) => value.serverLoginModel));
    final connecting = ref.watch(authProvider.select((value) => value.connecting));

    ref.listen(
      authProvider.select((value) => value.serverLoginModel?.tempCredentials.url),
      (previous, next) {
        if (next?.isNotEmpty == true) serverTextController.text = next!;
        // A new server starts on its own preferred way in.
        if (previous != next && widget.authLinkData == null && usernameController.text.isEmpty) {
          setState(() => usePassword = false);
        }
      },
    );

    final connected = serverCredentials != null && !connecting;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: AnimatedFadeSize(
          duration: const Duration(milliseconds: 250),
          alignment: Alignment.topCenter,
          child: connected
              ? KeyedSubtree(
                  key: ValueKey('sign-in:${serverCredentials.tempCredentials.url}'),
                  child: _signInStep(context, serverCredentials),
                )
              : KeyedSubtree(
                  key: const ValueKey('server'),
                  child: _serverStep(context),
                ),
        ),
      ),
    );
  }

  Widget _serverStep(BuildContext context) {
    final provider = ref.read(authProvider.notifier);
    final hasBaseUrl = ref.watch(authProvider.select((value) => value.hasBaseUrl));
    final connecting = ref.watch(authProvider.select((value) => value.connecting));
    final error = ref.watch(authProvider.select((value) => value.errorMessage));
    final accounts = ref.watch(authProvider.select((value) => value.accounts));
    final otherCredentials = accounts.map((e) => e.credentials).toList();
    final touch = AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch;

    void connect() {
      if (connecting) return;
      provider.setServer(serverTextController.text);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _StepHeader(
          title: context.localized.loginConnectTitle,
          description: hasBaseUrl ? null : context.localized.loginConnectDescription,
          onBack: accounts.isNotEmpty ? provider.goUserSelect : null,
        ),
        if (!hasBaseUrl)
          OutlinedTextField(
            controller: serverTextController,
            autoFocus: !touch,
            enabled: !connecting,
            onSubmitted: (_) => connect(),
            onChanged: (_) => setState(() {}),
            autoFillHints: const [AutofillHints.url],
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            label: context.localized.loginServerAddress,
            placeHolder: context.localized.loginServerAddressHint,
            showPlaceHolderUnfocused: true,
          ),
        // The look's main button. While it connects it stays pressable,
        // doing nothing, so the remote keeps its place on it. With no
        // address yet it waits as a quiet pane, not a dimmed slab of the
        // accent, and becomes the main button once there is one.
        Builder(builder: (context) {
          final waiting = !hasBaseUrl && serverTextController.text.trim().isEmpty;
          return LookButton(
            role: waiting ? LookRole.secondary : LookRole.primary,
            height: 48,
            onTap: waiting ? null : (connecting ? () {} : connect),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              child: connecting
                  ? Row(
                      key: const ValueKey('connecting'),
                      mainAxisSize: MainAxisSize.min,
                      spacing: 12,
                      children: [
                        Builder(
                          builder: (context) => SizedBox.square(
                            dimension: 16,
                            child: LookSpinner(color: IconTheme.of(context).color),
                          ),
                        ),
                        Text(context.localized.loginConnecting),
                      ],
                    )
                  : Row(
                      key: const ValueKey('connect'),
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        Text(context.localized.loginConnect),
                        const Icon(IconsaxPlusLinear.arrow_right_3, size: 18),
                      ],
                    ),
            ),
          );
        }),
        AnimatedFadeSize(
          child: error != null && !connecting ? _ErrorNotice(message: error) : const SizedBox(width: double.infinity),
        ),
        if (!hasBaseUrl) ...[
          DiscoverServersWidget(
            serverCredentials: otherCredentials,
            onPressed: (info) {
              serverTextController.text = info.address;
              provider.setServer(info.address);
            },
          ),
          Center(
            child: LookButton(
              role: LookRole.plain,
              onTap: () => showConnectLinkDialog(context, (link) => loginUsingAuthLink(link)),
              icon: const Icon(IconsaxPlusLinear.link_1),
              child: Text(context.localized.connectWithAuthLink),
            ),
          ),
        ],
      ],
    );
  }

  Widget _signInStep(BuildContext context, ServerLoginModel server) {
    final provider = ref.read(authProvider.notifier);
    final hasBaseUrl = ref.watch(authProvider.select((value) => value.hasBaseUrl));
    final accounts = ref.watch(authProvider.select((value) => value.accounts));
    final showCode = server.hasQuickConnect && !usePassword;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _StepHeader(
          title: context.localized.loginSignInTitle,
          // Back to the saved accounts; "Change server" on the card is the
          // step back to the address.
          onBack: accounts.isNotEmpty ? provider.goUserSelect : null,
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ServerCard(
              server: server,
              onChange: hasBaseUrl ? null : provider.changeServer,
            ),
            _InsecureConnectionNotice(url: server.tempCredentials.url),
          ],
        ),
        AnimatedFadeSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: showCode
              ? KeyedSubtree(
                  key: const ValueKey('code'),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      QuickConnectPanel(onApproved: loginUsingSecret),
                      _OrDivider(),
                      // Where the remote starts: the code above is only to
                      // read, and this is the first thing there is to press.
                      LookButton(
                        role: LookRole.secondary,
                        autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                        onTap: () => setState(() => usePassword = true),
                        icon: const Icon(IconsaxPlusLinear.password_check),
                        child: Text(context.localized.loginUsePassword),
                      ),
                    ],
                  ),
                )
              : KeyedSubtree(
                  key: const ValueKey('password'),
                  child: _passwordForm(context, server),
                ),
        ),
        if (server.serverMessage?.isNotEmpty == true) ...[
          const Divider(),
          ServerLoginMessage(server.serverMessage!),
        ],
      ],
    );
  }

  Widget _passwordForm(BuildContext context, ServerLoginModel server) {
    final theme = Theme.of(context);
    final users = server.accounts;
    final touch = AdaptiveLayout.inputDeviceOf(context) == InputDevice.touch;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (users.isNotEmpty) ...[
          Opacity(
            opacity: 0.8,
            child: Text(
              context.localized.loginPickAccount,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ),
          Center(
            child: LoginUserGrid(
              users: users,
              onPressed: (value) {
                usernameController.text = value.name;
                passwordController.text = "";
                passwordFocusNode.requestFocus();
                setState(() {});
              },
            ),
          ),
        ],
        AutofillGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              OutlinedTextField(
                controller: usernameController,
                autoFocus: !touch && users.isEmpty && usernameController.text.isEmpty,
                autoFillHints: const [AutofillHints.username],
                textInputAction: TextInputAction.next,
                autocorrect: false,
                onChanged: (value) => setState(() {}),
                label: context.localized.userName,
              ),
              OutlinedTextField(
                controller: passwordController,
                autoFillHints: const [AutofillHints.password],
                keyboardType: TextInputType.visiblePassword,
                focusNode: passwordFocusNode,
                autocorrect: false,
                textInputAction: TextInputAction.send,
                onSubmitted: (value) => enterCredentialsTryLogin?.call(),
                onChanged: (value) => setState(() {}),
                label: context.localized.password,
              ),
            ],
          ),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              // Pressable while it signs in, doing nothing, so the remote
              // keeps its place on it.
              // With nothing typed yet it waits as a quiet pane, as Connect
              // does: a dimmed slab of the accent read as half enabled.
              child: LookButton(
                role: enterCredentialsTryLogin == null ? LookRole.secondary : LookRole.primary,
                height: 48,
                onTap: enterCredentialsTryLogin == null ? null : (loggingIn ? () {} : enterCredentialsTryLogin),
                child: loggingIn
                    ? Builder(
                        builder: (context) => SizedBox.square(
                          dimension: 18,
                          child: LookSpinner(color: IconTheme.of(context).color),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Text(context.localized.login),
                          const Icon(IconsaxPlusLinear.login_1, size: 18),
                        ],
                      ),
              ),
            ),
            if (FladderConfig.seerrBaseUrl?.isNotEmpty != true)
              LookIconButton(
                role: LookRole.secondary,
                size: 48,
                tooltip: context.localized.advanced,
                onTap: () async {
                  final tempSeerrUrl = ref.read(authProvider.select((value) => value.tempSeerrUrl));
                  final result = await showAdvancedLoginOptionsDialog(
                    context,
                    initialSeerrUrl: tempSeerrUrl,
                  );
                  if (result != null) {
                    ref.read(authProvider.notifier).setTempSeerrUrl(result);
                  }
                },
                icon: const Icon(IconsaxPlusLinear.setting_3),
              ),
          ],
        ),
        if (server.hasQuickConnect) ...[
          _OrDivider(),
          LookButton(
            role: LookRole.secondary,
            onTap: () => setState(() => usePassword = false),
            icon: const Icon(IconsaxPlusLinear.scan_barcode),
            child: Text(context.localized.loginUseCode),
          ),
        ],
      ],
    );
  }

  Future<void> Function()? get enterCredentialsTryLogin => emptyFields() ? null : () => loginUsingCredentials();

  Future<void> loginUsingCredentials() async {
    setState(() {
      loggingIn = true;
    });

    final response = await ref.read(authProvider.notifier).authenticateByName(
          usernameController.text,
          passwordController.text,
        );
  // Left while signing in: nothing here to say how it went.
  if (!mounted) return;

  if (response?.isSuccessful == false) {
      FladderSnack.show(
          "(${response?.base.statusCode}) ${response?.base.reasonPhrase ?? context.localized.somethingWentWrongPasswordCheck}",
          context: context);
      setState(() {
        loggingIn = false;
      });
      return;
    }

    if (response?.body == null) {
      setState(() {
        loggingIn = false;
      });
      return;
    }

    final tempSeerrUrl = ref.read(authProvider.select((value) => value.tempSeerrUrl));
    if (tempSeerrUrl != null && tempSeerrUrl.isNotEmpty) {
      await _tryAuthenticateSeerr(tempSeerrUrl);
    }

    if (context.mounted) {
      await loggedInGoToHome(context, ref);
    }
  }

  Future<void> _tryAuthenticateSeerr(String seerrUrl) async {
    try {
      final username = usernameController.text.trim();
      final password = passwordController.text;

      final effectiveSeerrUrl = FladderConfig.seerrBaseUrl ?? seerrUrl;
      ref.read(userProvider.notifier).setSeerrServerUrl(effectiveSeerrUrl);

      final tempCookie = ref.read(authProvider.select((value) => value.tempSeerrSessionCookie));
      final cookie = tempCookie ??
          await ref.read(seerrApiProvider).authenticateJellyfin(
                username: username,
                password: password,
              );

      ref.read(userProvider.notifier).setSeerrSessionCookie(cookie);
      ref.read(userProvider.notifier).setSeerrApiKey('');
      ref.read(authProvider.notifier).setTempSeerrSessionCookie(null);

      if (context.mounted) {
        FladderSnack.show(context.localized.seerrLoggedIn, context: context);
      }
    } catch (e) {
      if (context.mounted) {
        FladderSnack.show(
          "${context.localized.seerrAuthenticateLocal}: ${e.toString()}",
          context: context,
        );
      }
    }
  }

  Future<void> loginUsingSecret(String secret) async {
    final response = await FladderSnack.showResponse(
      ref.read(authProvider.notifier).authenticateUsingSecret(secret),
    );
    if (response.isSuccess && context.mounted) {
      await loggedInGoToHome(context, ref);
    }
  }

  bool emptyFields() => usernameController.text.isEmpty;
}

/// A step's title, with the way back beside it when there is one.
class _StepHeader extends StatelessWidget {
  final String title;
  final String? description;
  final VoidCallback? onBack;
  const _StepHeader({required this.title, this.description, this.onBack});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(
          children: [
            SizedBox(
              width: 40,
              child: onBack != null
                  ? LookIconButton(
                      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                      onTap: onBack,
                      icon: const Icon(IconsaxPlusLinear.arrow_left_2),
                    )
                  : null,
            ),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 40),
          ],
        ),
        // Narrower than the column, so it breaks in two even lines rather
        // than leaving its last word alone.
        if (description != null)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Text(
                description!,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.8)),
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
    );
  }
}

/// The server this sign-in goes to, marked as reached.
class _ServerCard extends StatelessWidget {
  final ServerLoginModel server;
  final VoidCallback? onChange;
  const _ServerCard({required this.server, this.onChange});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final credentials = server.tempCredentials;
    final name = credentials.serverName.isNotEmpty ? credentials.serverName : credentials.url;
    // The look's card: glass's see-through pane with its hairline (an opaque
    // slab there), the raised surface in the others; the server's picture
    // white on a faint pane in glass, which has no accent.
    final look = ButtonLookData.of(context).look;
    final glass = look == ButtonLook.glass;
    final hairline = LookPanel.hairlineFor(look, theme.colorScheme);
    return Container(
      decoration: BoxDecoration(
        color: glass ? LookPanel.fillFor(look, theme.colorScheme) : theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        border: glass ? Border.fromBorderSide(hairline) : null,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 8, 10),
        child: Row(
          spacing: 12,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: glass ? theme.colorScheme.onSurface.withValues(alpha: 0.10) : theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                IconsaxPlusBold.driver,
                // The page's own ink: white on white in a light theme.
                color: glass ? theme.colorScheme.onSurface : theme.colorScheme.onPrimaryContainer,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(
                    name,
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                  // A status, in the colour of one: a green mark and plain
                  // words, not the accent everything else wears.
                  // The status whole, the address giving way: "Connec..."
                  // said nothing.
                  Row(
                    spacing: 6,
                    children: [
                      Icon(IconsaxPlusBold.tick_circle, size: 14, color: _connectedColor(theme)),
                      Flexible(
                        child: Text(
                          context.localized.loginConnected,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface.withValues(alpha: 0.85),
                          ),
                        ),
                      ),
                      // The address without its scheme, which took the room
                      // and cut the host short.
                      if (credentials.serverName.isNotEmpty)
                        Flexible(
                          child: Text(
                            "· ${_shortAddress(credentials.url)}",
                            maxLines: 1,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            // Its words on every width (an unlabelled pencil on a phone), at
            // its own width at the card's end: given half the card, it
            // floated in the middle and cut the address short.
            if (onChange != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: LookButton(
                  role: LookRole.plain,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onTap: onChange,
                  child: Text(context.localized.loginChangeServer, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The address as a person reads it: host and port, no scheme.
String _shortAddress(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return url;
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

/// Green for a server that answered, light on a dark theme.
Color _connectedColor(ThemeData theme) =>
    theme.brightness == Brightness.dark ? const Color(0xFF7DD99A) : const Color(0xFF1E7D3C);

class _ErrorNotice extends StatelessWidget {
  final String message;
  const _ErrorNotice({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(IconsaxPlusLinear.danger, color: theme.colorScheme.onErrorContainer),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Warns on the sign-in step when the password is about to cross the
/// internet unencrypted: an `http://` address that isn't on the home network.
/// Plain http on the LAN or over Tailscale is normal for Jellyfin and stays
/// quiet.
class _InsecureConnectionNotice extends StatefulWidget {
  final String url;
  const _InsecureConnectionNotice({required this.url});

  @override
  State<_InsecureConnectionNotice> createState() => _InsecureConnectionNoticeState();
}

class _InsecureConnectionNoticeState extends State<_InsecureConnectionNotice> {
  bool _warn = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(_InsecureConnectionNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _check();
  }

  Future<void> _check() async {
    final url = widget.url;
    final insecure = Uri.tryParse(url)?.scheme.toLowerCase() == 'http';
    final warn = insecure && !await isHomeNetworkUrl(url);
    if (mounted && url == widget.url && warn != _warn) setState(() => _warn = warn);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedFadeSize(
      child: _warn
          ? Padding(
              padding: const EdgeInsets.only(top: 16),
              child: _ErrorNotice(message: context.localized.loginInsecureConnection),
            )
          : const SizedBox(width: double.infinity),
    );
  }
}

class _OrDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 12,
      children: [
        const Expanded(child: Divider()),
        Opacity(
          opacity: 0.6,
          child: Text(context.localized.loginOr, style: Theme.of(context).textTheme.labelMedium),
        ),
        const Expanded(child: Divider()),
      ],
    );
  }
}

Future<void> loggedInGoToHome(BuildContext context, WidgetRef ref) async {
  ref.read(lockScreenActiveProvider.notifier).update((state) => false);
  if (context.mounted) {
    await context.router.replaceAll([const DashboardRoute()]);
  }
}

Future<void> _handleLogin(BuildContext context, AccountModel user, WidgetRef ref) async {
  await ref.read(authProvider.notifier).switchUser();
  await ref.read(sharedUtilityProvider).updateAccountInfo(user.copyWith(
        lastUsed: DateTime.now(),
      ));
  ref.read(userProvider.notifier).updateUser(user.copyWith(lastUsed: DateTime.now()));

  if (!context.mounted) return;
  loggedInGoToHome(context, ref);
}

void tapLoggedInAccount(BuildContext context, AccountModel user, WidgetRef ref) async {
  Future<void> loginFunction() => _handleLogin(context, user, ref);
  switch (user.authMethod) {
    case Authentication.autoLogin:
      loginFunction();
      break;
    case Authentication.biometrics:
      final authenticated = await AuthService.authenticateUser(context, user);
      if (authenticated) {
        loginFunction();
      }
      break;
    case Authentication.passcode:
      if (context.mounted) {
        showPassCodeDialog(context, (newPin) {
          if (newPin == user.localPin) {
            loginFunction();
          } else {
            FladderSnack.show(context.localized.incorrectPinTryAgain, context: context);
          }
        });
      }
      break;
    case Authentication.none:
      loginFunction();
      break;
  }
}

/// The message a server shows on its login page, read as jellyfin-web reads
/// it: Markdown with HTML let through, like an overview. Read as HTML only,
/// a Markdown message showed its asterisks; read as text, a <br> was printed.
/// Through SafeHtml, like every other server text: an <iframe> in the message
/// opened a web view with JavaScript on.
class ServerLoginMessage extends StatelessWidget {
  final String message;

  const ServerLoginMessage(this.message, {super.key});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: 0.8,
      child: SafeHtml(
        '<div style="text-align: center">${OverviewReading.html(message)}</div>',
        textStyle: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}
