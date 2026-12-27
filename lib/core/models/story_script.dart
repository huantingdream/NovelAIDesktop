import 'dart:convert';

/// Executable content is local-only. Drive snapshots, story imports and
/// exported backups never install or enable scripts.
class StoryScript {
  const StoryScript({
    required this.id,
    required this.name,
    required this.source,
    this.storyId,
    this.enabled = false,
  });
  static const maxBytes = 256 * 1024;
  static const maxScripts = 20;
  static const maxActive = 6;
  final String id;
  final String name;
  final String source;
  final String? storyId;
  final bool enabled;
  bool appliesTo(String id) => enabled && (storyId == null || storyId == id);

  StoryScript copyWith({String? name, String? source, bool? enabled}) =>
      StoryScript(
        id: id,
        name: name ?? this.name,
        source: source ?? this.source,
        storyId: storyId,
        enabled: source != null && source != this.source
            ? false
            : enabled ?? this.enabled,
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source,
    'storyId': storyId,
    'enabled': enabled,
  };

  static List<StoryScript> readList(Object? raw) {
    if (raw is! List) return [];
    final items = <String, StoryScript>{};
    for (final row in raw.take(maxScripts)) {
      if (row is! Map) continue;
      final id = row['id'],
          name = row['name'],
          source = row['source'],
          story = row['storyId'];
      if (id is! String ||
          name is! String ||
          source is! String ||
          source.trim().isEmpty ||
          utf8.encode(source).length > maxBytes ||
          (story != null && story is! String)) {
        continue;
      }
      items[id] = StoryScript(
        id: id,
        name: name,
        source: source,
        storyId: story,
        enabled: row['enabled'] == true,
      );
    }
    return items.values.toList();
  }

  factory StoryScript.fromFile(
    String source, {
    required String id,
    required String fallbackName,
    String? storyId,
  }) {
    if (utf8.encode(source).length > maxBytes) throw const FormatException();
    var code = source.trim();
    var name = fallbackName;
    if (code.startsWith('/*---')) {
      final end = code.indexOf('---*/', 5);
      if (end < 0) throw const FormatException();
      final header = code.substring(5, end);
      final label = RegExp(
        r'^name:[ \t]*(.+)$',
        multiLine: true,
      ).firstMatch(header)?.group(1)?.trim();
      if (label != null && label.isNotEmpty) {
        name = label;
        if (name.startsWith('"') && name.endsWith('"')) {
          try {
            name = jsonDecode(name) as String;
          } catch (_) {}
        }
      }
      code = code.substring(end + 5).trim();
    }
    if (code.isEmpty) throw const FormatException();
    return StoryScript(id: id, name: name, source: code, storyId: storyId);
  }

  String exportFile() {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final label = jsonEncode(name.replaceAll('*/', '* /'));
    return '/*---\ncompatibilityVersion: naiscript-1.0\nid: $id\nname: $label\ncreatedAt: $stamp\nupdatedAt: $stamp\nversion: 1.0.0\n---*/\n$source\n';
  }
}
