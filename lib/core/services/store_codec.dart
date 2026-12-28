import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'usage_archive.dart';

typedef JsonObject = Map<String, dynamic>;
typedef StoreBatch = ({
  JsonObject config,
  Map<String, Uint8List> objects,
  List<String> books,
});

/// A configuration is the atomic commit point. Book bodies, the bookshelf
/// and usage have independently verifiable, immutable files. Only their
/// content digests are referenced from the configuration.
abstract final class StoreCodec {
  static const version = 3;
  static const shelf = 'bookshelfRef';
  static const usage = 'usageRef';
  static const _writing = [
    'activeStoryId',
    'storyProgress',
    'storyScripts',
    'deletedStoryIds',
  ];
  static const _deletions = [
    'deletedCategoryNames',
    'deletedCategoryTimestamps',
    'deletedPresetIds',
    'deletedSnippetIds',
    'deletedGalleryCollectionIds',
  ];
  static const _stats = ['usageEvents', 'storyEvents'];
  static const _limit = 256 * 1024 * 1024;
  static final _file = RegExp(r'^(book|shelf|usage)-[0-9a-f]{64}\.gz$');
  static bool validName(String name) => _file.hasMatch(name);
  static String digest(List<int> bytes) => sha256.convert(bytes).toString();

  static JsonObject inflate(List<int> bytes) {
    final out = _LimitedBuffer(_limit);
    final decoder = gzip.decoder.startChunkedConversion(out);
    for (var i = 0; i < bytes.length; i += 8192) {
      decoder.addSlice(bytes, i, (i + 8192).clamp(0, bytes.length), false);
    }
    decoder.close();
    return jsonDecode(utf8.decode(out.data.takeBytes())) as JsonObject;
  }

  static Uint8List _compress(JsonObject data) {
    final raw = utf8.encode(jsonEncode(data));
    if (raw.length > _limit) throw const FormatException('Archive too large');
    final packed = gzip.encode(raw);
    return Uint8List.fromList(packed);
  }

  static StoreBatch split(String input) {
    final config = jsonDecode(input) as JsonObject;
    final objects = <String, Uint8List>{};
    String store(String kind, JsonObject body) {
      final bytes = _compress(body);
      final name = '$kind-${digest(bytes)}.gz';
      objects[name] = bytes;
      return name;
    }

    final books = <String>[
      for (final story in (config.remove('stories') as List? ?? const []))
        if (story is String)
          story // Only emitted by the in-process cache of committed books.
        else
          store('book', story as JsonObject),
    ];
    final library = <String, dynamic>{'books': books};
    for (final field in _writing) {
      if (config.containsKey(field)) library[field] = config.remove(field);
    }
    config[shelf] = store('shelf', library);

    final events = <String, dynamic>{};
    for (final field in _stats) {
      final list = config.remove(field) as List?;
      if (list != null && list.isNotEmpty) events[field] = list;
    }
    if (events.isNotEmpty) {
      UsageArchive.pack(events);
      config[usage] = store('usage', events);
    }
    // One lossless stream for timestamps and legacy category names. Never
    // evict a deletion on the basis of age or record count.
    final retired = <String, dynamic>{
      for (final key in _deletions)
        if (config.containsKey(key)) key: config[key],
    };
    final originalSize = utf8.encode(jsonEncode(retired)).length;
    if (originalSize >= 1024) {
      final bytes = _compress(retired);
      final packed = base64Encode(bytes);
      if (packed.length + 130 < originalSize) {
        for (final key in retired.keys) {
          config.remove(key);
        }
        config['deletionArchive'] = {'digest': digest(bytes), 'data': packed};
      }
    }
    config['version'] = version;
    return (config: config, objects: objects, books: books);
  }

  static void expandDeletions(JsonObject json) {
    if (!json.containsKey('deletionArchive')) return;
    final box = json.remove('deletionArchive') as JsonObject;
    final bytes = base64Decode(box['data'] as String);
    if (digest(bytes) != box['digest']) throw const FormatException();
    final unpacked = inflate(bytes);
    if (unpacked.isEmpty ||
        unpacked.keys.any(
          (key) => !_deletions.contains(key) || json.containsKey(key),
        )) {
      throw const FormatException();
    }
    json.addAll(unpacked);
  }

  static void validateConfig(JsonObject json) {
    if (json['version'] != version ||
        json[shelf] is! String ||
        json.containsKey(usage) && json[usage] is! String ||
        ['stories', ..._writing, ..._stats].any(json.containsKey)) {
      throw const FormatException();
    }
  }

  static List<String> bookNames(JsonObject index) {
    if (index.keys.any(
      (field) => field != 'books' && !_writing.contains(field),
    )) {
      throw const FormatException();
    }
    final names = (index['books'] as List).cast<String>();
    for (final name in names) {
      if (!validName(name) || !name.startsWith('book-')) {
        throw const FormatException();
      }
    }
    return names.toList();
  }

  static void join(
    JsonObject config,
    JsonObject index,
    List<JsonObject> stories,
    JsonObject? events,
  ) {
    expandDeletions(config);
    config.remove(shelf);
    config.remove(usage);
    config['stories'] = stories;
    for (final field in _writing) {
      if (index.containsKey(field)) config[field] = index[field];
    }
    if (events != null) {
      UsageArchive.unpack(events);
      if (events.keys.any((key) => !_stats.contains(key))) {
        throw const FormatException();
      }
      config.addAll(events);
    }
  }
}

class _LimitedBuffer implements Sink<List<int>> {
  _LimitedBuffer(this.limit);
  final int limit;
  final data = BytesBuilder(copy: false);
  @override
  void add(List<int> chunk) {
    if (data.length + chunk.length > limit) throw const FormatException();
    data.add(chunk);
  }

  @override
  void close() {}
}
