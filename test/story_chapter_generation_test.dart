import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

const _config = StoryGenerationConfig(model: NaiTextModel.xialong);
const _opening = '第一卷 潮声\r\n序章\r\n旧灯塔还亮着。\r\n';
const _middle = '## 第一章 港口\r\n一张被水泡过的地图。\r\n## 旧页\r\n她在岸边等候。';
const _later = '第二卷 归途\r\n## 尾声\r\n最后一班渡船已经开走。';
const _book = StoryBook(
  outline: '循着航标寻找故乡',
  volumes: [
    StoryVolume(id: 'west', title: '第一卷 潮声', updatedAtMs: 11),
    StoryVolume(id: 'east', title: '第二卷 归途', updatedAtMs: 12),
  ],
  chapters: [
    StoryChapter(id: 'opening', volumeId: 'west', title: '序章', text: _opening),
    StoryChapter(
      id: 'port',
      volumeId: 'west',
      title: '第一章 港口',
      text: '$_middle\r\n',
      summary: '她正在等船',
      memory: '港口只在夜里开放',
      authorsNote: '',
      updatedAtMs: 13,
    ),
    StoryChapter(
      id: 'ending',
      volumeId: 'east',
      title: '尾声',
      text: _later,
      summary: '归乡',
      memory: '终局设定',
      authorsNote: '未来视角',
      updatedAtMs: 14,
    ),
  ],
  deletedChapters: {'removed': 7},
  deletedVolumes: {'removed-volume': 9},
  orderUpdatedAtMs: 15,
  metadataUpdatedAtMs: 16,
);
const _art = [
  StoryIllustration(id: 'port-art', chapterId: 'port', offset: -1),
  StoryIllustration(id: 'end-art', chapterId: 'ending', offset: 12),
];

class _Memory extends StorageService {
  late AppPersistedState last;

  @override
  Future<AppPersistedState> load() =>
      throw StateError('Unexpected disk access');

  @override
  Future<void> save(AppPersistedState state) async => last = state;

  StoryDocument get persisted => StoryDocument.fromJson(
    jsonDecode(
      jsonEncode(
        last.stories.firstWhere((s) => s.id == last.activeStoryId).toJson(),
      ),
    ) as Map<String, dynamic>,
  );
}

class _Text extends NovelAiTextService {
  _Text(this.responses)
    : super(client: MockClient((_) => throw StateError('Unexpected request')));

  final List<List<String>> responses;
  final prompts = <String>[];
  void Function(int index)? afterChunk;

  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    final chunks = responses[prompts.length];
    prompts.add(input);
    for (final (i, chunk) in chunks.indexed) {
      yield chunk;
      afterChunk?.call(i);
    }
  }
}

class _Session {
  _Session(
    List<List<String>> responses, {
    StoryBook book = _book,
    String chapter = 'port',
    StoryGenerationConfig config = _config,
  }) : text = _Text(responses) {
    app = AppController(storage: storage, textService: text);
    addTearDown(app.dispose);
    app.importStoryText(
      title: '航标',
      content: '',
      book: book,
      illustrations: _art,
    );
    app.updateStoryConfig(config);
    app.selectChapter(chapter);
  }
  final storage = _Memory();
  final _Text text;
  late final AppController app;
}

void _expectIntact(StoryDocument story, String addition) {
  final book = story.book;
  final source = _book.chapter('port')!;
  final port = book.chapter('port')!;
  expect(story.content, '$_opening$_middle$addition\r\n$_later');
  expect(book.chapters.map((c) => c.text).join(), story.content);
  expect(
    book.chapters.map((c) => c.id).toSet(),
    hasLength(book.chapters.length),
  );
  expect(book.chapters.first.toJson(), _book.chapters.first.toJson());
  expect(book.chapters.last.toJson(), _book.chapters.last.toJson());
  expect(port.title, source.title);
  expect(port.summary, source.summary);
  expect(port.memory, source.memory);
  expect(port.authorsNote, source.authorsNote);
  expect(port.volumeId, source.volumeId);
  expect(
    book.volumes.map((v) => v.toJson()),
    _book.volumes.map((v) => v.toJson()),
  );
  expect(book.outline, _book.outline);
  expect(book.metadataUpdatedAtMs, _book.metadataUpdatedAtMs);
  expect(book.deletedChapters['removed'], 7);
  expect(book.deletedVolumes, _book.deletedVolumes);
  expect(
    story.illustrations.map((i) => (i.id, i.chapterId, i.offset)),
    _art.map((i) => (i.id, i.chapterId, i.offset)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Generated heading preferences survive copy, JSON and legacy data', () {
    final legacy = StoryGenerationConfig.fromJson({});
    expect(legacy.splitGeneratedHeadings, isTrue);
    expect(legacy.chapterTarget, 0);
    final edited = _config.copyWith(
      splitGeneratedHeadings: false,
      chapterTarget: 2300,
    );
    final restored = StoryGenerationConfig.fromJson(
      jsonDecode(jsonEncode(edited.toJson())) as Map<String, dynamic>,
    ).copyWith(temperature: 0.8);
    expect(restored.splitGeneratedHeadings, isFalse);
    expect(restored.chapterTarget, 2300);
    expect(restored.model, _config.model);
    expect(
      StoryGenerationConfig.fromJson({'chapterTarget': -42}).chapterTarget,
      0,
    );
    expect(
      StoryGenerationConfig.fromJson({'chapterTarget': 100001}).chapterTarget,
      100000,
    );
  });

  test('Split respects a code fence opened before the generation boundary', () {
    const source = StoryChapter(
      id: 'log',
      title: '记录',
      text: '## 记录\n~~~markdown\n',
    );
    const addition = '## 示例\n~~~\n\n## 回航\n海上起了风。';
    final generated = StoryBook(
      chapters: [source.copyWith(text: source.text + addition)],
    );
    final split = generated.splitContinuation(source, source.text.length, 42);
    expect(split.content, generated.content);
    expect(split.chapters.map((c) => c.title), ['记录', '回航']);
    expect(split.chapters.first.id, source.id);
    expect(split.chapters.last.text, '## 回航\n海上起了风。');
  });

  test(
    'Stopping mid-stream keeps received text without splitting a partial title',
    () async {
      const partial = '远处传来一声钟响。\n## 第二章 海';
      final session = _Session([
        [partial, '雾\n她终于上船。'],
      ]);
      session.text.afterChunk = (_) => session.app.stopStoryGeneration();
      await session.app.continueStory();
      expect(session.app.activeChapterId, 'port');
      expect(session.app.activeStory.book.chapters, hasLength(3));
      _expectIntact(session.app.activeStory, partial);
      session.app.undoLastStoryContinuation();
      _expectIntact(session.app.activeStory, '');
    },
  );

  test('Streamed headings split only when complete and select the last new chapter', () async {
    const chunks = [
      '一艘船靠岸。\r',
      '\n\r\n#',
      '# 第二',
      '章 海雾🌙\r\n船笛响起。\r\n第',
      '三章：退潮\r\n她抬头。',
    ];
    final session = _Session([chunks]);
    final app = session.app;
    final during = <(String, int)>[];
    session.text.afterChunk = (_) =>
        during.add((app.activeChapterId, app.activeStory.book.chapters.length));
    await app.continueStory();
    expect(app.storyError, isNull);
    expect(during, List.filled(chunks.length, ('port', 3)));
    final book = app.activeStory.book;
    expect(book.chapters.map((c) => c.title), [
      '序章',
      '第一章 港口',
      '第二章 海雾🌙',
      '第三章：退潮',
      '尾声',
    ]);
    final second = book.chapters[2], third = book.chapters[3];
    expect(book.chapters[1].text, '$_middle一艘船靠岸。\r\n\r\n');
    expect(second.text, '## 第二章 海雾🌙\r\n船笛响起。\r\n');
    expect(third.text, '第三章：退潮\r\n她抬头。\r\n');
    for (final created in [second, third]) {
      expect(created.volumeId, 'west');
      expect(created.summary, isEmpty);
      expect(created.memory, isNull);
      expect(created.authorsNote, isNull);
    }
    expect(app.activeChapterId, third.id);
    expect(app.activeStoryText, '第三章：退潮\r\n她抬头。');
    expect(book.orderUpdatedAtMs, greaterThan(_book.orderUpdatedAtMs));
    expect(app.storyEvents.single.charsAdded, chunks.join().length);
    expect(session.text.prompts.single, isNot(contains('最后一班渡船')));
    _expectIntact(app.activeStory, chunks.join());
    _expectIntact(session.storage.persisted, chunks.join());
    expect(
      session.storage.last.storyProgress[app.activeStory.id]?.chapterId,
      third.id,
    );
  });

  test('Undo and redo restore the chapter, selection, and generated IDs as one edit', () async {
    const prose = '\n\n## 远洋\n又一盏灯亮了。';
    final app = _Session([
      [prose],
    ]).app;
    await app.continueStory();
    final added = app.activeChapterId;
    expect(added, isNot('port'));
    expect(app.activeStory.book.chapter(added)?.title, '远洋');
    app.undoLastStoryContinuation();
    expect(app.activeChapterId, 'port');
    expect(app.activeStoryText, _middle);
    expect(app.canUndoStory, isFalse);
    expect(app.canRedoStory, isTrue);
    expect(app.activeStory.book.deletedChapters, contains(added));
    _expectIntact(app.activeStory, '');
    app.redoLastStoryChange();
    expect(app.activeChapterId, added);
    expect(app.activeStory.book.deletedChapters, isNot(contains(added)));
    expect(app.canRedoStory, isFalse);
    _expectIntact(app.activeStory, prose);
  });

  test(
    'Retry replaces the whole generated sequence in its original chapter',
    () async {
      const first = '\n第二章 海岛\n登上小岛。\n第三章 风暴\n雷声滚滚。';
      const replacement = '\nChapter II: Lanterns\nA light appeared.';
      final session = _Session([
        [first],
        [replacement],
      ]);
      final app = session.app;
      await app.continueStory(guidance: '描写港口');
      final abandoned = app.activeStory.book.chapters
          .skip(2)
          .take(2)
          .map((c) => c.id)
          .toList();
      expect(app.activeChapterId, abandoned.last);
      expect(app.canRetryStory, isTrue);
      await app.retryLastStoryContinuation();
      expect(app.storyError, isNull);
      expect(session.text.prompts, hasLength(2));
      expect(session.text.prompts.last, session.text.prompts.first);
      final book = app.activeStory.book;
      expect(book.chapters, hasLength(4));
      expect(book.chapters[2].title, 'Chapter II: Lanterns');
      expect(app.activeChapterId, book.chapters[2].id);
      for (final id in abandoned) {
        expect(book.chapter(id), isNull);
        expect(book.deletedChapters, contains(id));
      }
      _expectIntact(app.activeStory, replacement);
      app.undoLastStoryContinuation();
      expect(app.activeChapterId, 'port');
      _expectIntact(app.activeStory, '');
      expect(app.canUndoStory, isFalse);
    },
  );

  test(
    'An empty retry keeps the generated chapters, illustrations and undo point',
    () async {
      const first = '\n第二章 海岛\n登上小岛。';
      final session = _Session([
        [first],
        [],
      ]);
      final app = session.app;
      await app.continueStory();
      final selected = app.activeChapterId;
      final saved = app.activeStory.toJson();
      expect(selected, isNot('port'));
      await app.retryLastStoryContinuation();
      expect(app.storyError, isNotNull);
      expect(app.activeChapterId, selected);
      expect(app.activeStory.toJson(), saved);
      expect(app.canRetryStory, isTrue);
      _expectIntact(session.storage.persisted, first);
      app.undoLastStoryContinuation();
      _expectIntact(app.activeStory, '');
      expect(app.canUndoStory, isFalse);
      expect(app.canRetryStory, isFalse);
      app.redoLastStoryChange();
      await app.retryLastStoryContinuation();
      _expectIntact(app.activeStory, first);
      expect(session.text.prompts, hasLength(2));
    },
  );

  test(
    'A retry interrupted after a chunk never publishes a partial replacement',
    () async {
      final session = _Session([
        ['原来的段落。'],
        ['改写一半。', '未完成。'],
      ]);
      final app = session.app;
      await app.continueStory();
      final saved = app.activeStory;
      var sawDraft = false;
      session.text.afterChunk = (_) {
        if (app.activeStory != saved) sawDraft = true;
        throw const NovelAiTextException('disconnected');
      };
      await app.retryLastStoryContinuation();
      expect(app.storyError, 'disconnected');
      expect(sawDraft, isFalse);
      expect(app.activeStory, same(saved));
      expect(app.canRetryStory, isTrue);
    },
  );

  test(
    'Retry cannot overwrite edits, including a pending editor flush',
    () async {
      final session = _Session([
        ['继续。'],
      ]);
      final app = session.app;
      await app.continueStory();
      app.flushStoryEdits = () => app.applyRewrittenStoryContent('手工改稿。');
      await app.retryLastStoryContinuation();
      expect(app.activeStoryText, '手工改稿。');
      expect(app.canRetryStory, isFalse);
      expect(session.text.prompts, hasLength(1));
      expect(app.canUndoStory, isTrue);
    },
  );

  test('Restoring a snapshot invalidates the old retry action', () async {
    final session = _Session([
      ['新一段。'],
    ]);
    final app = session.app;
    final snapshot = app.createStorySnapshot();
    await app.continueStory();
    app.restoreStorySnapshot(snapshot.id);
    await app.retryLastStoryContinuation();
    expect(app.activeStoryText, _middle);
    expect(app.canRetryStory, isFalse);
    expect(session.text.prompts, hasLength(1));
  });

  test(
    'Returning from an illustration cannot undo into a different story',
    () async {
      final session = _Session([
        ['新一段。'],
      ]);
      final app = session.app;
      final other = app.stories.firstWhere((s) => s.id != app.activeStory.id);
      await app.continueStory();
      expect(app.canRetryStory, isTrue);
      app.returnToStoryStudio(storyId: other.id);
      expect(app.canRetryStory, isFalse);
      expect(app.canUndoStory, isFalse);
      await app.retryLastStoryContinuation();
      app.undoLastStoryContinuation();
      expect(app.activeStory.content, other.content);
      expect(session.text.prompts, hasLength(1));
    },
  );

  test(
    'A target is a reminder, never a forced split or a truncation limit',
    () async {
      final prose = List.filled(60, '潮水涌来，又退回海里。\n').join();
      final session = _Session([
        [prose],
      ], config: _config.copyWith(chapterTarget: 100));
      await session.app.continueStory();
      expect(session.app.storyError, isNull);
      expect(session.app.activeChapterId, 'port');
      expect(session.app.activeStory.book.chapters, hasLength(3));
      expect(session.storage.last.storyConfig.chapterTarget, 100);
      _expectIntact(session.app.activeStory, prose);
    },
  );

  test('Disabling splitting leaves later headings and the original title untouched', () async {
    for (final title in ['', '手工章名']) {
      const prose = '\n## 第二章 远行\n她走出港口。';
      final chapter = _book
          .chapter('port')!
          .copyWith(title: title, text: '月光照在海面。\r\n');
      final session = _Session(
        [
          [prose],
        ],
        book: _book.replaceChapter(chapter),
        config: _config.copyWith(splitGeneratedHeadings: false),
      );
      await session.app.continueStory();
      expect(session.app.storyError, isNull);
      expect(session.app.activeChapterId, 'port');
      expect(session.app.activeStoryText, '月光照在海面。$prose');
      final persisted = session.storage.persisted.book;
      expect(persisted.chapter('port')!.title, title);
      expect(persisted.chapters, hasLength(3));
      expect(session.storage.last.storyConfig.splitGeneratedHeadings, isFalse);
    }
  });

  test('Ordinary sentences, fenced examples and writing notes stay in the source chapter', () async {
    const prose =
        '\n第二章的线索藏在旧报纸里\n第三章：这句话真的在书里吗？'
        '\n```markdown\n## 示例\n第四章 山海\n```'
        '\n~~~\nChapter V: Example\n~~~\n## 创作说明\n这只是说明。';
    final session = _Session([
      [prose],
    ]);
    await session.app.continueStory();
    expect(session.app.storyError, isNull);
    expect(session.app.activeChapterId, 'port');
    expect(session.app.activeStory.book.chapters, hasLength(3));
    _expectIntact(session.app.activeStory, prose);
  });

  test(
    'Whole-book continuation does not lose text at chapter boundaries',
    () async {
      const prose = '\n\n## 番外\n海边只剩一排脚印。';
      final session = _Session([
        [prose],
      ], chapter: '');
      await session.app.continueStory();
      expect(session.app.storyError, isNull);
      expect(session.app.activeChapterId, isEmpty);
      expect(session.app.activeStory.content, '${_book.content}$prose');
      expect(session.storage.persisted.content, '${_book.content}$prose');
      session.app.undoLastStoryContinuation();
      expect(session.app.activeStory.content, _book.content);
    },
  );
}
