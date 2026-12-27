import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/novelai_speech_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_advanced_settings.dart';
import 'package:novel_ai_desktop/features/story/story_speech_dialog.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

class _Local extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Local());
  @override
  String get novelAiToken => 'mock';
}

const _desktop = TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.windows,
});
const _config = StoryGenerationConfig(
  speechVersion: 'v1',
  speechSeed: 'test voice',
  optionsByModel: {
    NaiTextModel.kayra: StoryModelOptions(
      contextTokens: 2048,
      rules: [
        StoryTokenRule(
          ids: [13, 24],
          bias: 1.5,
          ensureCompletion: true,
          generateOnce: true,
          label: 'local label',
        ),
        StoryTokenRule(ids: [101, 102]),
        StoryTokenRule(ids: [103], enabled: false),
      ],
    ),
    NaiTextModel.xialong: StoryModelOptions(
      contextTokens: 1024,
      systemPrompt: 'Follow the story.',
      rules: [
        StoryTokenRule(ids: [121], bias: -1.25),
      ],
    ),
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'retired Clio migrates to Kayra and options stay with their tokenizer',
    () {
      expect(NaiTextModel.values.map((m) => m.id), isNot(contains('clio-v1')));
      expect(
        StoryGenerationConfig.fromJson({'model': 'clio-v1'}).model,
        NaiTextModel.kayra,
      );
      final restored = StoryGenerationConfig.fromJson(
        jsonDecode(jsonEncode(_config.toJson())),
      );
      expect(restored.toJson(), _config.toJson());
      expect(
        restored.copyWith(model: NaiTextModel.erato).modelOptions.rules,
        isEmpty,
      );
      expect(StoryTokenRule.parseIds('[ 13, 24 ]'), [13, 24]);
      expect(StoryTokenRule.parseIds('[13, -1]'), isNull);
      expect(
        StoryTokenRule.read({
          'ids': [1],
          'bias': null,
        }, NaiTextModel.xialong),
        isNull,
      );
      expect(
        StoryTokenRule.read({
          'ids': [1, 2],
          'bias': 0.5,
        }, NaiTextModel.glm46),
        isNull,
      );
      expect(
        StoryTokenRule.read({
          'ids': [1],
          'bias': 'bad',
        }, NaiTextModel.kayra),
        isNull,
      );
    },
  );

  test('native bias and ban sequences use the official parameters only', () {
    final service = NovelAiTextService();
    final native = service.buildNativePayload(input: 'story', config: _config);
    final params = native['parameters'] as Map;
    expect(params['logit_bias_exp'], [
      {
        'sequence': [13, 24],
        'bias': 1.5,
        'ensure_sequence_finish': true,
        'generate_once': true,
      },
    ]);
    expect(params['bad_words_ids'], [
      [101, 102],
    ]);
    expect(jsonEncode(native), isNot(contains('local label')));
    final other = service.buildNativePayload(
      input: 'story',
      config: _config.copyWith(model: NaiTextModel.erato),
    );
    expect(other['parameters'], isNot(contains('bad_words_ids')));
    expect(other['parameters'], isNot(contains('logit_bias_exp')));
  });

  test(
    'Xialong uses completions, instruction syntax and single-token bias',
    () async {
      final config = _config.copyWith(model: NaiTextModel.xialong, topK: 15);
      const doc = StoryDocument(
        id: 's',
        title: 'T',
        adventureMode: true,
        content: '> Look up\nStars glitter.',
        memory: 'Memory',
      );
      final context = StoryContextBuilder.forGeneration(
        doc,
        config,
        guidance: 'Open the door',
      );
      expect(context.promptText, contains('Follow the story.'));
      expect(context.promptText, contains('{ Look up }'));
      expect(context.promptText, endsWith('{ Open the door }\n'));
      expect(context.promptText, isNot(contains('> Open')));
      final service = NovelAiTextService(
        client: MockClient((request) async {
          expect(request.method, 'POST');
          final body = jsonDecode(utf8.decode(request.bodyBytes));
          expect(body['model'], 'xialong-v1');
          if (request.url.path.endsWith('token-count')) {
            expect(request.url.path, '/oa/v1/internal/token-count');
            expect(body['prompt'], '星光');
            return http.Response('{"length":1,"encoded":[121]}', 200);
          }
          expect(request.url.path, '/oa/v1/completions');
          expect(body['prompt'], context.promptText);
          expect(body['logit_bias'], {'121': -1.25});
          expect(body['top_k'], 15);
          expect(body, isNot(contains('bad_words_ids')));
          return http.Response(
            'data: {"choices":[{"text":"Welcome."}]}\n\ndata: [DONE]\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      expect(
        await service.encodeText(
          token: 'mock',
          model: NaiTextModel.xialong,
          text: '星光',
        ),
        [121],
      );
      expect(
        await service
            .generateStream(
              token: 'mock',
              input: context.promptText,
              config: config,
            )
            .join(),
        'Welcome.',
      );
    },
  );

  test('context keeps recent prose within plan and output budget, and guards Unicode', () {
    final doc = StoryDocument(
      id: 's',
      title: 'T',
      content: '${'😀。' * 1700}latest',
      memory: 'memory' * 3000,
      authorsNote: 'tone',
      lorebook: const [
        LorebookEntry(
          id: 'l',
          name: 'N',
          keys: ['latest'],
          content: 'active lore',
        ),
      ],
    );
    final context = StoryContextBuilder.forGeneration(
      doc,
      _config,
      subscriptionLimit: 1024,
    );
    expect(
      context.estimatedTokens,
      lessThanOrEqualTo(1024 - _config.maxLength),
    );
    expect(context.trimmedPrefix, isTrue);
    expect(context.promptText, endsWith('latest'));
    expect(context.promptText, contains('tone'));
    expect(utf8.decode(utf8.encode(context.promptText)), context.promptText);
    final limited = _config.copyWith(
      optionsByModel: const {
        NaiTextModel.kayra: StoryModelOptions(noteDepth: 0, scanChars: 500),
      },
    );
    final recent = StoryContextBuilder.forGeneration(
      doc.copyWith(memory: '', content: 'latest${'x' * 600}'),
      limited,
    );
    expect(recent.promptText, endsWith('\ntone'));
    expect(recent.triggeredLorebook, isEmpty);
  });

  test(
    'TTS uses JSON POST, protects input in errors and rejects wrong audio',
    () async {
      final source = '${'x' * 999}😀\nsecond';
      final parts = NovelAiSpeechService.parts(source);
      expect(parts.join(), source);
      expect(
        parts.every(
          (x) => x.length <= 1000 && utf8.decode(utf8.encode(x)) == x,
        ),
        isTrue,
      );
      var code = 402;
      final service = NovelAiSpeechService(
        client: MockClient((request) async {
          expect(
            request.url.toString(),
            'https://text.novelai.net/ai/generate-voice',
          );
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], 'Bearer mock');
          expect(jsonDecode(utf8.decode(request.bodyBytes)), {
            'text': '语音测试',
            'seed': 'Kayra',
            'voice': -1,
            'version': 'v2',
            'opus': false,
          });
          return http.Response(
            'private server body',
            code,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(service.close);
      Future<Uint8List> run() => service.synthesize(
        token: 'mock',
        text: '语音测试',
        seed: 'Kayra',
        version: 'v2',
        zh: false,
      );
      await expectLater(
        run(),
        throwsA(
          isA<NovelAiTextException>()
              .having((e) => e.statusCode, 'code', 402)
              .having(
                (e) => e.message,
                'private text',
                isNot(contains('private')),
              ),
        ),
      );
      code = 200;
      await expectLater(run(), throwsA(isA<NovelAiTextException>()));
    },
  );

  testWidgets('model settings add a rule on compact screens', (tester) async {
    final c = _Controller();
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(360, 710);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showDialog<void>(
                context: ctx,
                builder: (_) => StoryAdvancedSettings(controller: c),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('open');
    await tap('添加词元规则');
    await tester.enterText(find.byType(TextField).at(1), '[34, 56]');
    await tap('确定');
    await tap('保存');
    expect(c.storyConfig.modelOptions.rules.single.ids, [34, 56]);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('desktop MP3 playback, stop and replay stay in memory', (
    tester,
  ) async {
    final c = _Controller();
    addTearDown(c.dispose);
    final zh = DesktopPlatform.isWindows;
    if (!zh) c.setLanguage(AppLanguage.en);
    final commands = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = NovelAiSpeechService.channel;
    messenger.setMockMethodCallHandler(channel, (call) async {
      commands.add(call.method);
      if (call.method == 'play') expect(call.arguments, isA<Uint8List>());
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    int requests = 0;
    final service = NovelAiSpeechService(
      client: MockClient((req) async {
        requests++;
        return http.Response.bytes(
          [73, 68, 51, 4, 0],
          200,
          headers: {'content-type': 'audio/mpeg'},
        );
      }),
    );
    addTearDown(service.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.porcelain),
        home: Scaffold(
          body: StorySpeechDialog(
            controller: c,
            source: 'Read this',
            service: service,
          ),
        ),
      ),
    );
    expect(requests, 0);
    await tester.tap(find.text(zh ? '生成语音' : 'Generate speech'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(commands, containsAllInOrder(['play', 'isPlaying']));
    await tester.tap(find.text(zh ? '停止' : 'Stop'));
    await tester.pump();
    await tester.tap(find.text(zh ? '重播' : 'Replay'));
    await tester.pump();
    expect(commands, containsAllInOrder(['play', 'stop', 'play']));
    expect(requests, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 400));
    expect(commands.last, 'stop');
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('compact editor sends only the selection to the speech dialog', (
    tester,
  ) async {
    final c = _Controller()..setStudioMode(StudioWorkspaceMode.story);
    addTearDown(c.dispose);
    c.updateActiveStory(
      c.activeStory.copyWith(content: 'first\nline two\nlast'),
    );
    tester.view.physicalSize = const Size(888, 598);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(body: StoryStudioPage(controller: c)),
      ),
    );
    await tester.pumpAndSettle();
    final field = tester
        .widgetList<TextField>(find.byType(TextField))
        .firstWhere((v) => v.controller?.text == c.activeStory.content);
    field.controller!.selection = const TextSelection(
      baseOffset: 6,
      extentOffset: 14,
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
    await tester.pumpAndSettle();
    final speak = find.text('语音朗读');
    await tester.ensureVisible(speak);
    await tester.pumpAndSettle();
    await tester.tap(speak);
    await tester.pumpAndSettle();
    final excerpt = find
        .descendant(
          of: find.byType(StorySpeechDialog),
          matching: find.byType(TextField),
        )
        .first;
    expect(tester.widget<TextField>(excerpt).controller!.text, 'line two');
    await tester.enterText(excerpt, 'edited sample');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(c.activeStory.content, 'first\nline two\nlast');
    expect(tester.takeException(), isNull);
  }, variant: _desktop);
}
