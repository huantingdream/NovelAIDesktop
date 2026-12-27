import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';
import 'package:novel_ai_desktop/features/story/story_markdown_view.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Text extends NovelAiTextService {
  String inputText = '';
  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    inputText = input;
    yield '追加片段';
    yield '和结尾。';
  }
}

const sample =
    '# 城市\n\n## 第一章 天光\n街灯。🌇\n\n## 第二章 入夜\n晚风。\n\n## 第三章 未来\n最终秘密。\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Pasting a new chapter before an existing heading preserves its ID and overrides', () {
    final original = StoryBook.fromText(sample);
    final second = original.chapters[1].copyWith(
      summary: '不可移动',
      memory: '本章设定',
    );
    final changed = original
        .replaceChapter(second)
        .editFull(sample.replaceFirst('## 第二章', '## 插章\n云。\n\n## 第二章'), 42);
    expect(changed.chapters[1].summary, isEmpty);
    expect(changed.chapters[2].id, second.id);
    expect(changed.chapters[2].memory, second.memory);
    expect(changed.chapters[2].summary, second.summary);
    expect(changed.chapters.last.id, original.chapters.last.id);
  });
  setUpAll(() async {
    for (final name in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        name,
      )..addFont(rootBundle.load('assets/fonts/$name-Regular.ttf'))).load();
    }
  });
  test('Long chapter summaries use one provider and preserve Unicode across chunks', () async {
    final chunks = <String>[];
    final service = NovelAiTextService(
      client: MockClient((req) async {
        final messages =
            jsonDecode(utf8.decode(req.bodyBytes))['messages'] as List;
        chunks.add(messages.last['content']);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'summary ${chunks.length}'},
              },
            ],
          }),
          200,
        );
      }),
    );
    final story = '${'A' * 11999}🌇最后一段。';
    final result = await service.summarizeChapter(
      profile: const AiProfile(
        id: 'test',
        name: 'test',
        protocol: AiProtocol.openai,
        baseUrl: 'https://example.invalid',
        model: 'fiction',
      ),
      text: story,
    );
    expect(chunks.take(2).join(), story);
    expect(chunks.last, 'summary 1\n\nsummary 2');
    expect(result, 'summary 3');
  });

  testWidgets(
    'Book remembers the reader and restores the editor cursor when changing chapters',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(888, 598);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = AppController(storage: _Storage());
      addTearDown(app.dispose);
      final story = app.importStoryText(
        title: 'Long read',
        content: '## A\n${'A paragraph.\n\n' * 160}## B\nEnd',
      );
      final id = story.book.chapters.first.id;
      app.selectChapter(id);
      app.setLanguage(AppLanguage.en);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: ListenableBuilder(
            listenable: app,
            builder: (_, _) => Scaffold(body: StoryStudioPage(controller: app)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      TextEditingController input() => tester
          .widget<TextField>(
            find.byWidgetPredicate((w) => w is TextField && w.expands),
          )
          .controller!;
      input().selection = const TextSelection.collapsed(offset: 86);
      await tester.tap(find.text('Read').first);
      await tester.pumpAndSettle();
      ScrollController reading() => tester
          .widget<StoryMarkdownView>(find.byType(StoryMarkdownView))
          .scrollController!;
      final scroll = reading();
      expect(scroll.position.maxScrollExtent, greaterThan(500));
      scroll.jumpTo(450);
      await tester.pumpAndSettle();
      app.selectChapter(story.book.chapters.last.id);
      await tester.pumpAndSettle();
      app.selectChapter(id);
      await tester.pumpAndSettle();
      expect(reading().offset, closeTo(450, 100));
      await tester.tap(find.text('Write').first);
      await tester.pumpAndSettle();
      expect(input().selection.extentOffset, 86);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'Compact chapter settings can override and re-inherit book defaults',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = AppController(storage: _Storage());
      addTearDown(app.dispose);
      final doc = app.importStoryText(title: '小屏', content: sample);
      app.updateActiveStory(doc.copyWith(memory: '共同记忆'));
      app.selectChapter(doc.book.chapters.first.id);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: ListenableBuilder(
            listenable: app,
            builder: (_, _) => Scaffold(body: StoryStudioPage(controller: app)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final enabled in [true, false]) {
        await tester.tap(find.byTooltip('章节摘要与设置'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('独立核心记忆'));
        await tester.tap(find.text('独立核心记忆'));
        await tester.pumpAndSettle();
        if (enabled) {
          final field = find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == '本章记忆',
          );
          await tester.ensureVisible(field);
          await tester.enterText(field, '本章临时');
        }
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        expect(
          app.storyForModel(app.activeStory).memory,
          enabled ? '本章临时' : '共同记忆',
        );
        expect(app.activeStory.memory, '共同记忆');
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  test(
    'Legacy headings and CRLF round trip without duplicate chapter payload',
    () {
      for (final raw in [sample, sample.replaceAll('\n', '\r\n')]) {
        final old = StoryDocument.fromJson({
          'id': 'story',
          'content': raw,
          'title': '城市',
          'updatedAtMs': 90,
        });
        expect(old.hasExplicitBook, isFalse);
        final book = old.book;
        expect(book.chapters.map((c) => c.title), [
          '第一章 天光',
          '第二章 入夜',
          '第三章 未来',
        ]);
        expect(book.content, raw);
        expect(book.chapters.first.renamed('清晨', 100).text, contains('## 清晨'));
        final encoded = jsonEncode(old.toJson());
        expect('街灯'.allMatches(encoded), hasLength(1));
        final reopened = StoryDocument.fromJson(jsonDecode(encoded));
        expect(reopened.content, raw);
        expect(reopened.hasExplicitBook, isTrue);
        expect(reopened.book.toJson(), book.toJson());
        final damaged = StoryDocument.fromJson({
          ...old.toJson(),
          'content': 'changed length',
        });
        expect(damaged.hasExplicitBook, isFalse);
        expect(damaged.content, 'changed length');
      }
    },
  );
  test('Legacy Chinese and English volume markers, front matter, fences and plain prose', () {
    const content =
        '引子正文。\n第一卷 起航\n第一章 云\n注释\n\x60\x60\x60txt\n## 例子\n\x60\x60\x60\n第二章 窗\n海。\nVolume II\nChapter 3 · Wave\nWind.';
    final b = StoryBook.fromText(content);
    expect(b.content, content);
    expect(b.volumes.map((v) => v.title), ['第一卷 起航', 'Volume II']);
    expect(b.chapters.map((c) => c.title), [
      '',
      '第一章 云',
      '第二章 窗',
      'Chapter 3 · Wave',
    ]);
    expect(b.chapters.last.volumeId, b.volumes.last.id);
    expect(StoryBook.fromText('没有标题。\n\n下一段。').chapters, hasLength(1));
    final pasted = StoryBook.fromText('').editFull(content, 10);
    expect(pasted.content, content);
    expect(pasted.chapters[1].volumeId, pasted.volumes.first.id);
  });
  test(
    'Manual boundaries and metadata survive full edits, undo and snapshots',
    () {
      final app = AppController(storage: _Storage());
      addTearDown(app.dispose);
      final original = app.importStoryText(title: '短篇', content: 'a🌄bcd');
      final b = original.book;
      final id = b.chapters.single.id;
      expect(b.split(id, 2, 5), same(b));
      final split = b.split(id, 3, 5);
      app.changeBook(split, split.chapters.last.id);
      expect(app.activeStoryText, 'bcd');
      final saved = app.createStorySnapshot();
      final encoded = StorySnapshot.fromJson(
        jsonDecode(jsonEncode(saved.toJson())),
      );
      expect(encoded.book!.chapters, hasLength(2));
      app.selectChapter('');
      app.applyRewrittenStoryContent('a🌄bcde');
      expect(app.activeStory.book.chapters.last.text, 'bcde');
      app.undoLastStoryContinuation();
      expect(app.activeStory.content, 'a🌄bcd');
      app.redoLastStoryChange();
      expect(app.activeStory.content, 'a🌄bcde');
      app.restoreStorySnapshot(saved.id);
      expect(
        app.activeStory.book.chapters.map((c) => c.id),
        split.chapters.map((c) => c.id),
      );
      expect(app.activeStory.content, original.content);
    },
  );
  test('Continuing in the middle uses previous summaries and effective overrides without leaking later chapters', () async {
    final service = _Text();
    final app = AppController(storage: _Storage(), textService: service);
    addTearDown(app.dispose);
    final story = app.importStoryText(title: '城市', content: sample);
    final all = story.book.chapters;
    final book = story.book.copyWith(
      outline: '主线剧情',
      chapters: [
        all.first.copyWith(summary: '小兔抵达港口。'),
        all[1].copyWith(memory: '本章记忆', authorsNote: '简短'),
        all[2].copyWith(summary: '最后一章的秘密'),
      ],
    );
    app.updateActiveStory(
      story.copyWith(
        book: book,
        memory: '全书记忆',
        authorsNote: '全书注释',
        lorebook: const [
          LorebookEntry(id: 'lore', name: '小兔', keys: ['小兔'], content: '灰色耳朵'),
        ],
      ),
    );
    app.selectChapter(all[1].id);
    await app.continueStory();
    expect(app.storyError, isNull);
    for (final key in ['主线剧情', '小兔抵达港口', '灰色耳朵', '本章记忆', '简短', '晚风']) {
      expect(service.inputText, contains(key));
    }
    for (final key in ['最终秘密', '最后一章的秘密', '全书记忆', '全书注释']) {
      expect(service.inputText, isNot(contains(key)));
    }
    expect(app.activeStoryText, contains('追加片段和结尾。'));
    expect(app.activeStory.content, contains('追加片段和结尾。\n## 第三章'));
    expect(app.activeStory.book.chapters.first, same(book.chapters.first));
    expect(app.activeStory.book.chapters.last, same(book.chapters.last));
    expect(app.activeStory.memory, '全书记忆');
    app.undoLastStoryContinuation();
    expect(app.activeStory.content, sample);
  });
  test(
    'Local positions survive a disk restart, never enter portable backup',
    () async {
      final dir = await Directory.systemTemp.createTemp('story-progress-');
      addTearDown(() => dir.delete(recursive: true));
      final storage = StorageService(
        customFilePath: p.join(dir.path, 'local.json'),
      );
      final doc = StoryDocument(
        id: 'novel',
        title: 'Book',
        book: StoryBook.fromText(sample),
      );
      final chapter = doc.book.chapters[1].id;
      const pos = (cursor: 8, edit: .45, read: .7);
      final state = AppPersistedState(
        stories: [doc],
        activeStoryId: doc.id,
        storyProgress: {
          doc.id: const StoryProgress().select(chapter).remember(chapter, pos),
        },
      );
      await storage.save(state);
      final fromDisk = await storage.load();
      expect(fromDisk.storyProgress[doc.id]!.chapterId, chapter);
      expect(fromDisk.storyProgress[doc.id]!.positions[chapter], pos);
      expect(
        storage.buildPortableBackupJson(fromDisk),
        isNot(contains('storyProgress')),
      );
      expect(fromDisk.stories.single.content, doc.content);
    },
  );

  testWidgets(
    'Scope change flushes pending type, chapter rewrite changes only the selected range',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1410, 815);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = AppController(storage: _Storage());
      addTearDown(app.dispose);
      app.importStoryText(title: '测试城市', content: sample);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: ListenableBuilder(
            listenable: app,
            builder: (_, _) => Scaffold(body: StoryStudioPage(controller: app)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder editor() =>
          find.byWidgetPredicate((w) => w is TextField && w.expands);
      await tester.enterText(editor(), sample.replaceFirst('街灯', '月亮'));
      await tester.tap(find.text('分章节').first);
      await tester.pumpAndSettle();
      expect(app.activeStoryText, contains('月亮'));
      expect(app.activeStoryText, isNot(contains('晚风')));
      await tester.tap(find.byTooltip('下一章'));
      await tester.pumpAndSettle();
      expect(app.activeStoryText, contains('晚风'));
      await tester.enterText(
        editor(),
        app.activeStoryText.replaceFirst('晚风', '微风'),
      );
      await tester.tap(find.text('整本').first);
      await tester.pumpAndSettle();
      final expected = sample.replaceFirst('街灯', '月亮').replaceFirst('晚风', '微风');
      expect(app.activeStory.content, expected);
      expect(tester.widget<TextField>(editor()).controller!.text, expected);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
