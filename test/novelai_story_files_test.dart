import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_story_document.dart';
import 'package:novel_ai_desktop/core/services/novelai_story_files.dart';
import 'package:novel_ai_desktop/features/account/official_account_links.dart';
import 'package:novel_ai_desktop/features/story/story_file_transfer.dart';

void main() {
  const original = StoryDocument(
    id: 'private-local-id',
    title: '雨夜',
    content: 'First 🕊\n\n最后一句。\n',
    memory: '记忆',
    authorsNote: 'Note',
    adventureMode: true,
    coverImagePath: 'private-local-path',
    snapshots: [
      StorySnapshot(id: 'old', label: '旧', content: 'private-discarded-text'),
    ],
    lorebook: [
      LorebookEntry(
        id: 'private-lore-id',
        name: '山茶',
        keys: ['花', 'tree'],
        content: '庭院',
        enabled: false,
        alwaysActive: true,
      ),
    ],
  );
  for (final kind in NovelAiFileKind.values) {
    test(
      'Round trip .${kind.name} without local IDs, attachments or history',
      () {
        final raw = NovelAiStoryFiles.encode(original, kind);
        expect(raw, isNot(contains('private-')));
        final decoded = NovelAiStoryFiles.decode(
          raw,
          fallbackTitle: 'fallback',
        );
        expect(decoded.kind, kind);
        final doc = decoded.document;
        expect(doc.id, isNot(original.id));
        final lore = doc.lorebook.single;
        expect(lore.id, isNot(original.lorebook.single.id));
        expect(lore.keys, ['花', 'tree']);
        expect(lore.name, '山茶');
        expect(lore.content, '庭院');
        expect(lore.enabled, isFalse);
        expect(lore.alwaysActive, isTrue);
        if (kind == NovelAiFileKind.lorebook) {
          expect(raw, isNot(contains('记忆')));
          expect(raw, isNot(contains('First')));
        } else {
          expect(doc.title, original.title);
          expect(doc.content, original.content);
          expect(doc.memory, original.memory);
          expect(doc.authorsNote, original.authorsNote);
          expect(doc.adventureMode, isTrue);
          expect(doc.snapshots, isEmpty);
        }
      },
    );
  }

  test('Reads exported v1 fragment body, excludes script and category-disabled triggers', () {
    final parsed = NovelAiStoryFiles.decode(
      jsonEncode({
        'storyContainerVersion': 1,
        'metadata': {'title': 'First', 'id': 'remote-id'},
        'content': {
          'story': {
            'fragments': [
              {'data': 'A '},
              {'data': 'story'},
            ],
          },
          'context': [
            {'text': 'M'},
            {'text': 'N'},
          ],
          'userScripts': [
            {'name': 'private-script'},
          ],
          'lorebook': {
            'lorebookVersion': 5,
            'categories': [
              {'id': 'a', 'enabled': false},
            ],
            'entries': [
              {
                'text': 'B',
                'category': 'a',
                'keys': ['A'],
                'enabled': true,
              },
            ],
          },
        },
      }),
      fallbackTitle: 'My story',
    );
    expect(parsed.document.content, 'A story');
    expect(parsed.document.memory, 'M');
    expect(parsed.document.authorsNote, 'N');
    expect(parsed.document.lorebook.single.enabled, isFalse);
    expect(
      jsonEncode(parsed.document.toJson()),
      isNot(contains('private-script')),
    );
  });

  test('Editor V2 uses section order and folds in pending character edits', () {
    // Hand-constructed fixture, independent of the writer.
    List<int> str(String ascii) => [0xa0 + ascii.length, ...ascii.codeUnits];
    final data = [
      0xd4,
      20,
      0,
      0x83,
      ...str('sections'),
      0x82,
      1,
      0x82,
      ...str('type'),
      1,
      ...str('text'),
      ...str('apple'),
      2,
      0x82,
      ...str('type'),
      1,
      ...str('text'),
      ...str('an'),
      ...str('order'),
      0x92,
      2,
      1,
      ...str('dirtySections'),
      0x81,
      1,
      0x82,
      ...str('type'),
      1,
      ...str('diff'),
      0x81,
      ...str('parts'),
      0x91,
      0x83,
      ...str('from'),
      5,
      ...str('delete'),
      0xa0,
      ...str('insert'),
      ...str('!'),
    ];
    expect(NovelAiStoryDocument.decode(base64Encode(data)), 'an\napple!');
    expect(
      () => NovelAiStoryDocument.decode(base64Encode([...data, 0])),
      throwsFormatException,
    );
    final many = List.generate(130, (index) => '第 $index 行').join('\n');
    expect(
      NovelAiStoryDocument.decode(NovelAiStoryDocument.encode(many)),
      many,
    );
  });

  test('Unsupported and malformed documents fail closed without exposing file contents', () {
    for (final raw in [
      '{"data":"private-secret","type":"stories"}',
      '{"scenarioVersion":1000,"prompt":"private-secret"}',
      '{"storyContainerVersion":1,"content":{"document":"private-secret","story":{"fragments":[]}}}',
      '{"lorebookVersion":6,"entries":[{"text":"private-secret","keys":42}]}',
      '{"storyContainerVersion":1,"content":{"document":"${base64Encode([0xd4, 20, 0, 0xdd, 255, 255, 255, 255])}"}}',
    ]) {
      expect(
        () => NovelAiStoryFiles.decode(raw, fallbackTitle: 'Fallback'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'message',
            isNot(contains('private-secret')),
          ),
        ),
      );
    }
  });

  const desktop = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });
  testWidgets(
    'Account links explain reset consequences before leaving the app',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: OfficialAccountLinks(zh: true, signedIn: true)),
        ),
      );
      expect(find.text('管理订阅'), findsOneWidget);
      expect(find.text('购买 Anlas'), findsOneWidget);
      await tester.tap(find.text('修改邮箱或密码'));
      await tester.pumpAndSettle();
      expect(find.textContaining('修改前请先备份故事'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重置密码'));
      await tester.pumpAndSettle();
      expect(find.textContaining('永久失去'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OfficialAccountLinks(zh: false, signedIn: false),
          ),
        ),
      );
      expect(find.text('Create account'), findsOneWidget);
      expect(find.text('Reset password'), findsOneWidget);
      expect(find.text('Buy Anlas'), findsNothing);
      expect(find.text('Change email or password'), findsNothing);
    },
    variant: desktop,
  );
  testWidgets('Story transfers disclose manual sync and offer all formats', (
    tester,
  ) async {
    final controller = AppController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showStoryFileTransfer(context, controller),
              child: const Text('files'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('files'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不会自动同步'), findsOneWidget);
    for (final kind in NovelAiFileKind.values) {
      expect(find.textContaining('.${kind.name}'), findsOneWidget);
    }
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: desktop);
}
