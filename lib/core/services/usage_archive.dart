import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Local storage only. Portable backups and Drive keep the original arrays.
/// One stream per array preserves ordering, duplicate IDs and future fields,
/// even when records from several calendar months are interleaved.
abstract final class UsageArchive {
  static const _fields = {
    'usageEvents': 'usageArchive',
    'storyEvents': 'storyUsageArchive',
  };
  // Two independent streams, at most 64 MiB inflated in total. Larger source
  // arrays stay in the legacy representation and are never truncated.
  static const _maxBytes = 32 * 1024 * 1024;
  static const _invalid = FormatException('用量归档损坏或版本不受支持');

  static void pack(Map<String, dynamic> payload) {
    final packed = <String, dynamic>{};
    for (final field in _fields.entries) {
      if (payload.containsKey(field.value)) throw _invalid;
      if (!payload.containsKey(field.key)) continue;
      final rows = payload[field.key];
      if (rows is! List) throw _invalid;
      if (rows.length < 2) continue;
      final bytes = JsonUtf8Encoder().convert(rows);
      if (bytes.length > _maxBytes) continue;
      final compressed = gzip.encode(bytes);
      final data = base64Encode(compressed);
      if (data.length >= bytes.length) continue;
      Map<String, Map<String, int>> months;
      try {
        months = _summarize(rows, story: field.key == 'storyEvents');
      } on FormatException {
        // Older clients allowed absent fields and numeric doubles. Retain
        // such arrays verbatim in the outer gzip without inventing totals.
        continue;
      }
      final archive = {
        'version': 1,
        'bytes': bytes.length,
        'months': months,
        'sha256': sha256.convert(compressed).toString(),
        'gzip': data,
      };
      // Include summary, checksum, base64 and field name overhead.
      if (jsonEncode(archive).length + field.value.length <
          bytes.length + field.key.length) {
        packed[field.key] = archive;
      }
    }
    for (final entry in packed.entries) {
      payload.remove(entry.key);
      payload[_fields[entry.key]!] = entry.value;
    }
  }

  static void unpack(Map<String, dynamic> payload) {
    final decoded = <String, dynamic>{};
    for (final field in _fields.entries) {
      if (!payload.containsKey(field.value)) continue;
      if (payload.containsKey(field.key)) throw _invalid;
      try {
        decoded[field.key] = _decode(
          payload[field.value],
          story: field.key == 'storyEvents',
        );
      } on FormatException {
        // JSON/base64 errors may include excerpts of the user's data.
        throw _invalid;
      }
    }
    // Only commit once both streams have passed all integrity checks.
    for (final entry in decoded.entries) {
      payload.remove(_fields[entry.key]);
      payload[entry.key] = entry.value;
    }
  }

  static List<dynamic> _decode(Object? archive, {required bool story}) {
    if (archive is! Map<String, dynamic> ||
        archive.length != 5 ||
        archive['version'] is! int ||
        archive['version'] != 1) {
      throw _invalid;
    }
    final size = archive['bytes'];
    final data = archive['gzip'];
    final months = archive['months'];
    if (size is! int ||
        size < 1 ||
        size > _maxBytes ||
        data is! String ||
        data.length >= size ||
        months is! Map<String, dynamic>) {
      throw _invalid;
    }
    final compressed = base64Decode(data);
    if (compressed.length < 18 ||
        compressed[0] != 0x1f ||
        compressed[1] != 0x8b ||
        base64Encode(compressed) != data ||
        sha256.convert(compressed).toString() != archive['sha256']) {
      throw _invalid;
    }
    final sink = _LimitedBytes(size);
    gzip.decoder.startChunkedConversion(sink)
      ..add(compressed)
      ..close();
    final rows = jsonDecode(utf8.decode(sink.bytes.takeBytes()));
    if (rows is! List || rows.isEmpty) throw _invalid;
    final expected = _summarize(rows, story: story);
    if (months.length != expected.length) throw _invalid;
    for (final month in expected.entries) {
      final totals = months[month.key];
      if (totals is! Map || totals.length != month.value.length) throw _invalid;
      for (final field in month.value.entries) {
        if (totals[field.key] is! int || totals[field.key] != field.value) {
          throw _invalid;
        }
      }
    }
    return rows;
  }

  // UTC keeps the on-disk summaries stable if the device changes time zones.
  // UI analytics still use the original timestamps in the current local zone.
  static Map<String, Map<String, int>> _summarize(
    List<dynamic> rows, {
    required bool story,
  }) {
    final result = <String, Map<String, int>>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic> ||
          row['id'] is! String ||
          (row['id'] as String).isEmpty ||
          row['model'] != null && row['model'] is! String) {
        throw _invalid;
      }
      final time = row['time'];
      if (time is! int || time < -8640000000000000 || time > 8640000000000000) {
        throw _invalid;
      }
      final date = DateTime.fromMillisecondsSinceEpoch(time, isUtc: true);
      final key = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      final totals = result[key] ??= {'events': 0};
      totals['events'] = totals['events']! + 1;
      if (story) {
        final chars = row['chars'];
        if (chars is! int || row['storyId'] is! String) throw _invalid;
        totals['chars'] = (totals['chars'] ?? 0) + chars;
      } else {
        final count = row['count'];
        final cost = row['cost'];
        if (count is! int || (cost != null && cost is! int)) throw _invalid;
        totals['images'] = (totals['images'] ?? 0) + count;
        totals['cost'] = (totals['cost'] ?? 0) + (cost as int? ?? 0);
        totals['freeImages'] =
            (totals['freeImages'] ?? 0) + (cost == 0 ? count : 0);
        totals['unknownCostImages'] =
            (totals['unknownCostImages'] ?? 0) + (cost == null ? count : 0);
      }
    }
    return result;
  }
}

/// Enforce the declared length during inflation, before allocating the full
/// output of an untrusted gzip stream.
final class _LimitedBytes implements Sink<List<int>> {
  _LimitedBytes(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > limit) throw UsageArchive._invalid;
    bytes.add(data);
  }

  @override
  void close() {
    if (bytes.length != limit) throw UsageArchive._invalid;
  }
}
