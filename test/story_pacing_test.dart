import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';

const _base = StoryGenerationConfig(
  chapterTarget: 3000,
  maxLength: 256,
  model: NaiTextModel.xialong,
);

StoryDocument _chapter(
  String text, {
  int? target,
  bool selected = true,
  bool closes = false,
  bool zh = true,
  List<StoryChapter> previous = const [],
}) => StoryDocument(
  id: 'test',
  title: 'Book',
  book: StoryBook(
    chapters: [
      StoryChapter(
        id: 'ch',
        title: 'Chapter',
        text: text,
        targetChars: target,
        closesVolume: closes,
      ),
    ],
  ),
  continuity: (
    previous: previous,
    title: 'Chapter',
    outline: '',
    selected: selected,
    zh: zh,
  ),
);

void main() {
  test(
    'the effective ceiling leaves a final paragraph and resets after the goal',
    () {
      StoryGenerationConfig length(int written) {
        final doc = _chapter('文' * written);
        final adjusted = StoryContextBuilder.forChapter(doc, _base);
        expect(StoryContextBuilder.forChapter(doc, adjusted), same(adjusted));
        return adjusted;
      }

      expect(length(300), same(_base));
      expect(length(2770).maxLength, inInclusiveRange(100, 135));
      expect(length(2950).maxLength, inInclusiveRange(35, 50));
      expect(length(2999).maxLength, 16);
      expect(length(3000), same(_base));
      expect(length(3250), same(_base));
      final small = _base.copyWith(maxLength: 24);
      expect(
        StoryContextBuilder.forChapter(_chapter('文' * 2950), small),
        same(small),
      );
      expect(_base.maxLength, 256);
    },
  );

  test(
    'explicit goals, markdown, English and disabled scopes use editor metrics',
    () {
      final local = _chapter('**${'雪' * 449}** 🌙\n', target: 500);
      final adjusted = StoryContextBuilder.forChapter(local, _base);
      expect(adjusted.maxLength, lessThan(50));
      final prompt = StoryContextBuilder.forGeneration(local, _base);
      expect(prompt.promptText, contains('本章目标 500 字，已写 450 字'));
      expect(prompt.promptText, contains('还差 50 字'));
      final english = _chapter('Sea ' * 150, target: 500, zh: false);
      expect(
        StoryContextBuilder.forChapter(english, _base).maxLength,
        lessThan(adjusted.maxLength),
      );
      for (final doc in [
        _chapter('文' * 2999, target: 0),
        _chapter('文' * 2999, selected: false),
        local.copyWith(adventureMode: true),
        const StoryDocument(id: 'book', title: 'Book'),
      ]) {
        expect(StoryContextBuilder.forChapter(doc, _base), same(_base));
        expect(
          StoryContextBuilder.forGeneration(doc, _base).promptText,
          isNot(contains('本章目标')),
        );
      }
    },
  );

  test(
    'a large chapter does not close while many turns remain, even past 90%',
    () {
      final doc = _chapter('水' * 9300, target: 10000, closes: true);
      final context = StoryContextBuilder.forGeneration(
        doc,
        _base,
        guidance: '继续渡河',
      );
      expect(context.promptText, contains('还差 700 字'));
      expect(context.promptText, contains('现在不要收尾'));
      expect(context.promptText, isNot(contains('阶段性情节')));
      expect(
        context.promptText.indexOf('本章目标'),
        greaterThan(context.promptText.lastIndexOf('水')),
      );
      expect(StoryContextBuilder.forChapter(doc, _base), same(_base));
    },
  );

  for (final model in NaiTextModel.values) {
    test(
      'the $model request uses a near-goal limit, retaining the entire response',
      () async {
        final doc = _chapter('岸' * 2960);
        final initial = _base.copyWith(model: model);
        final config = StoryContextBuilder.forChapter(doc, initial);
        final context = StoryContextBuilder.forGeneration(
          doc,
          config,
          guidance: '出现一艘船',
        );
        final prose = '月亮升起。' * 60;
        final requests = <Map<String, dynamic>>[];
        final client = MockClient((request) async {
          requests.add(
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>,
          );
          return http.Response.bytes(
            utf8.encode(jsonEncode({'output': prose})),
            200,
          );
        });
        addTearDown(client.close);
        final result = await NovelAiTextService(client: client)
            .generateStream(
              token: 'fixture',
              input: context.promptText,
              config: config,
            )
            .join();
        expect(result, prose);
        final payload = requests.single;
        expect(
          payload['max_tokens'] ?? payload['parameters']['max_length'],
          config.maxLength,
        );
        expect(config.maxLength, inInclusiveRange(28, 40));
        final prompt = (payload['prompt'] ?? payload['input']) as String;
        expect(prompt, contains('还差 40 字'));
        expect(prompt, contains('自然停在悬念'));
        expect(prompt, contains('出现一艘船'));
        expect(prompt, context.promptText);
      },
    );
  }

  for (final protocol in AiProtocol.values) {
    test(
      '$protocol limits the final turn without inheriting NovelAI input limits',
      () async {
        final doc = _chapter('雨' * 2970, closes: true);
        final config = _base.copyWith(backend: StoryEngineBackend.customAi);
        final context = StoryContextBuilder.forGeneration(
          doc,
          config,
          guidance: '听见风声',
          subscriptionLimit: 1,
        );
        final requests = <Map<String, dynamic>>[];
        final client = MockClient((request) async {
          requests.add(
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>,
          );
          final json = switch (protocol) {
            AiProtocol.openai => '{"choices":[{"message":{"content":"next"}}]}',
            AiProtocol.claude => '{"content":[{"type":"text","text":"next"}]}',
            AiProtocol.gemini =>
              '{"candidates":[{"content":{"parts":[{"text":"next"}]}}]}',
          };
          return http.Response(
            json,
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        addTearDown(client.close);
        final result = await NovelAiTextService(client: client)
            .generateWithCustomAi(
              profile: AiProfile(
                id: 'fake',
                name: 'Mock',
                protocol: protocol,
                baseUrl: 'https://mock.invalid',
                model: 'test',
              ),
              doc: doc,
              context: context,
              config: config,
              guidance: '听见风声',
            );
        expect(result, 'next');
        final body = requests.single;
        final limit =
            body['max_tokens'] ?? body['generationConfig']['maxOutputTokens'];
        expect(
          limit,
          inInclusiveRange(18, protocol == AiProtocol.gemini ? 550 : 40),
        );
        final text = jsonEncode(body);
        expect('听见风声'.allMatches(text), hasLength(1));
        expect(text, contains('本章目标 3000 字，已写 2970 字'));
        expect(text, contains('只收束本卷的阶段性情节'));
      },
    );
  }

  test('resuming a script-edited prompt preserves the latest guidance and one target', () {
    final doc = _chapter('梦🌊' * 1490, closes: true);
    final built = StoryContextBuilder.forGeneration(
      doc.copyWith(content: '${doc.content}末尾'),
      _base,
      beforeScripts: doc,
      guidance: '留下海螺',
      subscriptionLimit: 760,
    );
    final edited = built.withScriptText('${built.promptText}追加的脚本提示');
    final result = edited.forXialongResume(doc, _base);
    expect(result.promptText, startsWith('[gMASK]<sop><|system|>'));
    expect(
      result.promptText,
      endsWith('/nothink\n<|assistant|>\n<think></think>\n'),
    );
    expect('<|user|>'.allMatches(result.promptText), hasLength(2));
    for (final cue in [
      '末尾',
      '留下海螺',
      '追加的脚本提示',
      '本章目标 3000 字，已写 2980 字',
      '卷末章',
    ]) {
      expect(cue.allMatches(result.promptText), hasLength(1));
    }
    expect(
      result.promptText.indexOf('本章目标'),
      greaterThan(result.promptText.lastIndexOf('<|user|>')),
    );
    final adjusted = StoryContextBuilder.forChapter(doc, _base);
    expect(result.estimatedTokens, lessThanOrEqualTo(760 - adjusted.maxLength));
    expect(result.forXialongResume(doc, adjusted), same(result));
    expect(utf8.decode(utf8.encode(result.promptText)), result.promptText);
  });

  test('trimmed body and previous ending sizes exclude injected notes and skip blank chapters', () {
    final doc = _chapter(
      '澜' * 32000,
      previous: const [
        StoryChapter(id: 'real', title: '月夜', text: '## 月夜\n月落了。🌙\n'),
        StoryChapter(id: 'blank', title: '雾', text: '# 雾\n'),
      ],
    ).copyWith(authorsNote: '作者注');
    for (final backend in StoryEngineBackend.values) {
      final built = StoryContextBuilder.forGeneration(
        doc,
        _base.copyWith(backend: backend),
        subscriptionLimit: 1024,
      );
      expect(built.previousEndingChapterId, 'real');
      expect(built.previousEndingChars, '月落了。🌙'.length);
      expect(built.omittedProseChars, greaterThan(0));
      expect(
        built.omittedProseChars + '澜'.allMatches(built.promptText).length,
        32000,
      );
      expect(built.promptText, contains('作者注'));
    }
  });
}
