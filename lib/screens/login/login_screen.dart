import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/login_screen_model.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/screens/login/login_edit_user.dart';
import 'package:chudder/screens/login/login_screen_credentials.dart';
import 'package:chudder/screens/login/login_user_grid.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/screens/shared/fladder_logo.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/route_wrapper.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/deep_link_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';
import 'package:chudder/widgets/navigation_scaffold/components/fladder_app_bar.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
@RoutePage()
class LoginScreen extends ConsumerStatefulWidget {
  final String? authLink;
  const LoginScreen({
    @QueryParam() this.authLink,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginScreen> {
  late final TextEditingController serverTextController = TextEditingController(text: '');
  final usernameController = TextEditingController();
  final passwordController = TextEditingController();
  final FocusNode focusNode = FocusNode();
  bool editUsersMode = false;
  bool loggingIn = false;

  AuthLinkData? parsedAuthLink;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(authProvider.notifier).initModel();
      if (widget.authLink != null) {
        final data = AuthLinkData.parse(widget.authLink!);
        if (data != null) {
          initLink(data);
        } else {
          FladderSnack.show(context.localized.invalidAuthLink);
        }
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Esc steps back, whatever has focus. A shortcut below a focused widget
  /// went deaf whenever nothing was focused - right after a step changed, or
  /// when the focused button went away with its panel. Only while this screen
  /// is the one showing, so a dialog on top keeps its own Esc.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (!mounted || ModalRoute.of(context)?.isCurrent != true || !_canStepBack) return false;
    _stepBack();
    return true;
  }

  // Back steps back through adding an account: sign-in to the address, the
  // address to the saved accounts. Only with nowhere left does it leave.
  bool get _canStepBack {
    final auth = ref.read(authProvider);
    final onServer = auth.serverLoginModel != null && !auth.hasBaseUrl;
    return auth.screen != LoginScreenType.users && (onServer || auth.accounts.isNotEmpty);
  }

  void _stepBack() {
    final notifier = ref.read(authProvider.notifier);
    if (ref.read(authProvider).serverLoginModel != null && !ref.read(authProvider).hasBaseUrl) {
      notifier.changeServer();
    } else if (ref.read(authProvider).accounts.isNotEmpty) {
      notifier.goUserSelect();
    }
  }

  Future<void> initLink(AuthLinkData value) async {
    parsedAuthLink = value;
    ref.read(authProvider.notifier).addNewUser();
  }

  @override
  Widget build(BuildContext context) {
    final screen = ref.watch(authProvider.select((value) => value.screen));
    final accounts = ref.watch(authProvider.select((value) => value.accounts));
    final onServer = ref.watch(authProvider.select((value) => value.serverLoginModel != null && !value.hasBaseUrl));
    final canStepBack = screen != LoginScreenType.users && (onServer || accounts.isNotEmpty);

    return PopScope(
      canPop: !canStepBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stepBack();
      },
      child: _page(context, screen, accounts),
    );
  }

  Widget _page(BuildContext context, LoginScreenType screen, List<AccountModel> accounts) {
    return RouteWrapper(
      child: CustomKeyboardWrapper(
        child: Scaffold(
          appBar: FladderAppBar(
            isDesktop: AdaptiveLayout.of(context).isDesktop,
          ),
          extendBody: true,
          extendBodyBehindAppBar: true,
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 1000,
              ),
              child: loggingIn
                  ? const LookSpinner()
                  : ListView(
                      shrinkWrap: true,
                      padding: MediaQuery.paddingOf(context).add(const EdgeInsetsGeometry.all(16)),
                      children: [
                        const FladderLogo(),
                        const SizedBox(height: 24),
                        AnimatedFadeSize(
                          child: switch (screen) {
                            LoginScreenType.login || LoginScreenType.code => LoginScreenCredentials(
                                authLinkData: parsedAuthLink,
                              ),
                            _ => _accountPicker(context, accounts),
                          },
                        )
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// The saved accounts under a question, with adding and editing as
  /// labelled buttons beneath them: two unlabelled squares in the corner
  /// said nothing about what they did.
  Widget _accountPicker(BuildContext context, List<AccountModel> accounts) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 24,
      children: [
        Text(
          context.localized.loginWhosWatching,
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
        LoginUserGrid(
          users: accounts,
          editMode: editUsersMode,
          onPressed: (user) => tapLoggedInAccount(context, user, ref),
          onLongPress: (user) => openUserEditDialogue(context, user),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            LookButton(
              key: const Key("new_user_button"),
              role: LookRole.secondary,
              icon: const Icon(IconsaxPlusLinear.add),
              onTap: () => ref.read(authProvider.notifier).addNewUser(),
              child: Text(context.localized.loginAddAccount),
            ),
            if (accounts.isNotEmpty)
              LookButton(
                key: const Key("edit_user_button"),
                role: LookRole.plain,
                selected: editUsersMode,
                icon: Icon(editUsersMode ? IconsaxPlusLinear.tick_circle : IconsaxPlusLinear.edit_2),
                onTap: () => setState(() => editUsersMode = !editUsersMode),
                child: Text(editUsersMode ? context.localized.done : context.localized.loginEditAccounts),
              ),
          ],
        ),
      ],
    );
  }

  void openUserEditDialogue(BuildContext context, AccountModel user) {
    showTvDialog(
      context: context,
      builder: (context) => LoginEditUser(
        user: user,
        onTapServer: (value) {
          ref.read(authProvider.notifier).setServer(value);
          Navigator.of(context).pop();
        },
      ),
    );
  }
}
