import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/story_script_runner.dart';

AccountSubscription _plan(
  SubscriptionTier tier, {
  bool active = true,
  int? reported,
}) => AccountSubscription(
  tier: tier,
  active: active,
  fixedAnlas: 0,
  purchasedAnlas: 0,
  perks: reported == null ? null : SubscriptionPerks(contextTokens: reported),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Only known paid plans have inferred limits, including all GLM tiers',
    () {
      const limits = {
        NaiTextModel.glm46: [8192, 12288, 28672],
        NaiTextModel.xialong: [null, null, 28672],
        NaiTextModel.kayra: [4096, 8192, 8192],
        NaiTextModel.erato: [null, null, 8192],
      };
      for (final model in NaiTextModel.values) {
        int? resolve(AccountSubscription? plan) =>
            StoryContextBudget.planLimit(model, plan);
        expect(resolve(null), isNull);
        expect(resolve(_plan(SubscriptionTier.paper)), isNull);
        expect(resolve(_plan(SubscriptionTier.opus, active: false)), isNull);
        for (final reported in [null, 0, -1]) {
          expect([
            for (final tier in [
              SubscriptionTier.tablet,
              SubscriptionTier.scroll,
              SubscriptionTier.opus,
            ])
              resolve(_plan(tier, reported: reported)),
          ], limits[model]);
        }
        for (final tier in SubscriptionTier.values) {
          expect(resolve(_plan(tier, active: false, reported: 2048)), 2048);
          final known = resolve(_plan(tier));
          expect(
            resolve(_plan(tier, reported: 3200)),
            model.usesOpenAiEndpoint && known != null ? known : 3200,
          );
        }
      }
      expect(NaiTextModel.glm46.tierHint, 'Tablet+');
      expect(NaiTextModel.glm46.desc(true), contains('Scroll'));
      expect(NaiTextModel.glm46.desc(false), contains('Tablet'));
    },
  );

  test('Paid model windows are independent of legacy general context tokens and web rollover', () {
    for (final (model, tier, general, base, extra) in [
      (NaiTextModel.xialong, SubscriptionTier.opus, 8192, 28672, 8192),
      (NaiTextModel.glm46, SubscriptionTier.opus, 8192, 28672, 8192),
      (NaiTextModel.glm46, SubscriptionTier.scroll, 8192, 12288, 4096),
      (NaiTextModel.glm46, SubscriptionTier.tablet, 4096, 8192, 4096),
      (NaiTextModel.kayra, SubscriptionTier.tablet, 8192, 4096, 0),
      (NaiTextModel.kayra, SubscriptionTier.scroll, 8192, 8192, 0),
      (NaiTextModel.kayra, SubscriptionTier.opus, 8192, 8192, 0),
      (NaiTextModel.erato, SubscriptionTier.opus, 8192, 8192, 0),
    ]) {
      final account = _plan(tier, reported: general);
      expect(StoryContextBudget.modelWindow(model, account), (
        base: base,
        rollover: extra,
      ));
      final config = StoryGenerationConfig(model: model, maxLength: 100);
      final budget = StoryContextBudget.forSubscription(config, account);
      expect(budget.subscriptionLimit, base);
      expect(budget.effectiveLimit, base);
      expect(budget.inputLimit, base - 100);
      final manual = config.copyWith(
        optionsByModel: {model: const StoryModelOptions(contextTokens: 2048)},
      );
      expect(
        StoryContextBudget.forSubscription(manual, account).inputLimit,
        1948,
      );
    }
    for (final tier in [SubscriptionTier.paper, SubscriptionTier.tablet]) {
      expect(
        StoryContextBudget.modelWindow(
          NaiTextModel.xialong,
          _plan(tier, reported: 8192),
        ),
        isNull,
      );
    }
    expect(
      StoryContextBudget.modelWindow(
        NaiTextModel.glm46,
        _plan(SubscriptionTier.paper),
      ),
      isNull,
    );
    final opus = _plan(SubscriptionTier.opus, reported: 8192);
    final prompt = StoryContextBuilder.forGeneration(
      StoryDocument(id: 'long', title: 'Novel', content: '雨' * 22000),
      const StoryGenerationConfig(model: NaiTextModel.xialong),
      subscriptionLimit: StoryContextBudget.planLimit(
        NaiTextModel.xialong,
        opus,
      ),
    );
    expect(prompt.estimatedTokens, greaterThan(8192));
    expect(prompt.trimmedPrefix, isFalse);
  });

  test('Output reserves follow confirmed native plan limits without changing saved settings', () {
    for (final (model, tier, cap) in [
      (NaiTextModel.kayra, SubscriptionTier.tablet, 150),
      (NaiTextModel.kayra, SubscriptionTier.scroll, 150),
      (NaiTextModel.kayra, SubscriptionTier.opus, 250),
      (NaiTextModel.erato, SubscriptionTier.opus, 250),
      (NaiTextModel.xialong, SubscriptionTier.opus, null),
      (NaiTextModel.glm46, SubscriptionTier.scroll, null),
      (NaiTextModel.glm46, SubscriptionTier.paper, null),
    ]) {
      final config = StoryGenerationConfig(model: model, maxLength: 512);
      final account = _plan(tier);
      expect(StoryContextBudget.outputLimit(model, account), cap);
      final budget = StoryContextBudget.forSubscription(config, account);
      expect(budget.reservedOutput, cap ?? 512);
      expect(budget.inputLimit, budget.effectiveLimit - budget.reservedOutput);
      expect(
        StoryContextBudget.forSubscription(
          config.copyWith(maxLength: 96),
          account,
        ).reservedOutput,
        96,
      );
      expect(
        StoryContextBudget.forSubscription(
          config.copyWith(backend: StoryEngineBackend.customAi),
          account,
        ).reservedOutput,
        512,
      );
      expect(
        StoryContextBudget.forSubscription(config, null).reservedOutput,
        512,
      );
      expect(config.maxLength, 512);
    }
  });

  test('A single request is bounded by the model, the paid limit and the selected model preference', () {
    const config = StoryGenerationConfig(
      model: NaiTextModel.glm46,
      maxLength: 320,
      optionsByModel: {
        NaiTextModel.glm46: StoryModelOptions(contextTokens: 16000),
        NaiTextModel.kayra: StoryModelOptions(contextTokens: 4096),
      },
    );
    final limited = StoryContextBudget.forConfig(
      config,
      subscriptionLimit: 12288,
    );
    expect(limited.modelLimit, 28672);
    expect(limited.userLimit, 16000);
    expect(limited.subscriptionLimit, 12288);
    expect(limited.effectiveLimit, 12288);
    expect(limited.reservedOutput, 320);
    expect(limited.inputLimit, 11968);
    for (final plan in [null, -2, 0, 28672]) {
      final manual = StoryContextBudget.forConfig(
        config,
        subscriptionLimit: plan,
      );
      expect(manual.effectiveLimit, 16000);
      expect(manual.inputLimit, 15680);
      expect(manual.subscriptionLimit, plan == 28672 ? plan : null);
    }
    final other = StoryContextBudget.forConfig(
      config.copyWith(model: NaiTextModel.kayra),
    );
    expect(other.modelLimit, 8192);
    expect(other.effectiveLimit, 4096);
    final rollover = StoryContextBudget.forConfig(
      config.copyWith(model: NaiTextModel.xialong),
      subscriptionLimit: 28672 + 8192,
    );
    expect(rollover.userLimit, 28672);
    expect(rollover.effectiveLimit, 28672);
    expect(rollover.inputLimit, 28352);
  });

  test(
    'The output reserve follows the wire payload for all built-in engines',
    () {
      final service = NovelAiTextService();
      for (final model in NaiTextModel.values) {
        for (final requested in [-200, 0, 16, 215, 512, 999999]) {
          final config = StoryGenerationConfig(
            model: model,
            maxLength: requested,
          );
          final budget = StoryContextBudget.forConfig(config);
          final payload = model.usesOpenAiEndpoint
              ? service.buildOpenAiPayload(
                  prompt: 'text',
                  config: config,
                )['max_tokens']
              : service.buildNativePayload(
                  input: 'text',
                  config: config,
                )['parameters']['max_length'];
          expect(budget.reservedOutput, payload);
          expect(
            budget.inputLimit + budget.reservedOutput,
            budget.effectiveLimit,
          );
        }
      }
    },
  );

  test(
    'Tiny and malformed limits cannot inflate the prompt or split Unicode',
    () {
      final source = '星🌙' * 400;
      final doc = StoryDocument(
        id: 'tiny',
        title: 'tiny',
        content: '$source last',
        memory: source,
        authorsNote: source,
        adventureMode: true,
      );
      for (final model in NaiTextModel.values) {
        final config = StoryGenerationConfig(model: model, maxLength: 32);
        for (final capacity in [
          1,
          31,
          32,
          33,
          34,
          39,
          45,
          60,
          90,
          100,
          110,
          131,
          159,
          160,
          250,
          1024,
        ]) {
          final budget = StoryContextBudget.forConfig(
            config,
            subscriptionLimit: capacity,
          );
          expect(budget.effectiveLimit, capacity);
          expect(budget.inputLimit, capacity <= 32 ? 0 : capacity - 32);
          for (final resume in [false, true]) {
            final built = StoryContextBuilder.forGeneration(
              doc,
              config,
              subscriptionLimit: capacity,
              guidance: source,
              resumeXialong: resume,
            );
            expect(
              built.estimatedTokens,
              lessThanOrEqualTo(budget.inputLimit),
              reason: '${model.id} $capacity',
            );
            expect(
              utf8.decode(utf8.encode(built.promptText)),
              built.promptText,
            );
            expect(built.trimmedPrefix, isTrue);
            if (budget.inputLimit == 0) expect(built.promptText, isEmpty);
            if (model.usesOpenAiEndpoint && built.promptText.isNotEmpty) {
              expect(
                built.promptText,
                contains('<|assistant|>\n<think></think>'),
              );
            }
          }
        }
      }
    },
  );

  test('A script reduction and edits to a finished prompt respect the same available input', () async {
    const doc = StoryDocument(id: 'script', title: 'Script', content: 'Sea');
    final runner = StoryScriptRunner(false);
    addTearDown(runner.dispose);
    await runner.start(const [
      StoryScript(
        id: 'grow',
        name: 'Grow',
        enabled: true,
        source: """
          api.v1.hooks.register('onBeforeContextBuild', () => ({contextLimitReduction: 200}));
          api.v1.hooks.register('onContextBuilt', p => ({
            messages: [...p.messages, {role:'user', content:'🌲林'.repeat(3000)+'latest'}]
          }));
        """,
      ),
    ], doc);
    for (final model in NaiTextModel.values) {
      final config = StoryGenerationConfig(model: model, maxLength: 64);
      final built = await runner.prepare(
        doc,
        config,
        guidance: '',
        subscriptionLimit: 1024,
      );
      expect(built.trimmedPrefix, isTrue);
      expect(built.estimatedTokens, lessThanOrEqualTo(1024 - 200 - 64));
      expect(built.promptText, endsWith('latest'));
      expect(utf8.decode(utf8.encode(built.promptText)), built.promptText);
      if (model.usesOpenAiEndpoint) {
        expect(built.promptText, contains('<|assistant|>\n<think></think>'));
      }
      final empty = await runner.prepare(
        doc,
        config,
        guidance: '',
        subscriptionLimit: 120,
      );
      expect(empty.promptText, isEmpty);
      expect(empty.estimatedTokens, 0);
    }
  });

  test('A custom provider does not inherit a NovelAI token allowance', () {
    const config = StoryGenerationConfig(backend: StoryEngineBackend.customAi);
    final doc = StoryDocument(
      id: 'custom',
      title: 'Custom',
      content: '${'行' * 10000}last',
    );
    final result = StoryContextBuilder.forGeneration(
      doc,
      config,
      subscriptionLimit: 1,
    );
    expect(result.promptText, doc.content);
  });
}
