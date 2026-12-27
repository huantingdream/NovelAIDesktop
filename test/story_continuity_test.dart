import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/story_script_runner.dart';

class _Memory extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Text extends NovelAiTextService {
  String inputText = '';
  int? maxLength;
  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    inputText = input;
    maxLength = config.maxLength;
    yield '再续一行。';
  }
}

const _official = StoryGenerationConfig();
const _custom = StoryGenerationConfig(backend: StoryEngineBackend.customAi);
const _later = StoryChapter(
  id: 'later',
  title: '后章机密',
  text: '## 后章机密\n未来正文',
  summary: '未来摘要',
);
const _prior = StoryChapter(
  id: 'past',
  title: '过去',
  text: '## 过去\n转过桥头，海棠说了暗号。🌙\n',
  summary: '一行人遇见了守门人。',
);
const _active = StoryChapter(id: 'active', title: '门后', text: '推开铜门。\n');

AppController _workspace({
  NovelAiTextService? service,
  List<StoryChapter> past = const [_prior],
  StoryChapter current = _active,
  String memory = '故事记忆',
  String outline = '大纲主线',
}) {
  final app = AppController(
    storage: _Memory(),
    textService: service ?? _Text(),
  );
  addTearDown(app.dispose);
  final doc = app.importStoryText(
    title: '开门',
    content: '',
    book: StoryBook(chapters: [...past, current, _later], outline: outline),
  );
  app.updateActiveStory(
    doc.copyWith(
      memory: memory,
      authorsNote: '笔触细腻',
      lorebook: const [
        LorebookEntry(
          id: 'end',
          name: '人物',
          keys: ['海棠'],
          content: '守门人有一只白猫。',
        ),
        LorebookEntry(
          id: 'secret',
          name: '剧透',
          keys: ['未来正文', '未来摘要', '后章机密'],
          content: '不应触发的设定',
        ),
        LorebookEntry(
          id: 'disabled',
          name: '禁用',
          keys: ['海棠'],
          content: '禁用设定',
          enabled: false,
        ),
        LorebookEntry(
          id: 'generated-labels',
          name: '保留字',
          keys: ['上章结尾', '全书大纲', '前文摘要与节选', 'Current chapter', '本章目标', '悬念'],
          content: '自动标题不应触发设定',
        ),
      ],
    ),
  );
  app.selectChapter(current.id);
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Preview and sent continuation retain the last real ending even with a summary, skipping blank headings', () async {
    final service = _Text();
    final app = _workspace(
      service: service,
      past: const [
        _prior,
        StoryChapter(id: 'blank', title: '待写', text: '  \n'),
        StoryChapter(id: 'heading', title: '尚未动笔', text: '## 尚未动笔\n\n'),
      ],
    );
    final doc = app.storyForModel(app.activeStory);
    expect(doc.content, '推开铜门。');
    expect(doc.memory, '故事记忆');
    expect(doc.continuity!.previous.last.id, 'heading');
    expect(doc.toJson().containsKey('continuity'), isFalse);
    expect(jsonEncode(doc.toJson()['book']), isNot(contains('后章机密')));
    final preview = StoryContextBuilder.forGeneration(
      doc,
      app.storyConfig,
      guidance: '追问暗号',
    );
    expect(preview.triggeredLorebook.map((e) => e.id), ['end']);
    for (final wanted in [
      '故事记忆',
      '大纲主线',
      '遇见了守门人',
      '上章结尾',
      '海棠说了暗号。🌙',
      '守门人有一只白猫。',
      '门后',
      '推开铜门。',
      '笔触细腻',
      '追问暗号',
    ]) {
      expect(preview.promptText, contains(wanted));
    }
    for (final hidden in ['后章机密', '未来正文', '未来摘要', '不应触发的设定', '禁用设定']) {
      expect(preview.promptText, isNot(contains(hidden)));
    }
    final saved = app.activeStory.book;
    await app.continueStory(guidance: '追问暗号');
    expect(app.storyError, isNull);
    expect(service.inputText, preview.promptText);
    expect(app.activeStoryText, '推开铜门。再续一行。');
    expect(app.activeStory.book.chapters.first, same(saved.chapters.first));
    expect(app.activeStory.book.chapters.last, same(_later));
    expect(app.activeStory.continuity, isNull);
    expect(app.activeStory.memory, '故事记忆');
    expect(app.activeStory.lorebook.first.alwaysActive, isFalse);
  });

  test('History covers the beginning, unannotated excerpts and the recent arc in both backends', () {
    final past = [
      for (var i = 0; i < 9; i++)
        StoryChapter(
          id: 'c$i',
          title: 'Part $i',
          text: 'prose $i',
          summary: 'summary $i',
        ),
      StoryChapter(
        id: 'raw',
        title: 'Other',
        text: 'StartOfRaw${'界' * 25000}EndOfRaw',
      ),
      _prior,
    ];
    final app = _workspace(past: past);
    app.setLanguage(AppLanguage.en);
    for (final config in [_official, _custom]) {
      final doc = app.storyForModel(app.activeStory);
      final prompt = StoryContextBuilder.forGeneration(doc, config);
      expect(prompt.trimmedPrefix, isTrue);
      for (final target in [
        'summary 0',
        'summary 4',
        'summary 8',
        'StartOfRaw',
        'EndOfRaw',
        '[Previous ending]',
        '海棠说了暗号。🌙',
        '[Current chapter]',
        '门后',
      ]) {
        expect(prompt.promptText, contains(target));
      }
      expect(prompt.promptText, isNot(contains('未来正文')));
      expect(prompt.promptText, isNot(contains('prose 0')));
    }
  });

  test('Long memory, outline, guidance and manuscript keep recent prose and Unicode-safe endings within budget', () {
    final long = '梦🌏' * 15000;
    final app = _workspace(
      past: [
        for (var i = 0; i < 40; i++)
          StoryChapter(
            id: 'old$i',
            title: '标题 $i',
            text: '事件$i',
            summary: '信息$i $long',
          ),
        _prior.copyWith(text: '$long 海棠推门🌙'),
      ],
      current: _active.copyWith(text: '$long 当前结尾🌻\n'),
      memory: '记忆 $long',
      outline: '主线 $long',
    );
    for (final config in [
      _official,
      _custom,
      ...NaiTextModel.values.map((m) => _official.copyWith(model: m)),
    ]) {
      final doc = app.storyForModel(app.activeStory);
      final prompt = StoryContextBuilder.forGeneration(
        doc,
        config,
        subscriptionLimit: 1024,
        guidance: '$long 引导',
      );
      if (config.backend == StoryEngineBackend.customAi) {
        expect(
          prompt.promptText.length,
          lessThanOrEqualTo(config.model.maxContextChars),
        );
      } else {
        expect(
          prompt.estimatedTokens,
          lessThanOrEqualTo(1024 - config.maxLength),
        );
      }
      expect(prompt.trimmedPrefix, isTrue);
      expect(utf8.decode(utf8.encode(prompt.promptText)), prompt.promptText);
      for (final key in ['海棠推门🌙', '一只白猫', '当前结尾🌻', '引导', '门后', '记忆', '主线']) {
        expect(prompt.promptText, contains(key), reason: config.model.id);
      }
    }
  });

  test('Empty chapters inherit the preceding ending once and honor explicit empty overrides', () {
    final app = _workspace(
      past: [_prior.copyWith(summary: '')],
      current: _active.copyWith(text: '', memory: '', authorsNote: ''),
    );
    final projected = app.storyForModel(app.activeStory);
    expect(projected.content, isEmpty);
    final prompt = StoryContextBuilder.forGeneration(projected, _official);
    expect('海棠说了暗号'.allMatches(prompt.promptText), hasLength(1));
    expect(prompt.promptText, contains('门后'));
    expect(prompt.promptText, isNot(contains('故事记忆')));
    expect(prompt.promptText, isNot(contains('笔触细腻')));
    expect(app.activeStory.memory, '故事记忆');
    app.selectChapter('');
    final whole = StoryContextBuilder.forGeneration(
      app.storyForModel(app.activeStory),
      _official,
    );
    expect(whole.promptText, isNot(contains('上章结尾')));
    expect('海棠说了暗号'.allMatches(whole.promptText), hasLength(1));
    expect('未来正文'.allMatches(whole.promptText), hasLength(1));
  });

  test('Chapter goals use editor metrics and start steering towards a hook at 90 percent', () {
    for (final written in [8, 9, 10, 12]) {
      final app = _workspace(
        current: _active.copyWith(text: '**${'文' * (written - 1)}** 🌙\n'),
      );
      final doc = app.storyForModel(app.activeStory);
      expect(
        StoryTextMetrics.analyze(app.activeStoryText).effectiveChars,
        written,
      );
      for (final cfg in [_official, _custom]) {
        final built = StoryContextBuilder.forGeneration(
          doc,
          cfg.copyWith(chapterTarget: 10),
        );
        expect(built.promptText, contains('本章目标 10 字，已写 $written 字'));
        expect(built.triggeredLorebook.map((e) => e.id), ['end']);
        expect(built.promptText, isNot(contains('阶段性情节')));
        expect(built.promptText, isNot(contains('未来正文')));
        if (written < 9) {
          expect(built.promptText, contains('按正常节奏推进本章'));
          expect(built.promptText, isNot(contains('悬念')));
        } else {
          for (final phrase in [
            '悬念',
            '待回应的动作',
            '未解问题',
            '留待下章',
            '不总结',
            '不完结全书',
            '不另起标题',
          ]) {
            expect(built.promptText, contains(phrase));
          }
        }
      }
    }
  });

  test('Per-chapter goals override the global setting and never truncate a continuation', () async {
    final service = _Text();
    final app = _workspace(
      service: service,
      current: _active.copyWith(targetChars: 4),
    );
    app.updateStoryConfig(app.storyConfig.copyWith(chapterTarget: 500));
    final doc = app.storyForModel(app.activeStory);
    final preview = StoryContextBuilder.forGeneration(doc, app.storyConfig);
    expect(preview.promptText, contains('本章目标 4 字，已写 5 字'));
    expect(preview.promptText, contains('悬念'));
    await app.continueStory();
    expect(app.storyError, isNull);
    expect(service.inputText, preview.promptText);
    expect(app.activeStoryText, '推开铜门。再续一行。');
    expect(app.activeStory.book.chapters, hasLength(3));
    expect(app.activeStory.book.chapter('active')!.targetChars, 4);
    expect(app.activeStory.book.chapters.last, same(_later));
    expect(app.activeStory.content, isNot(contains('本章目标')));
    final unlimited = _workspace(current: _active.copyWith(targetChars: 0));
    final off = StoryContextBuilder.forGeneration(
      unlimited.storyForModel(unlimited.activeStory),
      app.storyConfig,
    );
    expect(off.promptText, isNot(contains('本章目标')));
  });

  test('the controller limits the last turn and restores the configured length after crossing the goal', () async {
    final service = _Text();
    final app = _workspace(
      service: service,
      current: _active.copyWith(text: '雨' * 998, targetChars: 1000),
    );
    app.updateStoryConfig(
      _official.copyWith(maxLength: 200, chapterTarget: 3000),
    );
    await app.continueStory(guidance: '保留门后的秘密');
    expect(service.maxLength, 16);
    expect(service.inputText, contains('还差 2 字'));
    expect(service.inputText, contains('保留门后的秘密'));
    expect(app.storyConfig.maxLength, 200);
    expect(app.activeStoryText, endsWith('再续一行。'));
    expect(StoryTextMetrics.analyze(app.activeStoryText).effectiveChars, 1003);
    await app.continueStory();
    expect(service.maxLength, 200);
    expect(service.inputText, contains('已达目标'));
    expect(app.activeChapterId, 'active');
    expect(app.activeStoryText, isNot(contains('本章目标')));
  });

  test('Volume cues follow only the prior boundary and explicit closing chapter flag', () {
    String prompt({bool last = false, int goal = 0, String previous = 'a'}) {
      final app = _workspace(
        past: [_prior.copyWith(volumeId: previous)],
        current: _active.copyWith(volumeId: 'b', closesVolume: last),
      );
      return StoryContextBuilder.forGeneration(
        app.storyForModel(app.activeStory),
        _official.copyWith(chapterTarget: goal),
      ).promptText;
    }

    expect(prompt(), contains('本章开启新卷'));
    expect(prompt(), contains('承接上卷线索'));
    expect(prompt(previous: 'b'), contains('交给下章接续'));
    expect(prompt(previous: 'b'), isNot(contains('新卷')));
    expect(prompt(previous: ''), isNot(contains('新卷')));
    expect(prompt(previous: 'b', goal: 5), isNot(contains('卷末章')));
    expect(prompt(last: true), contains('本章是卷末章'));
    expect(prompt(last: true), contains('只收束本卷主线'));
    expect(prompt(last: true), isNot(contains('阶段性情节')));
    expect(prompt(last: true, goal: 50), isNot(contains('阶段性情节')));
    final close = prompt(last: true, goal: 5);
    for (final key in ['只收束本卷的阶段性情节', '伏笔', '不完结全书', '留待下章']) {
      expect(close, contains(key));
    }
  });

  test('Guidance and resume retain chapter goals while whole-book and adventure stay isolated', () {
    final app = _workspace(
      past: [_prior.copyWith(volumeId: 'one')],
      current: _active.copyWith(
        volumeId: 'two',
        closesVolume: true,
        targetChars: 5,
      ),
    );
    final doc = app.storyForModel(app.activeStory);
    app.selectChapter('');
    final whole = app.storyForModel(app.activeStory);
    for (final cfg in [_official, _custom]) {
      final goal = cfg.copyWith(chapterTarget: 100);
      for (final built in [
        StoryContextBuilder.forGeneration(whole, goal),
        StoryContextBuilder.forGeneration(
          doc.copyWith(adventureMode: true),
          goal,
        ),
      ]) {
        for (final key in ['本章目标', '本章开启新卷', '卷末章', '留待下章']) {
          expect(built.promptText, isNot(contains(key)));
        }
      }
      for (final resume in [false, true]) {
        final built = StoryContextBuilder.forGeneration(
          doc,
          goal.copyWith(model: NaiTextModel.xialong),
          guidance: '用户剧情引导',
          resumeXialong: resume,
        );
        for (final key in ['本章目标 5 字', '本章开启新卷', '卷末章', '留待下章', '用户剧情引导']) {
          expect(key.allMatches(built.promptText), hasLength(1));
          expect(
            built.promptText.indexOf(key),
            greaterThan(built.promptText.indexOf('推开铜门。')),
          );
        }
      }
    }
  });

  test('Pacing uses the unclipped chapter length and shares the context budget in English', () {
    final app = _workspace(
      past: [_prior.copyWith(volumeId: 'one')],
      current: _active.copyWith(
        volumeId: 'two',
        closesVolume: true,
        text: '${'雨' * 30000}Tail\n',
      ),
    );
    app.setLanguage(AppLanguage.en);
    final doc = app.storyForModel(app.activeStory);
    for (final cfg in [_official, _custom]) {
      final built = StoryContextBuilder.forGeneration(
        doc,
        cfg.copyWith(chapterTarget: 30000),
        subscriptionLimit: 1024,
      );
      expect(built.trimmedPrefix, isTrue);
      for (final text in [
        'Chapter target 30000 characters, 30004 written',
        'opens a new volume',
        'immediate arc',
        'open question',
        'next chapter',
        '海棠说了暗号',
        'Tail',
      ]) {
        expect(built.promptText, contains(text));
      }
      if (cfg.backend == StoryEngineBackend.customAi) {
        expect(
          built.promptText.length,
          lessThanOrEqualTo(cfg.model.maxContextChars),
        );
      } else {
        expect(built.estimatedTokens, lessThanOrEqualTo(1024 - cfg.maxLength));
      }
    }
  });

  test('An untitled blank chapter gets a prompt-only ordinal after the last actual prose', () {
    final app = _workspace(
      past: const [
        _prior,
        StoryChapter(id: 'next', title: '第二章', text: '第二章\r\n  \n'),
      ],
      current: _active.copyWith(title: '', text: ''),
    );
    final doc = app.storyForModel(app.activeStory);
    final built = StoryContextBuilder.forGeneration(doc, _custom);
    expect(built.promptText, contains('海棠说了暗号。🌙'));
    expect(built.promptText, contains('[当前章节]\n第3章'));
    expect(built.promptText, isNot(contains('第二章')));
    expect(built.triggeredLorebook.map((e) => e.id), ['end']);
    expect(app.activeStoryText, isEmpty);
    expect(app.activeStory.book.chapter('active')!.title, isEmpty);
  });

  test(
    'Clipped custom context includes all wrappers in the character budget',
    () {
      final app = _workspace(
        past: [_prior.copyWith(text: '${'🌙' * 200}海棠🌙')],
        current: _active.copyWith(text: '🌻' * 300),
      );
      final doc = app.storyForModel(app.activeStory);
      for (final max in [0, 1, 6, 9, 23, 59, 110, 301, 524, 989]) {
        final built = StoryContextBuilder.assemble(
          doc,
          maxChars: max,
          guidance: '🌏' * 50,
        );
        expect(built.promptText.length, lessThanOrEqualTo(max));
        expect(utf8.decode(utf8.encode(built.promptText)), built.promptText);
      }
    },
  );

  test('Script transforms can steer this chapter without seeing future chapters or erasing the earlier ending', () async {
    final app = _workspace();
    final doc = app.storyForModel(app.activeStory);
    final runner = StoryScriptRunner(false);
    addTearDown(runner.dispose);
    await runner.start(const [
      StoryScript(
        id: 'check',
        name: 'Check scope',
        enabled: true,
        source: """
        if ((await api.v1.document.text()) !== '推开铜门。') throw Error();
        api.v1.hooks.register('onBeforeContextBuild', p => {
          if (!p.lorebookEntries.find(e=>e[0]==='end')[1].active) throw Error();
          return {memory:{content:'替换记忆'}, storyText:{content:p.storyText.content+'临时段落'}};
        });
        api.v1.hooks.register('onContextBuilt', p => ({messages:p.messages}));
      """,
      ),
    ], doc);
    final built = await runner.prepare(doc, _custom, guidance: '继续');
    expect(built.promptText, contains('替换记忆'));
    expect(built.promptText, contains('临时段落'));
    expect(built.promptText, contains('海棠说了暗号'));
    expect(built.promptText, isNot(contains('未来正文')));
    expect(built.includesGuidance, isTrue);
    final paced = await runner.prepare(
      doc,
      _custom.copyWith(chapterTarget: 10),
      guidance: '',
    );
    expect(paced.promptText, contains('临时段落'));
    expect(paced.promptText, contains('本章目标 10 字，已写 5 字'));
    expect(paced.promptText, contains('按正常节奏推进本章'));
    expect(paced.promptText, isNot(contains('悬念')));
    expect(app.activeStoryText, '推开铜门。');
  });

  test('Custom provider receives the assembled chapter and one copy of the guidance', () async {
    final app = _workspace();
    final doc = app.storyForModel(app.activeStory);
    const guidance = '独特写作要求';
    final preview = StoryContextBuilder.forGeneration(
      doc,
      _custom,
      guidance: guidance,
    );
    final service = NovelAiTextService(
      client: MockClient((r) async {
        final body = jsonDecode(utf8.decode(r.bodyBytes));
        final sent = body['messages'].last['content'] as String;
        expect(sent, contains(preview.promptText));
        expect(guidance.allMatches(sent), hasLength(1));
        expect(sent, isNot(contains('未来正文')));
        return http.Response(
          '{"choices":[{"message":{"content":"next"}}]}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    const profile = AiProfile(
      id: 'fake',
      name: 'Test',
      protocol: AiProtocol.openai,
      baseUrl: 'https://example.invalid',
      model: 'test',
    );
    final reply = await service.generateWithCustomAi(
      profile: profile,
      doc: doc,
      context: preview,
      config: _custom,
      guidance: guidance,
    );
    expect(reply, 'next');
  });
}
