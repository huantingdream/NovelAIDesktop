import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/image_tools.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/novelai_speech_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_speech_dialog.dart';

class _Memory extends StorageService {
  @override
  Future<AppPersistedState> load() => throw StateError('No disk access');
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Account extends NovelAiAuthService {
  final balances = <Completer<AccountSubscription>>[];
  final priorities = <Completer<AccountPriority>>[];
  final profiles = <Completer<AccountInformation>>[];

  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) {
    balances.add(Completer());
    return balances.last.future;
  }

  @override
  Future<AccountPriority> fetchPriority(String token) {
    priorities.add(Completer());
    return priorities.last.future;
  }

  @override
  Future<AccountInformation> fetchAccountInformation(String token) {
    profiles.add(Completer());
    return profiles.last.future;
  }

  void complete(int amount) => balances.last.complete(
    AccountSubscription(
      tier: SubscriptionTier.opus,
      active: true,
      fixedAnlas: amount,
      purchasedAnlas: 0,
      checkedAt: DateTime.now(),
      usage: OpusUsage(
        percent: amount,
        purchasedPercent: 0,
        isNegative: false,
        timeUntilNextPercent: 60,
      ),
    ),
  );
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);
const _story = '小船靠岸。';
const _stop =
    'data: {"choices":[{"text":"","finish_reason":"stop"}]}\n\ndata: [DONE]\n\n';
const _chunk = 'data: {"choices":[{"text":"一只猫跳上甲板。"}]}\n\n';
const _config = GenerationConfig(prompt: 'boat');

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppController c;
  late _Account api;
  late MockClient client;
  late Future<http.Response> Function(String) respond;
  final paths = <String>[];

  setUp(() async {
    paths.clear();
    api = _Account();
    respond = (_) async => throw http.ClientException('interrupted');
    client = MockClient((req) {
      paths.add(req.url.path);
      return respond(req.url.path);
    });
    addTearDown(client.close);
    c = AppController(
      storage: _Memory(),
      authService: api,
      imageService: NovelAiImageService(client: client),
      textService: NovelAiTextService(client: client),
    );
    addTearDown(c.dispose);
    c.vibeCache.diskEnabled = false;
    c.setUseBlocksMode(false);
    c.updateArchiveConfig(const ArchiveConfig(autoSave: false));
    c.updateConfig(_config);
    c.importStoryText(title: '港口', content: _story);
    c.updateStoryConfig(
      const StoryGenerationConfig(model: NaiTextModel.xialong),
    );
    final login = c.loginWithToken('fixture');
    api.complete(90);
    await login;
  });

  test(
    'generation coalesces stale polls and replaces late visible details',
    () async {
      c.selectDestination(AppDestination.account);
      expect(api.profiles, hasLength(1));
      final poll = c.refreshSubscription(silent: true);
      respond = (path) async => path.endsWith('generate-image')
          ? http.Response.bytes(_png, 200)
          : http.Response(_stop, 200);
      await c.continueStory();
      expect(c.canResumeXialong, isTrue);
      expect(c.activeStoryText, _story);
      await c.generateImages();
      expect(api.balances, hasLength(2));
      api.complete(95);
      await poll;
      expect(c.subscription?.totalAnlas, 90);
      expect(api.balances, hasLength(3));
      expect(c.isAuthenticating, isFalse);
      api.complete(72);
      await _settle();
      expect(api.profiles, hasLength(2));
      expect(api.priorities, hasLength(2));
      api.profiles.last.complete(const AccountInformation(trialImagesLeft: 2));
      api.priorities.last.complete(
        const AccountPriority(maxPriorityActions: 3),
      );
      await _settle();
      api.profiles.first.complete(const AccountInformation(trialImagesLeft: 8));
      api.priorities.first.complete(
        const AccountPriority(maxPriorityActions: 9),
      );
      await _settle();
      expect(c.accountInformation?.trialImagesLeft, 2);
      expect(c.accountPriority?.maxPriorityActions, 3);
      expect(c.subscription?.totalAnlas, 72);
      expect(c.subscription?.usage?.percent, 72);
      expect(api.balances, hasLength(3));
    },
  );

  for (final outcome in [
    'success',
    'stop',
    'resume',
    'cancel',
    'partial',
    'lost',
  ]) {
    test('native continuation refreshes once after $outcome', () async {
      respond = (path) async {
        if (outcome == 'cancel') c.stopStoryGeneration();
        if (outcome == 'lost') throw http.ClientException('offline');
        final sse = switch (outcome) {
          'stop' => _stop,
          'resume' when paths.length == 1 => _stop,
          'partial' =>
            '$_chunk'
                'data: {"error":"interrupted"}\n\n',
          _ => '$_chunk$_stop',
        };
        return http.Response.bytes(utf8.encode(sse), 200);
      };
      await c.continueStory();
      final retries = outcome == 'stop' || outcome == 'resume';
      expect(paths, List.filled(retries ? 2 : 1, '/oa/v1/completions'));
      expect(api.balances, hasLength(2));
      expect(c.isAuthenticating, isFalse);
      if (outcome == 'success' || outcome == 'resume') {
        expect(c.activeStoryText, contains('甲板'));
      }
      if (outcome == 'partial') expect(c.storyError, isNotNull);
      if (outcome == 'cancel' || outcome == 'stop') {
        expect(c.activeStoryText, _story);
      }
      api.complete(82);
      await _settle();
      expect(c.subscription?.totalAnlas, 82);
      expect(api.profiles, isEmpty);
      expect(api.priorities, isEmpty);
    });
  }

  test(
    'a lost first image and an interrupted Opus batch both refresh',
    () async {
      await expectLater(
        c.generateImages(),
        throwsA(isA<NovelAiApiException>()),
      );
      expect(c.usageEvents, isEmpty);
      expect(api.balances, hasLength(2));
      api.complete(87);
      await _settle();
      c.updateConfig(_config.copyWith(nSamples: 3));
      respond = (_) async => paths.length == 2
          ? http.Response.bytes(_png, 200)
          : http.Response('', 500);
      await expectLater(
        c.generateImages(),
        throwsA(isA<NovelAiApiException>()),
      );
      expect(c.usageEvents.single.count, 1);
      expect(paths, hasLength(3));
      expect(api.balances, hasLength(3));
      api.complete(86);
      await _settle();
      expect(c.subscription?.totalAnlas, 86);
    },
  );

  test('paid encoding and failed generation share one follow-up', () async {
    c.updateStudioImages(
      StudioImages(
        items: [
          StudioImage(
            bytes: _png,
            name: 'ref',
            purpose: ImagePurpose.vibe,
            strength: .6,
          ),
        ],
      ),
    );
    respond = (path) async => path.endsWith('encode-vibe')
        ? http.Response.bytes([1, 2, 3], 200)
        : http.Response('', 500);
    await expectLater(c.generateImages(), throwsA(isA<NovelAiApiException>()));
    expect(paths, ['/ai/encode-vibe', '/ai/generate-image']);
    expect(c.vibeCache.newEncodings, 1);
    expect(api.balances, hasLength(2));
    expect(c.usageEvents, isEmpty);
    api.complete(88);
    await _settle();
    expect(c.subscription?.totalAnlas, 88);
  });

  test('image tools refresh even if the response is lost', () async {
    for (final tool in [ImageTool.upscale, ImageTool.director]) {
      await expectLater(
        c.runImageTool(
          ImageEditRequest(tool: tool, bytes: _png, config: _config),
        ),
        throwsA(isA<NovelAiApiException>()),
      );
      expect(api.balances, hasLength(paths.length + 1));
      api.complete(82);
      await _settle();
    }
    expect(paths, ['/ai/upscale', '/ai/augment-image']);
  });

  test(
    'no refresh for local validation, tokenization or third-party AI',
    () async {
      c.updateConfig(const GenerationConfig());
      await expectLater(
        c.generateImages(),
        throwsA(isA<NovelAiApiException>()),
      );
      c.importStoryText(title: '空白', content: '');
      await c.continueStory();
      expect(paths, isEmpty);
      respond = (path) async => http.Response(
        path.endsWith('token-count')
            ? '{"encoded":[1,2]}'
            : '{"choices":[{"message":{"content":"Hello!"}}]}',
        200,
        headers: {'content-type': 'application/json'},
      );
      expect(await c.encodeStoryText(NaiTextModel.xialong, 'abc'), [1, 2]);
      c.upsertAiProfile(
        const AiProfile(
          id: 'fixture',
          name: 'test',
          protocol: AiProtocol.openai,
          baseUrl: 'https://custom.invalid/v1',
          model: 'test',
        ),
      );
      c.updateStoryConfig(
        c.storyConfig.copyWith(backend: StoryEngineBackend.customAi),
      );
      await c.continueStory(guidance: 'Next');
      expect(paths, ['/oa/v1/internal/token-count', '/v1/chat/completions']);
      expect(c.activeStoryText, contains('Hello!'));
      expect(api.balances, hasLength(1));
    },
  );

  test(
    'old image queue cannot submit with or refresh a different login',
    () async {
      c.updateConfig(_config.copyWith(nSamples: 3));
      respond = (_) async {
        final login = c.loginWithToken('other fixture');
        api.complete(26);
        await login;
        return http.Response.bytes(_png, 200);
      };
      await c.generateImages();
      expect(paths, hasLength(1));
      expect(api.balances, hasLength(2));
      expect(c.subscription?.totalAnlas, 26);
    },
  );

  test('endpoint switch discards a pending continuation refresh', () async {
    respond = (_) async {
      c.updateEndpoints(
        apiUrl: 'https://other.invalid',
        imageUrl: c.imageBaseUrl,
      );
      return http.Response(_stop, 200);
    };
    await c.continueStory();
    expect(paths, hasLength(1));
    expect(api.balances, hasLength(1));
  });

  testWidgets(
    'a completed speech request refreshes after dialog dismissal',
    (tester) async {
      final audio = Completer<http.Response>();
      respond = (_) => audio.future;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: StorySpeechDialog(
              controller: c,
              source: _story,
              service: NovelAiSpeechService(client: client),
            ),
          ),
        ),
      );
      expect(paths, isEmpty);
      await tester.tap(find.text('生成语音'));
      await tester.pump();
      expect(paths, ['/ai/generate-voice']);
      expect(api.balances, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      audio.complete(http.Response.bytes([73, 68, 51, 4, 0], 200));
      await tester.pump();
      expect(api.balances, hasLength(2));
      api.complete(82);
      await tester.pump();
      expect(c.subscription?.totalAnlas, 82);
      await c.logout();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
