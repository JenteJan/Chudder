import 'package:flutter/material.dart';

// Always there with the HTML package, which reads its styles with it.
// ignore: depend_on_referenced_packages
import 'package:csslib/visitor.dart' as css;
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
/// that could run it, and no script engine for an `onclick` either. The full
/// package bundled all four, with their plugins, for tags this widget drops
/// anyway.
///
/// Colours the text brings along - a `style="color: …"`, a `<font color>`, a
/// background, `<mark>`'s yellow - are left out: the words sit on the app's
/// theme, over artwork, light or dark, and a colour picked for one page made
/// them unreadable on another (black on the dark theme). Bold, italics, sizes
/// and links stay.
class SafeHtml extends StatelessWidget {
  final String html;
  final TextStyle? textStyle;

  const SafeHtml(this.html, {this.textStyle, super.key});

  /// [markdown] as GitHub writes it - release notes - rendered the same way.
  SafeHtml.markdown(String markdown, {this.textStyle, super.key})
      : html = md.markdownToHtml(markdown, extensionSet: md.ExtensionSet.gitHubWeb);

  /// An item's overview as jellyfin-web reads it: Markdown, which lets HTML
  /// through as it is. Web runs every overview through a Markdown parser, so
  /// overviews are written in either, and here the Markdown ones showed their
  /// asterisks and brackets while the HTML ones rendered.
  SafeHtml.overview(String text, {this.textStyle, super.key}) : html = overviewHtml(text);

  /// [text] from Markdown (with any HTML in it) to HTML, as GitHub's flavour
  /// reads it - what jellyfin-web's parser does - without GitHub's heading
  /// anchors and emoji codes.
  @visibleForTesting
  static String overviewHtml(String text) => md.markdownToHtml(text, extensionSet: md.ExtensionSet.gitHubFlavored);

  @override
  Widget build(BuildContext context) {
    return HtmlWidget(
      html,
      textStyle: textStyle,
      factoryBuilder: _SafeWidgetFactory.new,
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

/// The package's own reading of the HTML, without colours and backgrounds
/// (see [SafeHtml]). A background could also be a picture from anywhere.
class _SafeWidgetFactory extends WidgetFactory {
  @override
  void parseStyle(BuildTree tree, css.Declaration style) {
    final property = style.property.toLowerCase();
    if (property == 'color' || property.startsWith('background')) return;
    super.parseStyle(tree, style);
  }
}
