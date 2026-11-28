import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:share_plus/share_plus.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/deep_link_helper.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

Future<void> openAuthLinkDialog(
  BuildContext context, {
  required String serverUrl,
  String? seerrUrl,
  required AccountModel user,
}) {
  return showAdaptiveDialog(
    context: context,
    barrierDismissible: true,
    builder: (context) => AuthLinkDialog(
      serverUrl: serverUrl,
      seerrUrl: seerrUrl,
      user: user,
    ),
  );
}

class AuthLinkDialog extends StatefulWidget {
  final String serverUrl;
  final String? seerrUrl;
  final AccountModel user;

  const AuthLinkDialog({
    required this.serverUrl,
    this.seerrUrl,
    required this.user,
    super.key,
  });

  @override
  State<AuthLinkDialog> createState() => _AuthLinkDialogState();
}

class _AuthLinkDialogState extends State<AuthLinkDialog> {
  late final serverTextController = TextEditingController(text: widget.serverUrl);
  late final seerrTextController = TextEditingController(text: widget.seerrUrl);
  late final usernameController = TextEditingController(text: widget.user.name);
  late final passwordController = TextEditingController();

  AuthLinkData linkData = AuthLinkData(
    serverUrl: '',
    userName: '',
  );

  String linkUrl = '';

  @override
  void initState() {
    super.initState();
    _updateLink();
  }

  @override
  void dispose() {
    passwordController.dispose();
    super.dispose();
  }

  // Black modules on a white tile with a quiet zone, in every look: phone
  // cameras read a code by its dark-on-light contrast, and some scanners
  // would not read the accent-tinted (or white-on-dark) code at all.
  static const _qrInk = Color(0xFF000000);
  static const _qrPaper = Color(0xFFFFFFFF);

  late final qrDecoration = PrettyQrDecoration(
    image: PrettyQrDecorationImage(
      image: Image.asset("icons/chudder_notification_icon.png").image,
      colorFilter: const ColorFilter.mode(_qrInk, BlendMode.srcIn),
      scale: 0.2,
      isAntiAlias: true,
      padding: const EdgeInsets.all(8),
      clipper: const PrettyQrCircleClipper(),
    ),
    quietZone: const PrettyQrPixelsQuietZone(24),
    background: _qrPaper,
    // ignore: experimental_member_use
    shape: const PrettyQrShape.custom(
      PrettyQrSmoothSymbol(roundFactor: 1, color: _qrInk),
      finderPattern: PrettyQrSmoothSymbol(color: _qrInk),
      alignmentPatterns: PrettyQrSmoothSymbol(color: _qrInk),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    return LookDialog(
      constraints: const BoxConstraints(maxWidth: 880),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              // The panels' one header: the title at the start, the close at
              // the end of its line.
              LookPanelHeader(
                title: context.localized.generateLoginLink(widget.user.name),
                padding: EdgeInsets.zero,
                close: const LookCloseButton(),
              ),
              IntrinsicHeight(
                child: Row(
                  spacing: 24,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 275,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 12,
                        children: [
                          Container(
                            width: 275,
                            height: 275,
                            decoration: BoxDecoration(
                              color: _qrPaper,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            clipBehavior: Clip.hardEdge,
                            child: PrettyQrView(
                              qrImage: QrImage(
                                QrCode.fromData(data: linkUrl, errorCorrectLevel: QrErrorCorrectLevel.H),
                              ),
                              decoration: qrDecoration,
                            ),
                          ),
                          // The link itself, pressed to copy it: the look's
                          // button, so a remote sees where it is.
                          LookButton(
                            role: LookRole.secondary,
                            tooltip: context.localized.copyLoginLink,
                            onTap: () => _copyLink(),
                            height: null,
                            width: 275,
                            radius: BorderRadius.circular(12),
                            padding: const EdgeInsets.all(10),
                            child: Text(
                              linkUrl,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w400),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        spacing: 8,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            context.localized.linkData,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          // Every label above its field, filled or not: the
                          // empty Seerr field read as a field with no name.
                          OutlinedTextField(
                            controller: serverTextController,
                            label: context.localized.server,
                            showPlaceHolderUnfocused: true,
                            onChanged: (_) => setState(_updateLink),
                          ),
                          OutlinedTextField(
                            controller: seerrTextController,
                            label: context.localized.seerr,
                            showPlaceHolderUnfocused: true,
                            onChanged: (_) => setState(_updateLink),
                          ),
                          OutlinedTextField(
                            controller: usernameController,
                            label: context.localized.username,
                            showPlaceHolderUnfocused: true,
                            onChanged: (_) => setState(_updateLink),
                          ),
                          OutlinedTextField(
                            controller: passwordController,
                            label: context.localized.password,
                            showPlaceHolderUnfocused: true,
                            keyboardType: TextInputType.visiblePassword,
                            autocorrect: false,
                            subLabel: context.localized.passwordNotRequired,
                            textInputAction: TextInputAction.done,
                            onChanged: (_) => setState(_updateLink),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // The dialog's own buttons at the foot, at their size, on the
              // end: three full-width slabs stacked were heavier than the
              // form they served. Sharing waits on the share sheet.
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  LookDialogAction.cancel(
                    label: context.localized.close,
                    autofocus: dPad,
                    onTap: () => context.pop(),
                  ),
                  LookDialogAction.secondary(
                    icon: const Icon(IconsaxPlusLinear.command_square),
                    label: context.localized.shareQRCode,
                    onTap: _shareQr,
                  ),
                  LookDialogAction(
                    icon: const Icon(IconsaxPlusLinear.share),
                    label: context.localized.shareLoginLink,
                    onTap: () async => SharePlus.instance.share(ShareParams(text: linkUrl)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _updateLink() {
    linkData = AuthLinkData(
      serverUrl: serverTextController.text,
      seerrUrl: seerrTextController.text.isEmpty ? null : seerrTextController.text,
      userName: usernameController.text,
      password: passwordController.text.isEmpty ? null : passwordController.text,
    );
    linkUrl = buildAuthUrl(linkData);
  }

  Future<void> _shareQr() async {
    final qrCode = QrCode.fromData(
      data: linkUrl,
      errorCorrectLevel: QrErrorCorrectLevel.H,
    );
    final qrImage = QrImage(qrCode);
    final qrImageBytes = await qrImage.toImageAsBytes(
      size: 512,
      format: ui.ImageByteFormat.png,
      decoration: qrDecoration,
    );
    if (qrImageBytes == null) {
      if (context.mounted) {
        FladderSnack.show(
          context.localized.invalidAuthLink,
        );
      }
      return;
    }
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/auth_qr.png');
    await file.writeAsBytes(qrImageBytes.buffer.asUint8List());
    await SharePlus.instance.share(
      ShareParams(
        title: context.localized.generateLoginLink(widget.user.name),
        uri: Uri.parse(linkUrl),
        fileNameOverrides: [context.localized.generateLoginLink(widget.user.name)],
        files: [XFile(file.path, bytes: qrImageBytes.buffer.asUint8List())],
        previewThumbnail: XFile(file.path, bytes: qrImageBytes.buffer.asUint8List()),
      ),
    );
    await file.delete();
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: linkUrl));
    if (context.mounted) {
      FladderSnack.show(
        context.localized.copiedToClipboard,
      );
    }
  }
}
