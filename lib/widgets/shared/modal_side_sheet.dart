import 'package:flutter/material.dart';

import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

Future<void> showModalSideSheet(
  BuildContext context, {
  required Widget content,
  Widget? header,
  bool barrierDismissible = true,
  bool backButton = false,
  bool closeButton = false,
  bool addDivider = true,
  List<Widget>? actions,
  Function()? onDismiss,
  Duration? transitionDuration,
}) async {
  await showGeneralDialog(
    context: context,
    transitionDuration: transitionDuration ?? const Duration(milliseconds: 200),
    barrierDismissible: barrierDismissible,
    barrierColor: ModalScrim.base(context),
    barrierLabel: 'Material 3 side sheet',
    useRootNavigator: false,
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final isRtl = Directionality.of(context) == TextDirection.rtl;
      return SlideTransition(
        position: Tween(begin: Offset(isRtl ? -1 : 1, 0), end: const Offset(0, 0)).animate(
          animation,
        ),
        child: child,
      );
    },
    pageBuilder: (context, animation1, animation2) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsets.all(16.0).copyWith(
            top: MediaQuery.paddingOf(context).top + AdaptiveLayout.of(context).topBarHeight,
          ),
          child: Sheet(
            header: header,
            backButton: backButton,
            closeButton: closeButton,
            actions: actions,
            content: content,
            addDivider: addDivider,
          ),
        ),
      );
    },
  );
  onDismiss?.call();
}

class Sheet extends StatelessWidget {
  final Widget? header;
  final bool backButton;
  final bool closeButton;
  final Widget content;
  final bool addDivider;
  final List<Widget>? actions;

  const Sheet({
    super.key,
    this.header,
    required this.backButton,
    required this.closeButton,
    required this.content,
    required this.addDivider,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final size = mediaQuery.size;
    final directionalPadding = EdgeInsetsDirectional.fromSTEB(
      mediaQuery.padding.left,
      mediaQuery.padding.top,
      mediaQuery.padding.right,
      mediaQuery.padding.bottom,
    );
    final resolvedPadding = directionalPadding.copyWith(start: 0, top: 0).resolve(Directionality.of(context));

    return MediaQuery(
      data: mediaQuery.copyWith(padding: resolvedPadding),
      // The app's one panel, so a side sheet matches the dialogs and sheets.
      child: LookPanel(
        elevation: 1,
        child: Padding(
          padding: resolvedPadding,
          child: Container(
            constraints: BoxConstraints(
              minWidth: 256,
              maxWidth: size.width <= 600 ? size.width : 400,
              minHeight: size.height,
              maxHeight: size.height,
            ),
            child: Column(
              children: [
                _buildHeader(context),
                Expanded(
                  child: content,
                ),
                if (actions?.isNotEmpty ?? false) _buildFooter(context)
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(24, 16, 16, 16),
      child: Row(
        children: [
          Visibility(
            visible: backButton,
            child: const LookBackButton(),
          ),
          // Every panel's title, as a sheet's and a dialog's are: a light
          // grey title here was the panels' one other voice.
          if (header != null)
            Expanded(
              child: Semantics(
                header: true,
                child: DefaultTextStyle(
                  style: LookPanel.titleStyle(context),
                  child: header!,
                ),
              ),
            )
          else
            const Spacer(),
          Visibility(
            visible: closeButton,
            child: const LookCloseButton(),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return Column(
      children: [
        Visibility(
          visible: addDivider,
          child: const Divider(
            indent: 24,
            endIndent: 24,
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(24, 16, 24, 24),
          child: Row(
            children: actions ?? [],
          ),
        ),
      ],
    );
  }
}
