import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/story_context_compression.dart';

const _profile = AiProfile(
  id: 'local',
  name: 'Mock',
  protocol: AiProtocol.openai,
  baseUrl: 'https://summaries.invalid/v1',
  model: 'offline',
);
const _native = StoryGenerationConfig(
  optionsByModel: {NaiTextModel.kayra: StoryModelOptions(contextTokens: 2048)},
);
const _custom = StoryGenerationConfig(backend: StoryEngineBackend.customAi);
const _near = '玻璃窗上忽然多出了一只蓝色的手印。';

StoryDocument _story(String text) => StoryDocument(
  id: 'tower',
  title: '白潮',
  book: StoryBook(
    chapters: [StoryChapter(id: 'now', title: '归航', text: text)],
  ),
  updatedAtMs: 200,
);

class _Harness {
  final compressor = StoryContextCompressor();
  final excerpts = <String>[];
  final prompts = <String>[];
  int starts = 0, failures = 0, active = 0, peak = 0;
  Future<String> Function(int)? respond;
  late final service = NovelAiTextService(
    textBaseUrl: 'https://native.invalid',
    client: MockClient((request) async {
      final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map;
      final messages = body['messages'] as List?;
      final String content;
      if (messages != null && body['stream'] != true) {
        excerpts.add(messages.last['content'] as String);
        active++;
        if (active > peak) peak = active;
        try {
          content =
              await respond?.call(excerpts.length) ?? '剧情摘录${excerpts.length}。';
        } finally {
          active--;
        }
      } else {
        prompts.add(
          (messages?.last['content'] ?? body['prompt'] ?? body['input'])
              as String,
        );
        content = '那人已经走远。';
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'choices': [
              {
                'message': {'content': content},
              },
            ],
          }),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );

  Future<StoryDocument> run(
    StoryDocument doc, {
    StoryGenerationConfig config = _native,
    AiProfile profile = _profile,
    int? limit,
    String guidance = '',
    bool Function()? cancelled,
  }) => compressor.compress(
    service: service,
    doc: doc,
    config: config,
    profile: profile,
    subscriptionLimit: limit,
    guidance: guidance,
    cancelled: cancelled,
    onStart: () => starts++,
    onFailure: () => failures++,
  );
}

void main() {
  test(
    'short prose, only an oversized note, and no input never call AI',
    () async {
      final h = _Harness();
      final short = _story(_near);
      final note = short.copyWith(authorsNote: '风' * 9000);
      expect(
        StoryContextBuilder.forGeneration(note, _native).trimmedPrefix,
        isTrue,
      );
      expect(await h.run(short), same(short));
      expect(await h.run(note), same(note));
      final long = _story('云' * 9000);
      expect(await h.run(long, limit: 16), same(long));
      expect(
        await h.run(long, profile: _profile.copyWith(model: '')),
        same(long),
      );
      expect(h.excerpts, isEmpty);
      expect(h.starts, 0);
      expect(h.failures, 0);
    },
  );

  for (final config in [
    _native,
    _custom,
    for (final model in [
      NaiTextModel.xialong,
      NaiTextModel.glm46,
      NaiTextModel.erato,
    ])
      StoryGenerationConfig(
        model: model,
        optionsByModel: {model: const StoryModelOptions(contextTokens: 2048)},
      ),
  ]) {
    test(
      '${config.backend.name} ${config.model.name} sends recap and original ending in its actual prompt',
      () async {
        final h = _Harness();
        final doc = _story('旧书信${'走' * 17400}$_near')
            .copyWith(memory: '满月时灯塔变成蓝色。', authorsNote: '保持第三人称。');
        final before = doc.toJson();
        const guide = '写雨声';
        final base = StoryContextBuilder.forGeneration(
          doc,
          config,
          guidance: guide,
        );
        expect(base.omittedProseChars, greaterThan(0));
        final result = await h.run(doc, config: config, guidance: guide);
        expect(result, isNot(same(doc)));
        expect(result.book, same(doc.book));
        expect(result.content, doc.content);
        expect(doc.continuity, isNull);
        expect(doc.toJson(), before);
        expect(result.toJson(), before);
        expect(
          h.excerpts.join(),
          doc.content.substring(0, base.omittedProseChars),
        );
        expect(h.starts, 1);
        expect(h.failures, 0);
        final assembled = StoryContextBuilder.forGeneration(
          result,
          config,
          guidance: guide,
        );
        if (config.backend == StoryEngineBackend.customAi) {
          await h.service.generateWithCustomAi(
            profile: _profile,
            doc: doc,
            context: assembled,
            config: config,
            guidance: guide,
          );
        } else {
          await h.service
              .generateStream(
                token: 'offline-placeholder',
                input: assembled.promptText,
                config: config,
              )
              .join();
        }
        final prompt = h.prompts.single;
        expect(prompt, isNot(contains('旧书信')));
        for (final value in [
          _near,
          guide,
          doc.memory,
          doc.authorsNote,
          '剧情摘录1。',
        ]) {
          expect(prompt, contains(value));
          expect(h.excerpts.join(), isNot(contains(value)));
        }
        expect(prompt.indexOf('剧情摘录1。'), lessThan(prompt.indexOf(_near)));
      },
    );
  }

  test('chapter projection keeps manual summaries, previous ending, outline, lore and notes', () async {
    final h = _Harness();
    const bridge = '上章最后一句：快藏好船票。';
    const manual = StoryChapter(
      id: 'one',
      title: '出港',
      text: '手写摘要对应的正文不发送。',
      summary: '船上有一封密信。',
    );
    final prior = StoryChapter(
      id: 'two',
      title: '潮汐',
      text: '渔夫阿亮${'帆' * 6200}$bridge\n\n',
      memory: '不可使用其他章节的记忆',
    );
    const empty = StoryChapter(id: 'blank', title: '空章', text: '## 空章\n\n');
    const lore = LorebookEntry(
      id: 'lore',
      name: '阿亮',
      keys: ['阿亮'],
      content: '阿亮的左手受过伤。',
    );
    final doc = _story('本章开头${'雨' * 4500}$_near').copyWith(
      continuity: (
        previous: [manual, prior, empty],
        title: '归航',
        outline: '大纲：寻找灯塔。',
        zh: true,
        selected: true,
      ),
      memory: '当前记忆',
      authorsNote: '当前文风',
      lorebook: [lore],
      snapshots: const [],
    );
    final original = StoryContextBuilder.forGeneration(doc, _native);
    expect(original.previousEndingChapterId, prior.id);
    expect(original.previousEndingChars, greaterThan(bridge.length));
    expect(original.triggeredLorebook, contains(lore));
    final projected = await h.run(doc);
    expect(h.excerpts, [
      prior.text.trimRight().substring(
        0,
        prior.text.trimRight().length - original.previousEndingChars,
      ),
      doc.content.substring(0, original.omittedProseChars),
    ]);
    expect(projected.continuity!.previous.first, same(manual));
    expect(projected.continuity!.previous[1].text, prior.text);
    expect(projected.lorebook, same(doc.lorebook));
    expect(prior.summary, isEmpty);
    expect(projected.toJson(), doc.toJson());
    final context = StoryContextBuilder.forGeneration(projected, _native);
    expect(context.previousEndingChapterId, prior.id);
    expect(context.triggeredLorebook, contains(lore));
    for (final value in [
      doc.memory,
      doc.authorsNote,
      manual.summary,
      doc.continuity!.outline,
      lore.content,
      bridge,
      _near,
      '剧情摘录1。',
      '剧情摘录2。',
    ]) {
      expect(context.promptText, contains(value));
      expect(h.excerpts.join(), isNot(contains(value)));
    }
    expect(
      context.promptText.indexOf('剧情摘录1。'),
      lessThan(context.promptText.indexOf('剧情摘录2。')),
    );
    expect(context.promptText, isNot(contains(prior.memory!)));
    expect(h.excerpts.join(), isNot(contains(prior.memory!)));
  });

  test(
    'prior chapters alone can need compression while the current scene fits',
    () async {
      final h = _Harness();
      final prior = StoryChapter(
        id: 'earlier',
        title: '海口',
        text: '风灯下${'雨' * 5200}最后一艘船离开了港口。',
      );
      final doc = _story(_near).copyWith(
        continuity: (
          previous: [prior],
          title: '归航',
          outline: '勿发送大纲给摘要服务',
          zh: true,
          selected: true,
        ),
        snapshots: const [
          StorySnapshot(id: 'draft', label: '旧稿', content: '后续卷的秘密。'),
        ],
        illustrations: const [
          StoryIllustration(
            id: 'future',
            chapterId: 'later',
            caption: '后续章图片描述',
          ),
        ],
      );
      final base = StoryContextBuilder.forGeneration(doc, _native);
      expect(base.omittedProseChars, 0);
      final compressed = await h.run(doc);
      expect(
        h.excerpts.single,
        prior.text.substring(0, prior.text.length - base.previousEndingChars),
      );
      final prompt = StoryContextBuilder.forGeneration(
        compressed,
        _native,
      ).promptText;
      expect(prompt, contains('剧情摘录1。'));
      expect(prompt, contains('最后一艘船离开了港口。'));
      expect(prompt, contains(doc.continuity!.outline));
      expect(prompt, endsWith(_near));
      expect(prompt, isNot(contains('后续')));
      expect(compressed.toJson(), doc.toJson());
    },
  );

  test(
    'clipped prose recap cannot mask a new volume or chapter target',
    () async {
      final h = _Harness();
      const prior = StoryChapter(
        id: 'one',
        title: '第一卷',
        volumeId: 'v1',
        text: '夜渐深。',
      );
      final current = StoryChapter(
        id: 'two',
        title: '第二卷',
        volumeId: 'v2',
        text: '雨' * 5200,
        targetChars: 6000,
      );
      final doc = StoryDocument(
        id: 'rain',
        title: '雨',
        book: StoryBook(chapters: [current]),
        continuity: (
          previous: [prior],
          title: current.title,
          outline: '',
          zh: true,
          selected: true,
        ),
      );
      final compressed = await h.run(doc);
      final prompt = StoryContextBuilder.forGeneration(
        compressed,
        _native,
      ).promptText;
      for (final value in ['夜渐深。', '剧情摘录1。', '开启新卷', '6000', '5200']) {
        expect(prompt, contains(value));
      }
    },
  );

  test('whole book does not re-submit previous chapters or overwrite manual recaps', () async {
    final h = _Harness();
    final old = StoryChapter(id: 'old', title: '旧章', text: '雾' * 4200);
    final manual = StoryChapter(
      id: 'manual',
      title: '船',
      text: '船' * 4700,
      summary: '已写摘要。',
    );
    final current = StoryChapter(
      id: 'now',
      title: '夜',
      text: '${'夜' * 4800}$_near',
    );
    final doc = StoryDocument(
      id: 'novel',
      title: 'Night',
      book: StoryBook(chapters: [old, manual, current]),
      continuity: (
        previous: [old, manual],
        title: current.title,
        outline: '',
        zh: false,
        selected: false,
      ),
    );
    final result = await h.run(doc);
    expect(h.excerpts, hasLength(2));
    expect(h.excerpts.first, old.text);
    expect(h.excerpts.last, startsWith('夜'));
    expect(result.continuity!.previous[1], same(manual));
    expect(result.book, same(doc.book));
    final prompt = StoryContextBuilder.forGeneration(
      result,
      _native,
    ).promptText;
    expect(prompt, contains('[Previous chapters]'));
    expect(prompt, contains(manual.summary));
    expect(prompt, contains('剧情摘录2。'));
    expect(prompt, endsWith(_near));
  });

  test(
    'cached ranges survive small appends and regenerate only changed blocks',
    () async {
      final h = _Harness();
      final doc = _story('${'晨' * 11998}🦋${'暮' * 7400}$_near');
      final one = await h.run(doc);
      expect(h.excerpts, hasLength(2));
      expect(h.excerpts.first, '晨' * 11998);
      expect(h.excerpts.last, startsWith('🦋'));
      final again = await h.run(doc.copyWith(content: '${doc.content}潮水渐退。'));
      await h.run(
        doc.copyWith(
          content: doc.content.substring(0, doc.content.length - 30),
        ),
      );
      expect(h.excerpts, hasLength(2));
      expect(h.starts, 1);
      expect(
        again.continuity!.previous.single.summary,
        one.continuity!.previous.single.summary,
      );
      final changed = doc.copyWith(content: doc.content.replaceFirst('晨', '昼'));
      final result = await h.run(changed);
      expect(h.excerpts, hasLength(3));
      expect(h.excerpts.last, startsWith('昼'));
      expect(result.continuity!.previous.single.summary, '剧情摘录3。\n剧情摘录2。');
      final extended = changed.copyWith(
        content: '${changed.content}${'雪' * 1200}',
      );
      await h.run(extended);
      expect(h.excerpts, hasLength(4));
      expect(h.excerpts.last.length, 1200);
      expect(h.excerpts.last, isNot(contains('雪')));
    },
  );

  test('provider, story and target model isolate cached summaries', () async {
    final h = _Harness();
    final doc = _story('岸' * 6300);
    await h.run(doc);
    await h.run(doc.copyWith(id: 'another-book'));
    await h.run(doc, profile: _profile.copyWith(model: 'writer2'));
    await h.run(
      doc,
      profile: _profile.copyWith(baseUrl: 'https://second.invalid'),
    );
    await h.run(doc, profile: _profile.copyWith(id: 'other'));
    await h.run(
      doc,
      config: const StoryGenerationConfig(model: NaiTextModel.erato),
      limit: 2048,
    );
    expect(h.excerpts, hasLength(6));
    await h.run(doc);
    expect(h.excerpts, hasLength(6));
    h.compressor.clear();
    await h.run(doc);
    expect(h.excerpts, hasLength(7));
  });

  test(
    'long manuscripts and concurrent calls stay serialized and bounded',
    () async {
      final h = _Harness();
      final doc = _story(
        '开篇${'风' * 44000}中段${'雨' * 46900}最近旧事${'云' * 4000}$_near',
      );
      final pending = Completer<String>();
      final sent = Completer<void>();
      h.respond = (i) async {
        if (i != 1) return '摘录$i';
        sent.complete();
        return pending.future;
      };
      final first = h.run(doc);
      await sent.future;
      final second = h.run(doc);
      pending.complete('摘录1');
      final results = await Future.wait([first, second]);
      expect(h.peak, 1);
      expect(h.starts, 1);
      expect(h.excerpts, hasLength(3));
      expect(h.excerpts.first, startsWith('开篇'));
      expect(h.excerpts.join(), isNot(contains('中段')));
      expect(h.excerpts.last, contains('最近旧事'));
      for (final excerpt in h.excerpts) {
        expect(excerpt.length, lessThanOrEqualTo(12000));
        expect(excerpt, isNot(contains(_near)));
      }
      for (final value in results) {
        expect(value.continuity!.previous.single.summary, '摘录1\n…\n摘录2\n摘录3');
      }
    },
  );

  test(
    'cancellation and cache reset discard late answers and stop queued calls',
    () async {
      final h = _Harness();
      final doc = _story('岸' * 17000);
      expect(await h.run(doc, cancelled: () => true), same(doc));
      expect(h.starts, 0);
      var cancelled = false;
      h.respond = (i) async {
        cancelled = true;
        return '取消后的旧摘要';
      };
      expect(await h.run(doc, cancelled: () => cancelled), same(doc));
      expect(h.excerpts, hasLength(1));
      final sent = Completer<void>();
      final pending = Completer<String>();
      h.respond = (i) async {
        sent.complete();
        return pending.future;
      };
      final first = h.run(doc);
      await sent.future;
      final second = h.run(doc);
      h.compressor.clear();
      pending.complete('清空前的旧摘要');
      expect(await first, same(doc));
      expect(await second, same(doc));
      expect(h.excerpts, hasLength(2));
      h.respond = null;
      final retry = await h.run(doc);
      expect(h.excerpts, hasLength(4));
      expect(retry.continuity!.previous.single.summary, '剧情摘录3。\n剧情摘录4。');
      expect(h.failures, 0);
    },
  );

  test(
    'failed provider and empty reply fall back without caching an error',
    () async {
      final h = _Harness();
      final doc = _story('岸' * 17000);
      h.respond = (i) async {
        if (i == 1) return '第一段摘要';
        throw http.ClientException('offline');
      };
      expect(await h.run(doc), same(doc));
      expect(h.failures, 1);
      h.respond = (_) async => ' ';
      expect(await h.run(doc), same(doc));
      expect(h.failures, 2);
      h.respond = null;
      final retry = await h.run(doc);
      expect(h.starts, 3);
      expect(h.excerpts, hasLength(4));
      expect(retry.continuity!.previous.single.summary, '第一段摘要\n剧情摘录4。');
      expect(doc.continuity, isNull);
    },
  );

  test(
    'clipped current chapter recap preserves triggered lorebook keywords',
    () async {
      final h = _Harness();
      final doc = StoryDocument(
        id: 'tower',
        title: '白潮',
        lorebook: const [
          LorebookEntry(
            id: 'lin',
            name: '林岚',
            keys: ['林岚'],
            content: '灯塔守夜人',
            enabled: true,
          ),
        ],
        book: StoryBook(
          chapters: [
            StoryChapter(
              id: 'now',
              title: '归航',
              text: '林岚站在港口。${'潮水缓慢退去。' * 500}远方传来钟声。',
            ),
          ],
        ),
        updatedAtMs: 200,
      );
      h.respond = (_) async => '守夜人留在港口等待退潮。';
      final result = await h.run(
        doc,
        config: const StoryGenerationConfig(
          optionsByModel: {
            NaiTextModel.kayra: StoryModelOptions(
              contextTokens: 2048,
              scanChars: 10000,
            ),
          },
        ),
      );
      final recap = result.continuity!.previous.single.summary;
      expect(recap, startsWith('林岚\n'));
      expect(recap, contains('守夜人留在港口等待退潮。'));
    },
  );
}
