import 'package:flutter/material.dart';

// Always there with the HTML package, which reads its styles with it.
// ignore: depend_on_referenced_packages
import 'package:csslib/visitor.dart' as css;
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
// The parser the HTML package itself reads with, for overviews as plain text.
// ignore: depend_on_referenced_packages
import 'package:html/dom.dart' as dom;
// ignore: depend_on_referenced_packages
import 'package:html/parser.dart' as html_parser;
import 'package:markdown/markdown.dart' as md;

import 'package:chudder/screens/shared/media/external_urls.dart' as ext;
import 'package:chudder/util/recent_cache.dart';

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

  /// The words themselves where there is nothing in them to render.
  final String? _words;

  const SafeHtml(this.html, {this.textStyle, super.key}) : _words = null;

  /// [markdown] as GitHub writes it - release notes - rendered the same way.
  SafeHtml.markdown(String markdown, {this.textStyle, super.key})
      : html = md.markdownToHtml(markdown, extensionSet: md.ExtensionSet.gitHubWeb),
        _words = null;

  /// An item's overview as jellyfin-web reads it: Markdown, which lets HTML
  /// through as it is. Web runs every overview through a Markdown parser, so
  /// overviews are written in either, and here the Markdown ones showed their
  /// asterisks and brackets while the HTML ones rendered.
  ///
  /// With [maxLength], only that many characters of the words it shows, cut
  /// at a word and followed by [ellipsis]: a cut in the source split a
  /// Markdown mark or an HTML tag and showed its broken half.
  SafeHtml.overview(String text, {int? maxLength, String ellipsis = '...', this.textStyle, super.key})
      : _words = OverviewReading.words(text, maxLength, ellipsis),
        html = OverviewReading.isPlain(text)
            ? text
            : maxLength == null
                ? OverviewReading.html(text)
                : OverviewReading.cutHtml(text, maxLength, ellipsis);

  /// [text] from Markdown (with any HTML in it) to HTML, as GitHub's flavour
  /// reads it - what jellyfin-web's parser does - without GitHub's heading
  /// anchors and emoji codes.
  @visibleForTesting
  static String overviewHtml(String text) => OverviewReading.html(text);

  @override
  Widget build(BuildContext context) {
    // Most overviews are plain sentences. Two parsers and the HTML package's
    // widgets were a good part of a page's first frame on a television.
    final words = _words;
    if (words != null) return Text(words, style: textStyle);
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

/// Overviews read once: Markdown with HTML let through (see
/// [SafeHtml.overview]), as HTML, as a cut of it, or as plain words for the
/// places that show a few clamped lines in one style. Episode rows and
/// banners sit in scrolling lists and rebuild often, so every reading is kept
/// for the strings seen last rather than parsed again on each build.
abstract final class OverviewReading {
  static final _html = RecentCache<String, String>(256);
  static final _plain = RecentCache<String, String>(256);
  static final _cut = RecentCache<(String, int, String), String>(64);

  /// Nothing Markdown or HTML would read differently: no marks, no tags, no
  /// entities, one line that does not open a list, heading or quote. Most
  /// overviews, which then skip both parsers.
  static final _plainAlready = RegExp(r'^[^<>&*_\[\]`#~\\|\n\r]*$');
  static final _blockStart = RegExp(r'^\s*([-+=>]|\d+[.)])(\s|$)');

  /// Whether [text] is words and nothing else.
  static bool isPlain(String text) => _plainAlready.hasMatch(text) && !_blockStart.hasMatch(text);

  /// A plain [text] as it is, or cut as [cutHtml] cuts; null for one with
  /// anything in it to render.
  static String? words(String text, int? maxLength, [String ellipsis = '...']) {
    if (!isPlain(text)) return null;
    final words = text.trim().replaceAll(_space, ' ');
    if (maxLength == null || words.length <= maxLength) return words;
    final kept = _keptOf(words, maxLength, true);
    return '${(kept.trim().isEmpty ? words.substring(0, maxLength) : kept).trimRight()}$ellipsis';
  }

  /// [text] as HTML, the way jellyfin-web reads an overview.
  static String html(String text) =>
      _html.putIfAbsent(text, () => md.markdownToHtml(text, extensionSet: md.ExtensionSet.gitHubFlavored));

  /// [text] as the words it shows: marks and tags gone, entities decoded,
  /// paragraphs, list items and breaks on lines of their own, and nothing of
  /// what [SafeHtml] drops (a script's code, a frame's fallback).
  static String plain(String text) {
    if (isPlain(text)) return text.trim();
    return _plain.putIfAbsent(text, () => _plainOf(_parse(text)));
  }

  /// [text] as HTML showing at most [maxLength] characters of its words, cut
  /// at a word with [ellipsis] after it; whole when it is no longer. The cut
  /// is made in the parsed tree, so every tag it leaves open is closed.
  static String cutHtml(String text, int maxLength, [String ellipsis = '...']) =>
      _cut.putIfAbsent((text, maxLength, ellipsis), () {
        final tree = _parse(text);
        return _cutTree(tree, maxLength, ellipsis) ? tree.outerHtml : html(text);
      });

  static dom.DocumentFragment _parse(String text) => html_parser.parseFragment(html(text));

  static final _space = RegExp(r'\s+');

  static bool _skipped(dom.Element element) => _blockedTags.contains(element.localName?.toLowerCase());

  /// Elements that stand on lines of their own.
  static const _blocks = {
    'p', 'div', 'br', 'hr', 'li', 'ul', 'ol', 'dl', 'dt', 'dd', 'blockquote', 'pre', 'table', 'tr', //
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'section', 'article', 'header', 'footer', 'figure', 'figcaption',
  };

  static String _plainOf(dom.Node root) {
    final out = StringBuffer();
    void visit(dom.Node node) {
      if (node is dom.Text) {
        out.write(node.text.replaceAll(_space, ' '));
        return;
      }
      if (node is dom.Element) {
        if (_skipped(node)) return;
        final block = _blocks.contains(node.localName);
        if (block) out.write('\n');
        if (node.localName == 'li') out.write('• ');
        node.nodes.forEach(visit);
        if (block) out.write('\n');
        return;
      }
      node.nodes.forEach(visit);
    }

    visit(root);
    return out
        .toString()
        .split('\n')
        .map((line) => line.replaceAll(_space, ' ').trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  /// Cuts [root] after [budget] characters of its words, dropping everything
  /// after the cut. False when it was short enough to keep whole.
  static bool _cutTree(dom.Node root, int budget, String ellipsis) {
    var left = budget;
    var cut = false;
    // The last text with words in it, and whether a word ended where the
    // words so far end: a cut in the first word of a bold stretch or a link
    // goes back to before it, not into it.
    dom.Text? lastWords;
    var atBoundary = true;
    void visit(dom.Node node) {
      for (final child in node.nodes.toList()) {
        if (cut) {
          child.remove();
          continue;
        }
        if (child is dom.Text) {
          final words = child.text.replaceAll(_space, ' ');
          if (words.length <= left) {
            left -= words.length;
            if (words.trim().isNotEmpty) lastWords = child;
            if (words.isNotEmpty) atBoundary = words.endsWith(' ');
            continue;
          }
          cut = true;
          final kept = _keptOf(words, left, atBoundary);
          final previous = lastWords;
          if (kept.trim().isEmpty && previous != null) {
            // With the bold stretch or the link it opened, left empty.
            var emptied = child.parentNode;
            child.remove();
            while (emptied is dom.Element && emptied != root && emptied.nodes.isEmpty) {
              final parent = emptied.parentNode;
              emptied.remove();
              emptied = parent;
            }
            previous.text = '${previous.text.trimRight()}$ellipsis';
          } else {
            child.text = '${(kept.trim().isEmpty ? words.substring(0, left) : kept).trimRight()}$ellipsis';
          }
        } else if (child is dom.Element && _skipped(child)) {
          continue;
        } else {
          final block = child is dom.Element && _blocks.contains(child.localName);
          if (block) atBoundary = true;
          visit(child);
          if (block) atBoundary = true;
        }
      }
    }

    visit(root);
    return cut;
  }

  /// What stays of [words] cut after [left] characters: never inside a mark
  /// the parser left as it is (one inside an HTML block, which Markdown does
  /// not read) with its other half dropped, and back to the start of the word
  /// it falls in when that is within 20 characters. [boundaryBefore] says a
  /// word ended just before [words], so a cut in its first word may keep none.
  static String _keptOf(String words, int left, bool boundaryBefore) {
    var end = _beforeOpenMark(words, left);
    bool letter(int i) => i >= 0 && i < words.length && words[i] != ' ';
    if (letter(end) && letter(end - 1)) {
      final space = words.lastIndexOf(' ', end - 1);
      if (space >= 0) {
        if (space > end - 20) end = space;
      } else if (boundaryBefore && end <= 20) {
        end = 0;
      }
    }
    return words.substring(0, end);
  }

  static final _mark = RegExp(r'\*\*|__|~~|\*|_|`');
  static final _wordChar = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// [cut], or where a mark opens whose close lies after [cut].
  static int _beforeOpenMark(String words, int cut) {
    final open = <String, int>{};
    var end = cut;
    for (final match in _mark.allMatches(words)) {
      if (match.start >= cut && open.isEmpty) break;
      final mark = match[0]!;
      // A_name_like_this has no marks in it.
      if (mark.startsWith('_') &&
          match.start > 0 &&
          match.end < words.length &&
          _wordChar.hasMatch(words[match.start - 1]) &&
          _wordChar.hasMatch(words[match.end])) {
        continue;
      }
      final start = open.remove(mark);
      if (start == null) {
        if (match.start < cut) open[mark] = match.start;
      } else if (match.end > cut && start < end) {
        end = start;
      }
    }
    return end;
  }
}

/// An overview in a few clamped lines of one style, read as its words (see
/// [OverviewReading.plain]): episode rows, banners, guides. Where the full
/// look fits, [SafeHtml.overview] shows the bold and the links as well.
class OverviewText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  const OverviewText(this.text, {this.style, this.maxLines, this.overflow, this.textAlign, super.key});

  @override
  Widget build(BuildContext context) => Text(
        OverviewReading.plain(text),
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
      );
}
