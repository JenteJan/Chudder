import 'package:flutter/material.dart';

import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:markdown/markdown.dart' as md;

import 'package:chudder/screens/shared/media/external_urls.dart' as ext;

/// Tags that never render from server text. Overviews are written by anyone
/// who can edit metadata (or come from a scraped NFO), so they are treated as
/// untrusted: frames and embeds would load (and on web, run) another page
/// inside Chudder, and media tags would start fetching from arbitrary hosts.
const _blockedTags = {
  'iframe',
  'frame',
  'frameset',
  'object',
  'embed',
  'applet',
  'script',
  'noscript',
  'style',
  'link',
  'meta',
  'base',
  'video',
  'audio',
  'source',
  'track',
  'svg',
  'math',
  'form',
  'input',
  'button',
  'select',
  'textarea',
};

/// [HtmlWidget] for server-supplied text such as overviews: formatting tags
/// and pictures render, frames, scripts, forms and media are dropped, and a
/// tapped link opens only when it is an http(s) address.
///
/// The core package on its own: it has no web view, video, audio or SVG
/// renderer to switch off, so an `<iframe src="javascript:…">` has nothing
/// that could run it. The full package bundled all four, with their plugins,
/// for tags this widget drops anyway.
class SafeHtml extends StatelessWidget {
  final String html;
  final TextStyle? textStyle;

  const SafeHtml(this.html, {this.textStyle, super.key});

  /// [markdown] as GitHub writes it - release notes - rendered the same way.
  SafeHtml.markdown(String markdown, {this.textStyle, super.key})
      : html = md.markdownToHtml(markdown, extensionSet: md.ExtensionSet.gitHubWeb);

  @override
  Widget build(BuildContext context) {
    return HtmlWidget(
      html,
      textStyle: textStyle,
      customWidgetBuilder: (element) =>
          _blockedTags.contains(element.localName?.toLowerCase()) ? const SizedBox.shrink() : null,
      onTapUrl: (url) async {
        // Returning true marks the tap as handled, so the package never
        // launches anything itself; ext.launchUrl opens web links only.
        await ext.launchUrl(context, url);
        return true;
      },
    );
  }
}
