import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/story_script.dart';
import 'package:novel_ai_desktop/core/services/ai_prompt_service.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/story_script_runner.dart';
import 'package:novel_ai_desktop/core/services/usage_analytics.dart';
import 'package:novel_ai_desktop/features/story/story_context_meter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('tokenCount formatting without intl', () {
    test('formats zero, small, large, and negative integers', () {
      expect(tokenCount(0), '0');
      expect(tokenCount(42), '42');
      expect(tokenCount(999), '999');
      expect(tokenCount(1000), '1,000');
      expect(tokenCount(32768), '32,768');
      expect(tokenCount(1234567), '1,234,567');
      expect(tokenCount(-12000), '-12,000');
    });
  });

  group('Unified AI endpoint resolution & reasoning detection', () {
    test('resolves OpenAI, Gemini stream/non-stream, and Claude URLs', () {
      const gemini = AiProfile(
        id: 'g',
        name: 'Gemini',
        protocol: AiProtocol.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com',
        model: 'models/gemini-2.5-flash',
      );
      expect(
        AiPromptService.resolveChatUrl(gemini),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
      );
      expect(
        AiPromptService.resolveChatUrl(gemini, stream: true),
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse',
      );

      const claude = AiProfile(
        id: 'c',
        name: 'Claude',
        protocol: AiProtocol.claude,
        baseUrl: 'https://api.anthropic.com',
        model: 'claude-3-7-sonnet',
      );
      expect(
        AiPromptService.resolveChatUrl(claude),
        'https://api.anthropic.com/v1/messages',
      );

      expect(AiPromptService.isReasoningModel('deepseek-r1'), isTrue);
      expect(AiPromptService.isReasoningModel('grok-4-non-reasoning'), isFalse);
      expect(
        AiPromptService.prefersMaxCompletionTokens(
          'https://api.x.ai/v1',
          'grok-3',
        ),
        isTrue,
      );
    });
  });

  group('Unified single-image Anlas estimation', () {
    test('applies V5 1.5x and V5 medium 0.58x multipliers consistently', () {
      final v45Cost = NovelAiImageService.estimateSingleImageAnlas(
        width: 832,
        height: 1216,
        steps: 28,
        model: NaiModel.v45Full,
        isV5Medium: false,
      );
      final v5Cost = NovelAiImageService.estimateSingleImageAnlas(
        width: 832,
        height: 1216,
        steps: 28,
        model: NaiModel.v5Full,
        isV5Medium: false,
      );
      final v5MediumCost = NovelAiImageService.estimateSingleImageAnlas(
        width: 832,
        height: 1216,
        steps: 14,
        model: NaiModel.v5Full,
        isV5Medium: true,
      );
      expect(v5Cost, greaterThan(v45Cost));
      expect(v5MediumCost, lessThan(v5Cost));

      final paidV5 = NovelAiImageService.estimateBilling(
        const GenerationConfig(
          model: NaiModel.v5Full,
          width: 832,
          height: 1216,
        ),
        isOpus: false,
      );
      expect(paidV5.anlasCost, v5Cost);
    });
  });

  group('StoryUsageInsights analytics', () {
    test('summarizes story runs, chars, active days, streak, and models', () {
      final now = DateTime(2026, 6, 15, 14, 0);
      final events = [
        StoryUsageEvent(
          id: 'e1',
          timestampMs: DateTime(2026, 6, 15, 10, 0).millisecondsSinceEpoch,
          storyId: 's1',
          charsAdded: 420,
          modelId: 'glm-4-6',
        ),
        StoryUsageEvent(
          id: 'e2',
          timestampMs: DateTime(2026, 6, 14, 21, 0).millisecondsSinceEpoch,
          storyId: 's1',
          charsAdded: 580,
          modelId: 'glm-4-6',
        ),
        StoryUsageEvent(
          id: 'e3',
          timestampMs: DateTime(2026, 6, 1, 9, 0).millisecondsSinceEpoch,
          storyId: 's2',
          charsAdded: 300,
          modelId: 'kayra-v1',
        ),
      ];
      final insights = UsageAnalytics.buildStoryInsights(events, now: now);
      expect(insights.totalRuns, 3);
      expect(insights.totalChars, 1300);
      expect(insights.last7DaysRuns, 2);
      expect(insights.last7DaysChars, 1000);
      expect(insights.monthRuns, 3);
      expect(insights.activeDays, 3);
      expect(insights.currentStreakDays, 2);
      expect(insights.modelSlices.first.label, 'glm-4-6');
      expect(insights.modelSlices.first.runs, 2);
    });
  });

  group('StoryScriptRunner diagnostics capture', () {
    test(
      'captures api.v1.log, warn, and error entries in recentLogs',
      () async {
        StoryScriptRunner.clearRecentLogs();
        const doc = StoryDocument(
          id: 'log-story',
          title: 'Log Test',
          content: 'Hi',
        );
        const script = StoryScript(
          id: 'log-script',
          name: 'Logger',
          storyId: 'log-story',
          enabled: true,
          source: '''
          api.v1.log('init', 42);
          api.v1.hooks.register('onScriptsLoaded', () => {
            api.v1.warn('watch out');
            api.v1.error('sample err');
            return {};
          });
        ''',
        );
        final runner = StoryScriptRunner(false);
        await runner.start([script], doc);
        await runner.dispose();

        expect(runner.logs.length, 3);
        expect(runner.logs[0].level, 'log');
        expect(runner.logs[0].message, 'init 42');
        expect(runner.logs[1].level, 'warn');
        expect(runner.logs[1].message, 'watch out');
        expect(runner.logs[2].level, 'error');
        expect(runner.logs[2].message, 'sample err');
        expect(StoryScriptRunner.recentLogs.length, 3);

        StoryScriptRunner.clearRecentLogs();
        expect(StoryScriptRunner.recentLogs, isEmpty);
      },
    );
  });
}
