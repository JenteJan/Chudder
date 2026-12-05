import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'package:chudder/models/funding_model.dart' as funding;
import 'package:chudder/screens/crash_screen/crash_screen.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_update_information.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/fladder_logo.dart';
import 'package:chudder/screens/shared/media/external_urls.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/application_info.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_link_button.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

class _Socials {
  final String label;
  final String url;
  final Widget icon;

  const _Socials(this.label, this.url, this.icon);
}

const socials = [
  _Socials(
    'Github',
    'https://github.com/JenteJan/Chudder',
    FaIcon(FontAwesomeIcons.githubAlt),
  ),
];

@RoutePage()
class AboutSettingsPage extends ConsumerWidget {
  const AboutSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final applicationInfo = ref.watch(applicationInfoProvider);

    return SettingsScaffold(
      label: "",
      items: [
        const FladderLogo(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(context.localized.aboutVersion(applicationInfo.versionAndPlatform)),
            Text(context.localized.aboutBuild(applicationInfo.buildNumber)),
            const SizedBox(height: 16),
            Text(context.localized.aboutCreatedBy),
          ],
        ),
        const FractionallySizedBox(
          widthFactor: 0.25,
          child: Divider(
            indent: 16,
            endIndent: 16,
          ),
        ),
        const _SocialsSection(),
        const _SponsorsSection(),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LookButton(
              role: LookRole.secondary,
              onTap: () => showLicensePage(
                context: context,
                applicationIcon: const ChudderIcon(size: 55),
                applicationVersion: applicationInfo.versionPlatformBuild,
                applicationLegalese: "JenteJan · based on Fladder by DonutWare",
                useRootNavigator: true,
              ),
              child: Text(context.localized.aboutLicenses),
            )
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LookButton(
              role: LookRole.secondary,
              onTap: () => showTvDialog(
                context: context,
                builder: (context) => const CrashScreen(),
              ),
              child: Text(context.localized.errorLogs),
            )
          ],
        ),
        const SettingsUpdateInformation(),
      ].addInBetween(const SizedBox(height: 16)),
    );
  }
}

class _SocialsSection extends StatelessWidget {
  const _SocialsSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          context.localized.aboutSocials,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: socials
              .map(
                // The look's tile, the same as the sponsors' under it.
                (e) => LookLinkButton(
                  url: e.url,
                  role: LookRole.tile,
                  stacked: true,
                  height: 64,
                  minWidth: 64,
                  icon: e.icon,
                  label: e.label,
                ),
              )
              .toList()
              .addInBetween(const SizedBox(width: 16)),
        )
      ],
    );
  }
}

class _SponsorsSection extends StatelessWidget {
  const _SponsorsSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const FractionallySizedBox(
          widthFactor: 0.25,
          child: Divider(
            indent: 16,
            endIndent: 16,
          ),
        ),
        Column(
          spacing: 6,
          children: [
            Text(
              context.localized.sponsor,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: 600,
              ),
              child: Text(
                context.localized.sponsorMessage,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: funding.sponsors
                  .map(
                    // The look's tile in the sponsor's own colour. The pinned
                    // outline it had replaced the theme's focus side, so a
                    // remote landed on it with no ring at all.
                    (sponsor) => LookButton(
                      role: LookRole.tile,
                      tooltip: sponsor.platform,
                      onTap: () => launchUrl(context, sponsor.url),
                      fill: sponsor.color?.withAlpha(75),
                      padding: const EdgeInsets.all(12),
                      minWidth: 64,
                      height: 64,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            sponsor.icon,
                            color: sponsor.color,
                          ),
                          Flexible(
                            child: Text(
                              sponsor.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ],
    );
  }
}
