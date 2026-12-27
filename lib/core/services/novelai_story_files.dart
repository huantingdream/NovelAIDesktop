import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../models/story_models.dart';
import 'novelai_story_document.dart';

enum NovelAiFileKind { story, scenario, lorebook }

/// Only fields with local equivalents cross the file boundary. No server
/// objects, scripts, attachments, account settings, or remote IDs are copied.
abstract final class NovelAiStoryFiles {
  static const _uuid = Uuid();
  static const maxBytes = 32 * 1024 * 1024;

  static ({NovelAiFileKind kind, StoryDocument document}) decode(
    String raw, {
    required String fallbackTitle,
  }) {
    try {
      if (raw.length > maxBytes) throw const FormatException();
      final root = jsonDecode(raw.replaceFirst(RegExp(r'^\uFEFF'), '')) as Map;
      final NovelAiFileKind kind;
      final Map data;
      final Map metadata;
      final String content;
      if (root['storyContainerVersion'] == 1) {
        kind = NovelAiFileKind.story;
        metadata = (root['metadata'] ?? const {}) as Map;
        data = root['content'] as Map;
        final packed = data['document'];
        if (packed == null || packed == '') {
          final fragments = data['story']['fragments'] as List;
          content = fragments.map((f) => f['data'] as String).join();
        } else {
          content = NovelAiStoryDocument.decode(packed as String);
        }
      } else if (const {1, 2, 3}.contains(root['scenarioVersion'])) {
        kind = NovelAiFileKind.scenario;
        metadata = root;
        data = root;
        content = root['prompt'] as String;
      } else if (root['entries'] is List && root['lorebookVersion'] is int) {
        kind = NovelAiFileKind.lorebook;
        metadata = const {};
        data = {'lorebook': root};
        content = '';
      } else {
        throw const FormatException();
      }

      final name = (metadata['title'] as String? ?? '').trim();
      final context = (data['context'] ?? const []) as List;
      String field(int index) =>
          index < context.length ? context[index]['text'] as String? ?? '' : '';
      final lorebook = data['lorebook'] as Map?;
      final entries = lorebook == null ? const [] : lorebook['entries'] as List;
      if (entries.length > 50000 ||
          (kind == NovelAiFileKind.lorebook && entries.isEmpty)) {
        throw const FormatException();
      }
      final disabled = <String>{
        for (final category in (lorebook?['categories'] as List? ?? const []))
          if (category['enabled'] == false && category['id'] is String)
            category['id'] as String,
      };
      final now = DateTime.now().millisecondsSinceEpoch;
      final doc = StoryDocument(
        id: _uuid.v4(),
        title: name.isEmpty ? fallbackTitle : name,
        content: content.replaceAll('\r\n', '\n'),
        adventureMode:
            metadata['isTA'] == true || data['settings']?['mode'] == 1,
        memory: field(0),
        authorsNote: field(1),
        createdAtMs: now,
        updatedAtMs: now,
        lorebook: [
          for (final entry in entries)
            LorebookEntry(
              id: _uuid.v4(),
              name: (entry['displayName'] ?? entry['name'] ?? '') as String,
              keys: List<String>.from(entry['keys'] as List? ?? const []),
              content: entry['text'] as String,
              enabled:
                  entry['enabled'] != false &&
                  !disabled.contains(entry['category']),
              alwaysActive: entry['forceActivation'] == true,
            ),
        ],
      );
      return (kind: kind, document: doc);
    } catch (_) {
      throw const FormatException('Unsupported NovelAI export');
    }
  }

  static Map<String, Object> _config(
    int priority,
    int position, {
    int reserved = 0,
    bool story = false,
  }) => {
    'prefix': '',
    'suffix': story ? '' : '\n',
    'tokenBudget': 1,
    'reservedTokens': reserved,
    'budgetPriority': priority,
    'trimDirection': story ? 'trimTop' : 'trimBottom',
    'insertionType': 'newline',
    'maximumTrimType': 'sentence',
    'insertionPosition': position,
  };

  static String encode(StoryDocument doc, NovelAiFileKind kind) {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final book = {
      'lorebookVersion': 6,
      'categories': const [],
      'entries': [
        for (final entry in doc.lorebook)
          {
            'id': _uuid.v4(),
            'lastUpdatedAt': stamp,
            'text': entry.content,
            'displayName': entry.name,
            'keys': entry.keys,
            'enabled': entry.enabled,
            'forceActivation': entry.alwaysActive,
            'searchRange': 1000,
            'keyRelative': false,
            'nonStoryActivatable': false,
            'category': '',
            'loreBiasGroups': const [],
            'hidden': false,
            'contextConfig': _config(400, -1),
          },
      ],
    };
    final common = {
      'context': [
        {'text': doc.memory, 'contextConfig': _config(800, 0)},
        {
          'text': doc.authorsNote,
          'contextConfig': _config(-400, -4, reserved: 1),
        },
      ],
      'settings': {'mode': doc.adventureMode ? 1 : 0},
      'storyContextConfig': _config(0, -1, reserved: 512, story: true),
      'lorebook': book,
      'contextDefaults': {
        'loreDefaults': const [],
        'ephemeralDefaults': const [],
      },
      'ephemeralContext': const [],
      'phraseBiasGroups': const [],
      'bannedSequenceGroups': const [],
      'messageSettings': const {},
      'userScripts': const [],
    };
    final value = switch (kind) {
      NovelAiFileKind.lorebook => book,
      NovelAiFileKind.scenario => {
        'scenarioVersion': 3,
        'title': doc.title,
        'prompt': doc.content,
        'author': '',
        'description': '',
        'tags': const [],
        'placeholders': const [],
        ...common,
      },
      NovelAiFileKind.story => {
        'storyContainerVersion': 1,
        'metadata': {
          'storyMetadataVersion': 1,
          'id': _uuid.v4(),
          'title': doc.title,
          'description': '',
          'textPreview': '',
          'isTA': doc.adventureMode,
          'favorite': false,
          'tags': const [],
          'createdAt': stamp,
          'lastUpdatedAt': stamp,
          'isModified': false,
          'hasDocument': true,
        },
        'content': {
          'storyContentVersion': 6,
          'document': NovelAiStoryDocument.encode(doc.content),
          'settingsDirty': false,
          'sideChats': const [],
          'scriptStorage': const {},
          ...common,
        },
      },
    };
    final encoded = jsonEncode(value);
    if (utf8.encode(encoded).length > maxBytes) throw const FormatException();
    return encoded;
  }
}
