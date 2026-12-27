import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/novelai_text_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_advanced_settings.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});
const _body = '夜里，远处的灯塔亮了。';
const _memory = '灯塔只在退潮时亮起。';
final _preview = find.byKey(const ValueKey('story-context-preview-meter'));
final _modelMeter = find.byKey(const ValueKey('story-context-meter'));
final _count = find.byKey(const ValueKey('story-count-tokens'));

class _Memory extends StorageService {
  @override
  Future<AppPersistedState> load() => throw StateError('No disk access');

  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller(MockClient client)
    : super(
        storage: _Memory(),
        textService: NovelAiTextService(client: client),
      );

  bool signedIn = true;
  AccountSubscription? plan;
  @override
  AccountSubscription? get subscription => plan;
  bool fail = false;
  Completer<List<int>>? pending;
  final calls = <(NaiTextModel, String)>[];

  @override
  bool get isLoggedIn => signedIn;

  @override
  Future<List<int>> encodeStoryText(NaiTextModel model, String text) async {
    calls.add((model, text));
    if (fail) throw StateError('private transport error');
    return pending?.future ?? List.filled(1357, 0);
  }
}

Future<_Controller> _open(
  WidgetTester tester,
  AppLanguage language, {
  String body = _body,
  StoryGenerationConfig config = const StoryGenerationConfig(
    model: NaiTextModel.xialong,
  ),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 568)
      : const Size(1280, 780);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  int requests = 0;
  final client = MockClient((_) {
    requests++;
    throw StateError('Unexpected API request');
  });
  final c = _Controller(client);
  addTearDown(() {
    c.dispose();
    client.close();
    expect(requests, 0);
  });
  c.setLanguage(language);
  c.importStoryText(title: '灯塔', content: body);
  c.updateActiveStory(
    c.activeStory.copyWith(memory: _memory),
    immediatePersist: true,
  );
  c.updateStoryConfig(config);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: ListenableBuilder(
        listenable: c,
        builder: (_, _) => Scaffold(body: StoryStudioPage(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(c.subscription, isNull);
  expect(c.calls, isEmpty);
  return c;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<String> _openPreview(WidgetTester tester, _Controller c) async {
  final t = c.strings.t;
  final countBefore = c.calls.length;
  if (DesktopPlatform.isMobile) {
    await _tap(
      tester,
      find
          .widgetWithIcon(PopupMenuButton<String>, Icons.more_vert_rounded)
          .first,
    );
    await _tap(tester, find.text(t('查看上下文预览', 'Preview Context')));
  } else {
    await _tap(tester, find.byTooltip(t('查看发给 AI 的完整上下文', 'Preview Context')));
  }
  expect(_preview, findsOneWidget);
  expect(c.calls, hasLength(countBefore));
  final prompt = tester
      .widget<SelectableText>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SelectableText),
        ),
      )
      .data!;
  expect(
    prompt,
    StoryContextBuilder.forGeneration(
      c.storyForModel(c.activeStory),
      c.storyConfig,
    ).promptText,
  );
  return prompt;
}

double _progress(WidgetTester tester, Finder meter) => tester
    .widget<LinearProgressIndicator>(
      find.descendant(
        of: meter,
        matching: find.byType(LinearProgressIndicator),
      ),
    )
    .value!;

void _expectBudget(
  WidgetTester tester,
  Finder meter,
  S s,
  String limit,
  String input,
) {
  expect(
    find.descendant(
      of: meter,
      matching: find.textContaining(' / $input tokens'),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: meter,
      matching: find.text(
        s.t('有效上限 $limit · 预留续写 160', 'Limit $limit · Output reserve 160'),
      ),
    ),
    findsOneWidget,
  );
  expect(_progress(tester, meter), inInclusiveRange(0.0, 1.0));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });
  for (final language in AppLanguage.values) {
    testWidgets(
      'Long inputs show the recap provider and an opt-out before any request (${language.name})',
      (tester) async {
        final c = await _open(
          tester,
          language,
          body: _body * 500,
          config: const StoryGenerationConfig(
            model: NaiTextModel.xialong,
            optionsByModel: {
              NaiTextModel.xialong: StoryModelOptions(contextTokens: 2048),
            },
          ),
        );
        c.upsertAiProfile(
          const AiProfile(
            id: 'mock',
            name: 'FixtureAI',
            protocol: AiProtocol.openai,
            baseUrl: 'https://mock.invalid',
            model: 'offline',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('FixtureAI'), findsOneWidget);
        final disable = find.byKey(const ValueKey('disable-story-recap'));
        await _tap(tester, disable);
        expect(c.storyConfig.compressContext, isFalse);
        expect(disable, findsNothing);
        expect(c.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
    testWidgets(
      'Opus and Scroll distinguish model, general and rollover amounts (${language.name})',
      (tester) async {
        final c = await _open(tester, language);
        final t = c.strings.t;
        AccountSubscription account(SubscriptionTier tier) =>
            AccountSubscription(
              tier: tier,
              active: true,
              fixedAnlas: 0,
              purchasedAnlas: 0,
              perks: const SubscriptionPerks(contextTokens: 8192),
            );
        c.plan = account(SubscriptionTier.opus);
        await _openPreview(tester, c);
        _expectBudget(tester, _preview, c.strings, '28,672', '28,512');
        String summary() => tester
            .widget<Text>(
              find.descendant(
                of: _preview,
                matching: find.byKey(const ValueKey('story-context-window')),
              ),
            )
            .data!;
        expect(
          summary(),
          allOf(
            contains('Opus'),
            contains('28,672'),
            contains('36,864'),
            contains(t('账号通用上下文 8,192', 'General account context 8,192')),
          ),
        );
        await _tap(tester, find.text(t('知道了', 'Close')));
        c.plan = account(SubscriptionTier.scroll);
        c.updateStoryConfig(
          const StoryGenerationConfig(
            model: NaiTextModel.glm46,
            optionsByModel: {
              NaiTextModel.glm46: StoryModelOptions(contextTokens: 2048),
            },
          ),
        );
        await tester.pumpAndSettle();
        await _openPreview(tester, c);
        _expectBudget(tester, _preview, c.strings, '2,048', '1,888');
        expect(
          summary(),
          allOf(
            contains('Scroll'),
            contains('12,288'),
            contains('4,096'),
            contains('16,384'),
            contains(t('手动上限 2,048', 'Manual limit 2,048')),
          ),
        );
        await _tap(tester, find.text(t('知道了', 'Close')));
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(StoryStudioPage)),
            builder: (_) => StoryAdvancedSettings(controller: c),
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const ValueKey('story-context-auto')));
        expect(find.text(t('自动 · 12,288', 'Auto · 12,288')), findsOneWidget);
        expect(find.textContaining('12,128'), findsOneWidget);
        expect(c.storyConfig.modelOptions.contextTokens, 2048);
        await _tap(
          tester,
          find.descendant(
            of: find.byType(StoryAdvancedSettings),
            matching: find.text(t('保存', 'Save')),
          ),
        );
        expect(c.storyConfig.modelOptions.contextTokens, 0);
        c.plan = account(SubscriptionTier.paper);
        await _openPreview(tester, c);
        expect(summary(), contains(t('试用额度未确认', 'Trial limit unknown')));
        expect(summary(), isNot(contains(t('网页', 'rollover'))));
        expect(c.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
    testWidgets(
      'Xialong sends only the displayed preview on explicit request (${language.name})',
      (tester) async {
        final c = await _open(tester, language);
        final t = c.strings.t;
        final editor = find.byWidgetPredicate(
          (widget) => widget is EditableText && widget.controller.text == _body,
        );
        const edited = '${_body}She followed the beam.';
        await tester.enterText(editor, edited);
        await tester.pump(const Duration(seconds: 1));
        expect(c.calls, isEmpty);
        final prompt = await _openPreview(tester, c);
        expect(prompt, contains(edited));
        expect(prompt, contains(_memory));
        _expectBudget(tester, _preview, c.strings, '28,672', '28,512');
        expect(find.textContaining(t('预计输入', 'Est. input')), findsWidgets);
        final pending = c.pending = Completer<List<int>>();
        await _tap(tester, _count);
        expect(c.calls, [(NaiTextModel.xialong, prompt)]);
        expect(tester.widget<TextButton>(_count).onPressed, isNull);
        pending.complete(List.filled(1357, 1));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(t('分词器计数 1,357', 'Token count 1,357')),
          findsOneWidget,
        );
        expect(_progress(tester, _preview), closeTo(1357 / 28512, .00001));
        expect(_count, findsNothing);
        expect(c.activeStory.content, edited);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );

    testWidgets(
      'GLM trims the prompt locally and counts only on tap, including retry (${language.name})',
      (tester) async {
        final body =
            'Oldest paragraph.\n${List.filled(180, _body).join()}\nLast scene.';
        final c = await _open(
          tester,
          language,
          body: body,
          config: const StoryGenerationConfig(
            model: NaiTextModel.glm46,
            optionsByModel: {
              NaiTextModel.glm46: StoryModelOptions(contextTokens: 1024),
            },
          ),
        );
        final t = c.strings.t;
        final prompt = await _openPreview(tester, c);
        _expectBudget(tester, _preview, c.strings, '1,024', '864');
        expect(
          find.byKey(const ValueKey('story-context-trimmed')),
          findsOneWidget,
        );
        expect(prompt, isNot(contains('Oldest paragraph.')));
        expect(prompt, contains('Last scene.'));
        final initial = _progress(tester, _preview);
        c.fail = true;
        await _tap(tester, _count);
        expect(c.calls, [(NaiTextModel.glm46, prompt)]);
        expect(
          find.textContaining(t('分词器不可用', 'Tokenizer unavailable')),
          findsOneWidget,
        );
        expect(find.textContaining('private transport error'), findsNothing);
        expect(_progress(tester, _preview), initial);
        c.fail = false;
        await _tap(tester, _count);
        expect(c.calls, List.filled(2, (NaiTextModel.glm46, prompt)));
        expect(_progress(tester, _preview), 1.0);
        expect(find.textContaining(t('超出输入预算', 'Over budget')), findsOneWidget);
        expect(c.activeStory.content, body);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );

    testWidgets(
      'Kayra, Erato and signed-out users see local estimates only (${language.name})',
      (tester) async {
        final c = await _open(tester, language);
        for (final model in [
          NaiTextModel.kayra,
          NaiTextModel.erato,
          NaiTextModel.xialong,
        ]) {
          c.signedIn = !model.usesOpenAiEndpoint;
          c.updateStoryConfig(c.storyConfig.copyWith(model: model));
          await tester.pumpAndSettle();
          await _openPreview(tester, c);
          _expectBudget(
            tester,
            _preview,
            c.strings,
            c.signedIn ? '8,192' : '28,672',
            c.signedIn ? '8,032' : '28,512',
          );
          expect(_count, findsNothing);
          await _tap(tester, find.text(c.strings.t('知道了', 'Close')));
        }
        expect(c.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );

    testWidgets(
      'The model panel and advanced settings keep a per-model input limit (${language.name})',
      (tester) async {
        final c = await _open(tester, language);
        final t = c.strings.t;
        if (DesktopPlatform.isMobile) {
          await _tap(tester, find.byTooltip(t('记忆、设定集与模型', 'Context & Model')));
        }
        await _tap(tester, find.text(t('模型参数', 'Model')));
        _expectBudget(tester, _modelMeter, c.strings, '28,672', '28,512');
        expect(_count, findsNothing);
        final scroll = Scrollable.of(tester.element(_modelMeter));
        Future<void> reveal(Finder target, {bool back = false}) async {
          await tester.scrollUntilVisible(
            target,
            back ? -180 : 180,
            scrollable: find.byWidget(scroll.widget),
          );
          await tester.pumpAndSettle();
        }

        final kayra = find.text(NaiTextModel.kayra.label(c.strings.zh));
        await reveal(kayra);
        await _tap(tester, kayra);
        expect(c.storyConfig.model, NaiTextModel.kayra);
        await reveal(_modelMeter, back: true);
        _expectBudget(tester, _modelMeter, c.strings, '8,192', '8,032');
        final settings = find.byKey(const ValueKey('advanced-story-settings'));
        await reveal(settings);
        await _tap(tester, settings);
        final dialog = find.byType(StoryAdvancedSettings);
        String limits() => tester
            .widget<Text>(find.byKey(const ValueKey('story-context-limits')))
            .data!;
        expect(limits(), contains(t('账号上限未知', 'Account limit unknown')));
        expect(limits(), contains('8,032'));
        await _tap(
          tester,
          find.descendant(of: dialog, matching: find.byType(Slider)).first,
        );
        expect(
          limits(),
          allOf(contains('8,192'), contains('4,608'), contains('4,448')),
        );
        expect(c.storyConfig.modelOptions.contextTokens, 0);
        await _tap(
          tester,
          find.descendant(of: dialog, matching: find.text(t('保存', 'Save'))),
        );
        expect(c.storyConfig.modelOptions.contextTokens, 4608);
        await reveal(_modelMeter, back: true);
        _expectBudget(tester, _modelMeter, c.strings, '4,608', '4,448');
        await _tap(tester, find.text(NaiTextModel.xialong.label(c.strings.zh)));
        expect(c.storyConfig.model, NaiTextModel.xialong);
        await reveal(_modelMeter, back: true);
        _expectBudget(tester, _modelMeter, c.strings, '28,672', '28,512');
        expect(c.calls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      variant: _platforms,
    );
  }
}
