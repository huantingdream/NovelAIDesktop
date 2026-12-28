import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/usage_archive.dart';

Map<String, dynamic> _copy(Object data) => jsonDecode(jsonEncode(data));

Map<String, dynamic> _fixture() {
  final start = DateTime.utc(2024, 3).millisecondsSinceEpoch;
  return {
    'untouched': {'raw': true},
    'usageEvents': [
      for (var i = 0; i < 1200; i++)
        {
          ...UsageEvent(
            id: 'batch-${i % 1190}',
            timestampMs: i.isEven ? start + i : start - i,
            count: 2,
            cost: const [null, 0, 7][i % 3],
            modelId: '测试🖼️',
          ).toJson(),
          if (i == 2) 'future': [true, null, 3.25],
        },
    ],
    'storyEvents': [
      for (var i = 0; i < 1000; i++)
        StoryUsageEvent(
          id: 'story-event-$i',
          storyId: 'book-${i % 10}',
          timestampMs: start - i,
          charsAdded: 10 + i,
        ).toJson(),
    ],
  };
}

void main() {
  test('lossless monthly summaries with interleaved dates, duplicates and unknown fields', () {
    final original = _fixture();
    final data = _copy(original);
    UsageArchive.pack(data);
    expect(
      data.keys,
      unorderedEquals(['untouched', 'usageArchive', 'storyUsageArchive']),
    );
    expect(
      utf8.encode(jsonEncode(data)).length,
      lessThan(utf8.encode(jsonEncode(original)).length ~/ 2),
    );
    final imageMonth = {
      'events': 600,
      'images': 1200,
      'cost': 1400,
      'freeImages': 400,
      'unknownCostImages': 400,
    };
    expect(data['usageArchive']['months'], {
      '2024-02': imageMonth,
      '2024-03': imageMonth,
    });
    expect(data['storyUsageArchive']['months'], {
      '2024-02': {'events': 999, 'chars': 509490},
      '2024-03': {'events': 1, 'chars': 10},
    });
    final restored = _copy(data);
    UsageArchive.unpack(restored);
    expect(restored, original);
    for (final field in ['usageEvents', 'storyEvents']) {
      expect(jsonEncode(restored[field]), jsonEncode(original[field]));
    }
  });

  test(
    'small or absent arrays stay untouched and the streams are independent',
    () {
      for (final source in [
        <String, dynamic>{},
        <String, dynamic>{'usageEvents': [], 'storyEvents': []},
        <String, dynamic>{
          'usageEvents': (_fixture()['usageEvents'] as List).take(2).toList(),
        },
      ]) {
        final data = _copy(source);
        UsageArchive.pack(data);
        expect(data, source);
        UsageArchive.unpack(data);
        expect(data, source);
      }
      for (final field in ['usageEvents', 'storyEvents']) {
        final source = <String, dynamic>{field: _fixture()[field]};
        final data = _copy(source);
        UsageArchive.unpack(data);
        expect(data, source);
        UsageArchive.pack(data);
        expect(data.containsKey(field), isFalse);
        UsageArchive.unpack(data);
        expect(data, source);
      }
    },
  );

  test(
    'corruption or a conflicting legacy array never yields a partial decode',
    () {
      final source = _fixture();
      UsageArchive.pack(source);
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (m) => m['version'] = 2,
        (m) => m['bytes'] = 32 * 1024 * 1024 + 1,
        (m) => m['bytes'] += 1,
        (m) => m['months']['2024-02']['chars'] -= 1,
        (m) => m['months'].remove('2024-03'),
        (m) => m['gzip'] = 'not base64',
        (m) => m['sha256'] = '',
        (m) => m['extra'] = true,
      ]) {
        final data = _copy(source);
        mutate(data['storyUsageArchive']);
        final before = _copy(data);
        expect(() => UsageArchive.unpack(data), throwsFormatException);
        expect(data, before);
      }
      source['storyEvents'] = [];
      expect(() => UsageArchive.unpack(source), throwsFormatException);
      expect(() => UsageArchive.pack(source), throwsFormatException);
    },
  );

  test(
    'rejects excess inflation and invalid rows even with intact checksums',
    () {
      for (final invalid in [
        null,
        {'id': '', 'time': 0, 'count': 1},
      ]) {
        final data = _fixture();
        final rows = data['usageEvents'] as List;
        UsageArchive.pack(data);
        final archive = data['usageArchive'];
        if (invalid == null) {
          archive['bytes'] -= 1;
        } else {
          rows[0] = invalid;
          final raw = utf8.encode(jsonEncode(rows));
          final bytes = gzip.encode(raw);
          archive['bytes'] = raw.length;
          archive['gzip'] = base64Encode(bytes);
          archive['sha256'] = sha256.convert(bytes).toString();
        }
        expect(() => UsageArchive.unpack(data), throwsFormatException);
      }
    },
  );
}
