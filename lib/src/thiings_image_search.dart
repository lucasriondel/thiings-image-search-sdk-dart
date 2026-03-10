import 'package:http/http.dart' as http;
import 'package:html/parser.dart' as html_parser;

class ThiingsImage {
  final String id;
  final String name;
  final String imageUrl;

  const ThiingsImage({
    required this.id,
    required this.name,
    required this.imageUrl,
  });

  @override
  String toString() => 'ThiingsImage(id: $id, name: $name, imageUrl: $imageUrl)';
}

const _userAgent =
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36';

class _RawThing {
  final String id;
  final String name;
  final String? fileId;
  final String? shareUrl;

  _RawThing({
    required this.id,
    required this.name,
    this.fileId,
    this.shareUrl,
  });
}

List<_RawThing> _parseThingsFromHtml(String htmlContent) {
  var things = <_RawThing>[];

  // Pattern 1: __NEXT_DATA__ (old Next.js format)
  final nextDataPattern = RegExp(
    r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
    dotAll: true,
  );
  final nextDataMatch = nextDataPattern.firstMatch(htmlContent);

  if (nextDataMatch != null) {
    try {
      // For simplicity, we use regex to extract things from the JSON
      // since dart:convert would need full JSON parsing
      final jsonStr = nextDataMatch.group(1)!;
      things = _extractThingsFromJson(jsonStr);
    } catch (_) {
      // skip malformed data
    }
  } else {
    // Pattern 2: Next.js RSC streaming format via self.__next_f.push()
    final nextFPattern = RegExp(
      r'self\.__next_f\.push\(\[([0-9]+),"([^"]*(?:\\.[^"]*)*)"\]\)',
    );

    for (final match in nextFPattern.allMatches(htmlContent)) {
      try {
        final dataStr = match.group(2)!;
        if (dataStr.contains(r'\"objects\"')) {
          final objPattern = RegExp(
            r'\{\\"id\\":\\"([^\\]+)\\",\\"name\\":\\"([^\\]+)\\"[^}]*\\"fileId\\":\\"([^\\]+)\\"[^}]*\\"shareUrl\\":\\"([^\\]+)\\"[^}]*\}',
          );
          for (final objMatch in objPattern.allMatches(dataStr)) {
            things.add(_RawThing(
              id: objMatch.group(1)!,
              name: objMatch.group(2)!,
              fileId: objMatch.group(3),
              shareUrl: objMatch.group(4)!.replaceAll(r'\/', '/'),
            ));
          }
        }
      } catch (_) {
        // skip malformed entries
      }
    }

    // Deduplicate
    final seenIds = <String>{};
    things = things.where((thing) => seenIds.add(thing.id)).toList();
  }

  return things;
}

List<_RawThing> _extractThingsFromJson(String jsonStr) {
  // Extract thing objects from JSON using regex
  final things = <_RawThing>[];
  final pattern = RegExp(
    r'"id"\s*:\s*"([^"]+)"\s*,\s*"name"\s*:\s*"([^"]+)"',
  );

  for (final match in pattern.allMatches(jsonStr)) {
    things.add(_RawThing(
      id: match.group(1)!,
      name: match.group(2)!,
    ));
  }

  return things;
}

List<_RawThing> _filterByQuery(List<_RawThing> things, String query) {
  final searchLower = query.toLowerCase().trim();
  return things.where((thing) {
    final nameLower = thing.name.toLowerCase();
    final idLower = thing.id.toLowerCase();
    return nameLower.contains(searchLower) || idLower.contains(searchLower);
  }).toList();
}

Future<ThiingsImage?> _fetchOgImage(
  http.Client client,
  _RawThing thing,
) async {
  final thingUrl = thing.shareUrl ?? 'https://www.thiings.co/things/${thing.id}';
  try {
    final response = await client.get(
      Uri.parse(thingUrl),
      headers: {'User-Agent': _userAgent},
    );
    if (response.statusCode != 200) return null;

    final document = html_parser.parse(response.body);
    final ogImageMeta = document.head?.querySelector('meta[property="og:image"]');
    final imageUrl = ogImageMeta?.attributes['content'];
    if (imageUrl == null) return null;

    return ThiingsImage(id: thing.id, name: thing.name, imageUrl: imageUrl);
  } catch (_) {
    return null;
  }
}

/// Search thiings.co for images matching [searchText].
///
/// Returns up to [limit] results (default 12).
Future<List<ThiingsImage>> searchThiingsImages(
  String searchText, {
  int limit = 12,
}) async {
  if (searchText.trim().isEmpty) return [];

  final searchUrl =
      'https://www.thiings.co/things?q=${Uri.encodeComponent(searchText)}';

  final client = http.Client();
  try {
    final searchRes = await client.get(
      Uri.parse(searchUrl),
      headers: {'User-Agent': _userAgent},
    );

    if (searchRes.statusCode != 200) {
      throw Exception('Failed to fetch from thiings.co: ${searchRes.statusCode}');
    }

    var things = _parseThingsFromHtml(searchRes.body);
    things = _filterByQuery(things, searchText);

    if (things.isEmpty) return [];

    final limited = things.take(limit).toList();
    final results = await Future.wait(
      limited.map((thing) => _fetchOgImage(client, thing)),
    );

    return results.whereType<ThiingsImage>().toList();
  } finally {
    client.close();
  }
}
