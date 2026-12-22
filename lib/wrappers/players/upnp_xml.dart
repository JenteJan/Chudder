/// Reading the XML UPnP devices write, which is seldom as tidy as the
/// specification's: values come with a namespace prefix, with attributes
/// (`<CurrentVolume dt:dt="ui2">`), wrapped in CDATA and with entities.
library;

/// Compiled once per tag name; status polls run several times a second for
/// as long as a cast lasts.
final Map<String, RegExp> _tagPatterns = {};

/// The text of the first [tag] in [xml], entities resolved; null without one.
String? upnpTag(String xml, String tag) {
  final pattern = _tagPatterns.putIfAbsent(
    tag,
    () => RegExp('<(?:[\\w.-]+:)?$tag(?:\\s[^>]*)?>(.*?)</(?:[\\w.-]+:)?$tag\\s*>', dotAll: true),
  );
  final raw = pattern.firstMatch(xml)?.group(1)?.trim();
  if (raw == null) return null;
  if (raw.startsWith('<![CDATA[') && raw.endsWith(']]>')) return raw.substring(9, raw.length - 3).trim();
  return unescapeXml(raw);
}

/// The insides of every [tag] block in [xml], as written.
Iterable<String> upnpBlocks(String xml, String tag) => RegExp(
  '<(?:[\\w.-]+:)?$tag(?:\\s[^>]*)?>(.*?)</(?:[\\w.-]+:)?$tag\\s*>',
  dotAll: true,
).allMatches(xml).map((match) => match.group(1) ?? '');

String escapeXml(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);');

String unescapeXml(String input) => !input.contains('&')
    ? input
    : input.replaceAllMapped(_entity, (match) {
        final name = match.group(1)!;
        if (name.startsWith('#')) {
          final code = name.startsWith('#x')
              ? int.tryParse(name.substring(2), radix: 16)
              : int.tryParse(name.substring(1));
          return code == null || code > 0x10FFFF ? match.group(0)! : String.fromCharCode(code);
        }
        return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"}[name]!;
      });

/// Where a device description's [url] points: against its `URLBase` when it
/// gives one, else against the address the description came from, as the UPnP
/// architecture has it. Only on the device itself: a description is anyone's
/// to write, and what follows is sent there.
Uri? resolveUpnpUrl(String? url, {required Uri description, String? urlBase}) {
  if (url == null || url.isEmpty) return null;
  final base = urlBase == null ? null : Uri.tryParse(urlBase);
  final firstSegment = url.split('/').first;
  // `uuid:1234/control` is a path, not a scheme.
  final relative = firstSegment.contains(':') && !url.contains('://') ? './$url' : url;
  try {
    final resolved = (base != null && base.hasAuthority ? base : description).resolve(relative);
    return resolved.host == description.host ? resolved : description.resolve(resolved.path);
  } on FormatException {
    return null;
  }
}
