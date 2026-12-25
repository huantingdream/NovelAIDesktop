import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/features/story/story_markdown_view.dart';

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

void main() {
  test('StoryContextBuilder assembles Memory, triggered Lorebook, Author Note and guidance', () {
    const doc = StoryDocument(
      id: 's1',
      title: 'Test',
      memory: '[MEM: Fantasy World]',
      authorsNote: '[NOTE: Vivid prose]',
      content: 'Line 1\nLine 2\nLine 3\nLine 4\nIris held the silver watch.',
      lorebook: [
        LorebookEntry(
          id: 'l1',
          name: 'Iris',
          keys: ['iris'],
          content: 'Iris is an astrologer.',
        ),
        LorebookEntry(
          id: 'l2',
          name: 'Dragon',
          keys: ['dragon'],
          content: 'Dragons live in volcanoes.',
        ),
      ],
    );

    final assembled = StoryContextBuilder.assemble(
      doc,
      guidance: 'Iris opens the watch',
    );
    expect(assembled.triggeredLorebook.map((e) => e.id), ['l1']);
    expect(assembled.promptText, startsWith('[MEM: Fantasy World]\n'));
    expect(assembled.promptText, contains('Iris is an astrologer.'));
    expect(assembled.promptText, isNot(contains('Dragons live')));
    expect(assembled.promptText, contains('[NOTE: Vivid prose]'));
    expect(assembled.promptText, endsWith('\n{ Iris opens the watch }\n'));
    expect(assembled.estimatedTokens, greaterThan(10));
  });

  test('NovelAiTextService streams native SSE and GLM-4.6 OpenAI SSE and flags 402 subscription errors', () async {
    final nativeService = NovelAiTextService(
      client: MockClient.streaming((req, bodyStream) async {
        expect(
          req.url.toString(),
          'https://text.novelai.net/ai/generate-stream',
        );
        final body = jsonDecode(
          await bodyStream.bytesToString(),
        ) as Map<String, dynamic>;
        expect(body['model'], 'kayra-v1');
        expect(body['parameters']['use_string'], isTrue);
        const sse =
            'data: {"output":"她轻轻"}\n\n'
            'data: {"output":"推开了门。"}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );

    final chunks = await nativeService
        .generateStream(
          token: 'pst-test',
          input: '雨夜酒馆。',
          config: const StoryGenerationConfig(model: NaiTextModel.kayra),
        )
        .toList();
    expect(chunks.join(), '她轻轻推开了门。');

    final glmService = NovelAiTextService(
      client: MockClient.streaming((req, bodyStream) async {
        expect(
          req.url.toString(),
          'https://text.novelai.net/oa/v1/completions',
        );
        final body = jsonDecode(
          await bodyStream.bytesToString(),
        ) as Map<String, dynamic>;
        expect(body['model'], 'glm-4-6');
        expect(body['stream'], isTrue);
        const sse =
            'data: {"choices":[{"text":"星光落满"}]}\n\n'
            'data: {"choices":[{"text":"窗台。"}]}\n\n'
            'data: [DONE]\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );

    final glmChunks = await glmService
        .generateStream(
          token: 'pst-test',
          input: '雨夜酒馆。',
          config: const StoryGenerationConfig(model: NaiTextModel.glm46),
        )
        .toList();
    expect(glmChunks.join(), '星光落满窗台。');

    final paywallService = NovelAiTextService(
      client: MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          Stream.value(utf8.encode('{"message":"Opus required"}')),
          402,
        ),
      ),
    );
    await expectLater(
      paywallService
          .generateStream(
            token: 'pst-test',
            input: 'hello',
            config: const StoryGenerationConfig(model: NaiTextModel.erato),
          )
          .toList(),
      throwsA(
        isA<NovelAiTextException>().having(
          (e) => e.needsSubscription,
          'needsSubscription',
          isTrue,
        ),
      ),
    );
  });

  testWidgets(
    'Story Studio toggles from top bar, continues via stream, undoes, and bridges to Image Studio',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeText = NovelAiTextService(
        client: MockClient.streaming((req, _) async {
          const sse = 'data: {"output":"\\n\\n怀表突然发出一声轻响。"}\n\n';
          return http.StreamedResponse(
            Stream.value(utf8.encode(sse)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );

      final controller = AppController(
        storage: _MemoryStorage(),
        textService: fakeText,
      );
      addTearDown(controller.dispose);
      controller.updateStoryConfig(
        controller.storyConfig.copyWith(model: NaiTextModel.kayra),
      );

      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));

      // Switch Studio from Image -> Story
      await tester.tap(find.text('写文'));
      await tester.pumpAndSettle();
      expect(controller.studioMode, StudioWorkspaceMode.story);
      expect(find.text('故事书架'), findsWidgets);
      expect(find.text('NovelAI 写文新手 3 步上手'), findsOneWidget);

      // Switch to Markdown Read mode & Split mode cleanly
      await tester.tap(find.text('阅读'));
      await tester.pumpAndSettle();
      expect(controller.storyConfig.viewMode, StoryViewMode.preview);
      expect(find.byType(StoryMarkdownView), findsOneWidget);

      await tester.tap(find.text('双栏'));
      await tester.pumpAndSettle();
      expect(controller.storyConfig.viewMode, StoryViewMode.split);
      expect(find.byType(StoryMarkdownView), findsOneWidget);

      // Open Aa Typography settings and switch to Book Serif
      await tester.tap(find.text('Aa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('书卷宋体（阅读感）'));
      await tester.pumpAndSettle();
      expect(controller.storyConfig.fontPreset, StoryFontPreset.bookSerif);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // Verify starter story and Lorebook tab shows active triggers
      await tester.tap(find.text('设定集 (2)'));
      await tester.pumpAndSettle();
      expect(find.text('艾莉丝（银发少女）'), findsOneWidget);
      expect(find.text('已触发'), findsWidgets);

      // Bridge current scene directly to Image Studio AI Converter
      await tester.tap(find.text('为本段配图'));
      await tester.pumpAndSettle();
      expect(controller.studioMode, StudioWorkspaceMode.image);
      expect(controller.libraryTabIndex, 1);
    },
  );

  test('Gemini thinking parts, Claude thinking_delta, split <think> tags, and repeated tail lines are stripped cleanly', () async {
    // 1. Gemini thought: true filtering
    const geminiThought =
        '{"candidates":[{"content":{"parts":[{"text":"用户希望我续写...","thought":true},{"text":"她轻轻笑了一声。"}]}}]}';
    expect(NovelAiTextService.extractGeminiChunk(geminiThought), '她轻轻笑了一声。');

    // 2. Claude thinking_delta filtering
    const claudeThinking =
        '{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"planning..."}}';
    const claudeText =
        '{"type":"content_block_delta","delta":{"type":"text_delta","text":"微风拂过栏杆。"}}';
    expect(NovelAiTextService.extractClaudeChunk(claudeThinking), isEmpty);
    expect(NovelAiTextService.extractClaudeChunk(claudeText), '微风拂过栏杆。');

    // 3. Streaming sanitizer strips split <think>...</think> and repeated tail sentence
    final sanitizer = StoryStreamSanitizer(
      existingStory: '林夏回过头。\n我看着她，心脏像是被晚风轻轻撞了一下。',
    );
    final out = StringBuffer();
    for (final chunk in [
      '<th',
      'ink>构思续写内容：1. 人物动态</thi',
      'nk>\n我看着她，心脏像是被晚风轻轻撞了一下。\n',
      '「发什么呆呢？」她晃了晃汽水罐。',
    ]) {
      out.write(sanitizer.addChunk(chunk));
    }
    out.write(sanitizer.finish());
    expect(sanitizer.sawThinking, isTrue);
    expect(out.toString(), isNot(contains('构思续写内容')));
    expect(out.toString(), isNot(contains('心脏像是被晚风轻轻撞了一下')));
    expect(out.toString().trim(), '「发什么呆呢？」她晃了晃汽水罐。');

    // 4. Custom AI streaming via Gemini SSE
    final customGemini = NovelAiTextService(
      client: MockClient.streaming((req, _) async {
        expect(req.url.toString(), contains('streamGenerateContent?alt=sse'));
        const sse =
            'data: {"candidates":[{"content":{"parts":[{"text":"内部构思","thought":true}]}}]}\n\n'
            'data: {"candidates":[{"content":{"parts":[{"text":"橘子汽水"}]}}]}\n\n'
            'data: {"candidates":[{"content":{"parts":[{"text":"冒出细密气泡。"}]}}]}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );
    const profile = AiProfile(
      id: 'g1',
      name: 'Gemini',
      protocol: AiProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      apiKey: 'test-key',
      model: 'gemini-2.5-pro',
    );
    const doc = StoryDocument(id: 's1', title: 'Test', content: '天台晚霞。');
    final chunks = await customGemini
        .generateWithCustomAiStream(
          profile: profile,
          doc: doc,
          context: StoryContextBuilder.assemble(doc),
          config: const StoryGenerationConfig(),
        )
        .toList();
    expect(chunks.join(), '橘子汽水冒出细密气泡。');
  });

  test('Story Markdown parser & Opus billing distinguish V5 recharging quota vs V4.5 unlimited free', () {
    final blocks = parseStoryMarkdownBlocks(
      '## 第一章\n\n普通**强调**与*心理*。\n\n> 推开橡木大门\n\n---\n\n- 线索一\n\n```\ncode\n```',
    );
    expect(blocks.map((b) => b.kind).toList(), [
      StoryMdBlockKind.heading,
      StoryMdBlockKind.paragraph,
      StoryMdBlockKind.blockquote,
      StoryMdBlockKind.divider,
      StoryMdBlockKind.listItem,
      StoryMdBlockKind.codeBlock,
    ]);

    final v5Est = NovelAiImageService.estimateBilling(
      const GenerationConfig(model: NaiModel.v5Full),
      isOpus: true,
    );
    expect(v5Est.kind, GenerationBillingKind.opusQuotaFree);
    expect(v5Est.zhBadge, 'V5 免费额度');

    final v45Est = NovelAiImageService.estimateBilling(
      const GenerationConfig(model: NaiModel.v45Full),
      isOpus: true,
    );
    expect(v45Est.kind, GenerationBillingKind.opusUnlimitedFree);
    expect(v45Est.zhBadge, 'Opus 无限免费');

    final bigV45Est = NovelAiImageService.estimateBilling(
      const GenerationConfig(
        model: NaiModel.v45Full,
        width: 1024,
        height: 1536,
      ),
      isOpus: true,
    );
    expect(bigV45Est.kind, GenerationBillingKind.paidAnlas);
    expect(bigV45Est.anlasCost, greaterThan(0));
    expect(bigV45Est.zhNote, contains('分辨率超 1024²'));

    // Dual batch mode: Opus + V4.5 uses free client queue; V5 & non-Opus auto-use native batch
    final opusV45Batch = NovelAiImageService.estimateBilling(
      const GenerationConfig(model: NaiModel.v45Full, nSamples: 4),
      isOpus: true,
    );
    expect(opusV45Batch.usesClientQueueBatch, isTrue);
    expect(opusV45Batch.anlasCost, 0);
    expect(opusV45Batch.zhBadge, 'Opus 免费连出 ×4');

    final opusV5Batch = NovelAiImageService.estimateBilling(
      const GenerationConfig(model: NaiModel.v5Full, nSamples: 4),
      isOpus: true,
    );
    expect(opusV5Batch.usesClientQueueBatch, isFalse);
    expect(opusV5Batch.anlasCost, greaterThan(0));
    expect(opusV5Batch.zhBadge, contains('原生批量'));

    final nonOpusV45Batch = NovelAiImageService.estimateBilling(
      const GenerationConfig(model: NaiModel.v45Full, nSamples: 4),
      isOpus: false,
    );
    expect(nonOpusV45Batch.usesClientQueueBatch, isFalse);
    expect(nonOpusV45Batch.anlasCost, greaterThan(0));

    final opusV45ExplicitNative = NovelAiImageService.estimateBilling(
      const GenerationConfig(
        model: NaiModel.v45Full,
        nSamples: 4,
        batchMode: BatchGenerationMode.native,
      ),
      isOpus: true,
    );
    expect(opusV45ExplicitNative.usesClientQueueBatch, isFalse);

    // V5 Medium Effort locks 14 steps + Euler Ancestral + medium model id
    const v5Med = GenerationConfig(
      model: NaiModel.v5Full,
      v5Effort: V5Effort.medium,
      steps: 28,
      sampler: NaiSampler.dpmpp2m,
    );
    expect(v5Med.resolvedApiModelId, 'nai-diffusion-5-full-medium');
    expect(v5Med.effectiveSteps, 14);
    expect(v5Med.effectiveSampler, NaiSampler.eulerAncestral);
    final v5MedEst = NovelAiImageService.estimateBilling(v5Med, isOpus: true);
    expect(v5MedEst.zhBadge, 'V5 Medium 额度');

    // GLM-4.6 continuation prefill & leaked Chinese CoT meta-analysis guard
    const storyDoc = StoryDocument(
      id: 's-glm',
      title: '天台约定',
      memory: '[ 题材: 校园日常 ]',
      content: '我看着她，心脏像是被晚风轻轻撞了一下。',
    );
    final glmPrompt = StoryContextBuilder.formatGlm46ContinuationPrompt(
      storyDoc,
      StoryContextBuilder.assemble(storyDoc),
    );
    expect(glmPrompt, contains('<|assistant|>\n<think></think>\n'));
    expect(glmPrompt, endsWith('我看着她，心脏像是被晚风轻轻撞了一下。'));

    final metaSanitizer = StoryStreamSanitizer(existingStory: storyDoc.content);
    final cleanProse =
        metaSanitizer.addChunk(
          '她笑着把汽水递过来。\n---\n用户希望我续写这个场景。**需要延续的关键元素：** 1. 人物动态',
        ) +
        metaSanitizer.finish();
    expect(cleanProse.trim(), '她笑着把汽水递过来。');
    expect(cleanProse, isNot(contains('用户希望我续写')));
  });
}
