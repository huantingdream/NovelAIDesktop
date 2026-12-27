import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

class _Memory extends StorageService {
  @override
  Future<AppPersistedState> load() => throw StateError('No disk access');

  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Auth extends NovelAiAuthService {
  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async => const AccountSubscription(
    tier: SubscriptionTier.opus,
    active: true,
    fixedAnlas: 0,
    purchasedAnlas: 0,
  );
}

class _Text extends NovelAiTextService {
  final prompts = <String>[];
  final lengths = <int>[];
  final counts = <String>[];
  final excerpts = <String>[];
  int? measured;
  bool failCounter = false;
  bool failRecap = false;
  Completer<String>? pending;

  @override
  Future<List<int>> encodeText({
    required String token,
    required NaiTextModel model,
    required String text,
  }) async {
    counts.add(text);
    if (failCounter) throw const FormatException('Mock tokenizer missing');
    return List.filled(counts.length == 1 ? measured ?? 100 : 100, 0);
  }

  @override
  Future<String> summarizeChapter({
    required AiProfile profile,
    required String text,
  }) async {
    excerpts.add(text);
    if (failRecap) {
      throw StateError('Do not display or store provider error details');
    }
    if (pending != null) return pending!.future;
    return '当年她在灯塔里发现了小船。';
  }

  @override
  Stream<String> generateStream({
    required String token,
    required String input,
    required StoryGenerationConfig config,
  }) async* {
    prompts.add(input);
    lengths.add(config.maxLength);
    yield '雾散了。';
  }

  @override
  Stream<String> generateWithCustomAiStream({
    required AiProfile profile,
    required StoryDocument doc,
    required AssembledStoryContext context,
    required StoryGenerationConfig config,
    String guidance = '',
  }) async* {
    prompts.add(context.promptText);
    yield '海浪拍打着礁石。';
  }
}

const _profile = AiProfile(
  id: 'local',
  name: '摘要',
  protocol: AiProtocol.openai,
  baseUrl: 'https://mock.invalid/v1',
  model: 'test',
);
const _model = StoryGenerationConfig(
  model: NaiTextModel.xialong,
  optionsByModel: {
    NaiTextModel.xialong: StoryModelOptions(contextTokens: 2048),
  },
);
const _end = '灯塔的门缓缓开启。';
const _summary = '当年她在灯塔里发现了小船。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Text service;
  late AppController app;

  setUp(() async {
    service = _Text();
    app = AppController(
      storage: _Memory(),
      authService: _Auth(),
      textService: service,
    );
    addTearDown(app.dispose);
    await app.loginWithToken('fixture');
    app.updateStoryConfig(_model);
    app.upsertAiProfile(_profile);
  });

  test('Short stories and configuration changes send nothing to the summarizer or tokenizer', () async {
    app.importStoryText(title: '风', content: _end);
    app.storyRequestConfig(app.storyForModel(app.activeStory));
    await app.continueStory();
    expect(service.counts, isEmpty);
    expect(service.excerpts, isEmpty);
    expect(service.prompts.single, contains(_end));
    app.updateStoryConfig(
      const StoryGenerationConfig(model: NaiTextModel.kayra, maxLength: 400),
    );
    await app.continueStory();
    expect(service.lengths.last, 250);
    expect(app.storyConfig.maxLength, 400);
  });

  test('A real count above a manual limit triggers a recap even when the local preview fits', () async {
    final story = '这是开篇。${'海面起伏。' * 405}$_end';
    app.importStoryText(title: '风', content: story);
    final preview = StoryContextBuilder.forGeneration(app.activeStory, _model);
    expect(preview.trimmedPrefix, isFalse);
    expect(service.counts, isEmpty);
    expect(service.excerpts, isEmpty);
    service.measured = 2750;
    await app.continueStory();
    expect(service.counts, hasLength(2));
    expect(service.excerpts.single, startsWith('这是开篇。'));
    expect(service.excerpts.single, isNot(contains(_end)));
    expect(service.prompts.single, contains(_summary));
    expect(service.prompts.single, endsWith(_end));
    expect(service.prompts.single.length, lessThan(preview.promptText.length));
    expect(app.activeStoryText, '$story雾散了。');
    expect(app.storyEvents, hasLength(1));
    expect(app.storyGenerationNote, isNull);
  });

  for (final backend in StoryEngineBackend.values) {
    test(
      '$backend recaps are temporary, cached, and kept out of Undo',
      () async {
        app.updateStoryConfig(_model.copyWith(backend: backend));
        final story = '平静的海面。' * 4400 + _end;
        app.importStoryText(title: '风', content: story);
        await app.continueStory();
        expect(service.excerpts, isNotEmpty);
        final calls = service.excerpts.length;
        expect(service.prompts.single, contains(_summary));
        expect(service.prompts.single, contains(_end));
        expect(app.activeStoryText, startsWith(story));
        expect(app.activeStory.toJson().toString(), isNot(contains(_summary)));
        app.undoLastStoryContinuation();
        expect(app.activeStoryText, story);
        await app.continueStory();
        expect(service.excerpts, hasLength(calls));
        expect(service.prompts.last, contains(_summary));
        if (backend == StoryEngineBackend.customAi) {
          expect(service.counts, isEmpty);
        }
      },
    );
  }

  test('Disabling summaries persists and keeps old text local even if the counter fails', () async {
    final disabled = StoryGenerationConfig.fromJson(
      _model.copyWith(compressContext: false).toJson(),
    );
    expect(disabled.compressContext, isFalse);
    app.updateStoryConfig(disabled);
    service.failCounter = true;
    app.importStoryText(title: '风', content: '海水。' * 2200 + _end);
    await app.continueStory();
    expect(service.counts, hasLength(1));
    expect(service.excerpts, isEmpty);
    expect(service.prompts.single, endsWith(_end));
    expect(app.storyGenerationNote, isNull);
  });

  test('A failed external summary falls back locally without revealing the provider response', () async {
    app.importStoryText(title: '风', content: '海水。' * 2200 + _end);
    service.failRecap = true;
    await app.continueStory();
    expect(service.prompts.single, endsWith(_end));
    expect(app.storyError, isNull);
    expect(app.storyGenerationNote, isNotNull);
    expect(app.storyGenerationNote, isNot(contains('provider error')));
    expect(app.activeStoryText, endsWith('雾散了。'));
  });

  test(
    'A tokenizer correction cannot send only the role template after a script',
    () async {
      app.updateStoryConfig(
        _model.copyWith(
          optionsByModel: {
            NaiTextModel.xialong: StoryModelOptions(
              contextTokens: 2048,
              systemPrompt: '风' * 700,
            ),
          },
        ),
      );
      final story = '🌊' * 3000 + _end;
      app.importStoryText(title: '海', content: story);
      const script = StoryScript(
        id: 'guard',
        name: 'Guard',
        enabled: true,
        source: """
        api.v1.hooks.register('onBeforeContextBuild', p => ({
          storyText: p.storyText
        }));
      """,
      );
      app.saveStoryScript(script);
      app.saveStoryScript(script); // Enable after import.
      service.measured = 8500;
      await app.continueStory();
      expect(service.counts.single, endsWith(_end));
      expect(service.excerpts, isEmpty);
      expect(service.prompts, isEmpty);
      expect(app.storyError, contains('没有可发送的上下文'));
      expect(app.activeStoryText, story);
      expect(app.storyEvents, isEmpty);
      expect(app.canUndoStory, isFalse);

      service.counts.clear();
      service.measured = 2700;
      await app.continueStory();
      expect(app.storyError, isNull);
      expect(service.prompts.single, startsWith('[gMASK]<sop><|system|>'));
      expect(service.prompts.single, endsWith(_end));
      expect(
        service.prompts.single.length,
        lessThan(service.counts.single.length),
      );
    },
  );

  test('Context scripts never expose the original text to an external summarizer or tokenizer', () async {
    app.importStoryText(title: '风', content: '保持私密。' * 1800 + _end);
    const filter = StoryScript(
      id: 'redact',
      name: 'Redact',
      enabled: true,
      source: """
        api.v1.hooks.register('onBeforeContextBuild', () => ({
          storyText: {content: '替换后的故事。'}
        }));
      """,
    );
    app.saveStoryScript(filter);
    app.saveStoryScript(filter); // A newly imported script starts disabled.
    await app.continueStory();
    expect(app.storyError, isNull);
    expect(service.excerpts, isEmpty);
    expect(service.counts, isEmpty);
    expect(service.prompts.single, contains('替换后的故事。'));
    expect(service.prompts.single, isNot(contains('保持私密')));
  });

  for (final edit in ['delete', 'rewrite']) {
    test(
      'A $edit during summarization prevents an obsolete completion',
      () async {
        final original = app.importStoryText(
          title: '风',
          content: '海水。' * 2200 + _end,
        );
        service.pending = Completer<String>();
        final pending = app.continueStory();
        await Future<void>.delayed(Duration.zero);
        expect(service.excerpts, hasLength(1));
        if (edit == 'delete') {
          app.deleteStory(original.id);
        } else {
          app.updateActiveStory(original.copyWith(content: '另一段正文。'));
        }
        service.pending!.complete(_summary);
        await pending;
        expect(service.prompts, isEmpty);
        expect(app.storyEvents, isEmpty);
        expect(app.storyError, isNull);
        if (edit == 'delete') {
          expect(app.stories.map((e) => e.id), isNot(contains(original.id)));
        } else {
          expect(app.activeStoryText, '另一段正文。');
        }
      },
    );
  }

  test('Stopping a pending recap returns immediately and its late result is ignored', () async {
    final original = '海水。' * 2200 + _end;
    app.importStoryText(title: '风', content: original);
    service.pending = Completer<String>();
    final action = app.continueStory();
    await Future<void>.delayed(Duration.zero);
    expect(service.excerpts, hasLength(1));
    expect(app.storyGenerationNote, isNotNull);
    app.stopStoryGeneration();
    await action.timeout(const Duration(seconds: 2));
    expect(app.isGeneratingStory, isFalse);
    expect(app.storyGenerationNote, isNull);
    expect(service.prompts, isEmpty);
    expect(app.activeStoryText, original);
    expect(app.canUndoStory, isFalse);
    expect(app.storyEvents, isEmpty);

    final old = service.pending!;
    service.pending = null;
    await app.continueStory().timeout(const Duration(seconds: 2));
    expect(service.excerpts, hasLength(2));
    old.complete('过期的摘要。');
    await Future<void>.delayed(Duration.zero);
    expect(service.prompts.single, isNot(contains('过期的摘要。')));
    expect(app.storyEvents, hasLength(1));
  });
}
