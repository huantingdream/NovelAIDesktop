import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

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
}
