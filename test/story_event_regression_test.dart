import 'dart:async';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/story/story_studio_page.dart';

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _MemoryStorage());

  final rewrites = <Completer<String>>[];
  final excerpts = <String>[];
  final extractions = <Completer<List<LorebookEntry>>>[];
  final gallery = Completer<void>();

  @override
  Future<String> rewriteStoryExcerpt({
    required String excerpt,
    required String instruction,
  }) {
    final request = Completer<String>();
    excerpts.add(excerpt);
    rewrites.add(request);
    return request.future;
  }

  @override
  Future<List<LorebookEntry>> extractStoryLorebook() {
    final request = Completer<List<LorebookEntry>>();
    extractions.add(request);
    return request.future;
  }

  @override
  Future<void> refreshGallery() => gallery.future;
}

Future<_Controller> _open(WidgetTester tester, {bool compact = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(compact ? 760 : 1536, 1050);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller();
  addTearDown(c.dispose);
  final starters = c.stories;
  c.importStoryText(title: 'Alpha', content: 'Original');
  for (final story in starters) {
    c.deleteStory(story.id);
  }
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
  return c;
}

// Pending requests show an indeterminate spinner, so allow route transitions
// to finish without waiting for every animation to stop.
Future<void> _advance(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await _advance(tester);
}

Future<void> _startRewrite(WidgetTester tester) async {
  await _tap(tester, '润色改写');
  await _tap(tester, '开始改写');
}

Future<void> _waitForChangeWarning(WidgetTester tester) =>
    _waitForFeedback(tester, '故事或正文已变更');

Future<void> _waitForFeedback(WidgetTester tester, String text) async {
  // The warning covers the bottom toolbar until it fades out.
  await tester.pumpAndSettle();
  expect(find.textContaining(text), findsOneWidget);
  final warning = tester.widget<SnackBar>(find.byType(SnackBar));
  await tester.pump(warning.duration);
  await tester.pumpAndSettle();
  expect(find.byType(SnackBar), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final name in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        name,
      )..addFont(rootBundle.load('assets/fonts/$name-Regular.ttf'))).load();
    }
  });
  const both = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });

  testWidgets('Closing rewrite ignores late success and failure', (
    tester,
  ) async {
    final c = await _open(tester);
    await _startRewrite(tester);
    await _tap(tester, '取消');
    await _startRewrite(tester);
    c.rewrites.first.complete('Old result');
    await _advance(tester);
    expect(find.text('替换原文'), findsNothing);
    await _tap(tester, '取消');
    c.rewrites.last.completeError(StateError('closed'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(c.activeStory.content, 'Original');
  }, variant: both);

  testWidgets(
    'Rewrite targets only the last paragraph across Windows and single-line breaks',
    (tester) async {
      final c = await _open(tester);
      for (final separator in ['\r\n\r\n', '\r\n \t\r\n', '\n', '\r\n']) {
        final before = '## 章名\r\n第一段。$separator　　';
        const after = '  \r\n\r\n';
        final book = StoryBook.fromText('$before夜雨🌙。$after');
        c.importStoryBook('Night', book);
        await tester.pumpAndSettle();
        await _startRewrite(tester);
        expect(c.excerpts.last, '夜雨🌙。');
        c.rewrites.last.complete('风停了。');
        await _advance(tester);
        await _tap(tester, '替换原文');
        expect(c.activeStory.content, '$before风停了。$after');
        c.undoLastStoryContinuation();
        expect(c.activeStory.content, book.content);
        await _waitForFeedback(tester, '已应用 AI 改写');
      }
    },
    variant: both,
  );

  testWidgets(
    'Whole-book rewrite respects manual splits and explicit selections',
    (tester) async {
      final c = await _open(tester);
      const book = StoryBook(
        chapters: [
          StoryChapter(id: 'a', title: '甲', text: '保留上章。'),
          StoryChapter(id: 'b', title: '乙', text: '末段。'),
        ],
      );
      c.importStoryBook('组合', book);
      await tester.pumpAndSettle();
      await _startRewrite(tester);
      expect(c.excerpts.last, '末段。');
      c.rewrites.last.complete('修改末段。');
      await _advance(tester);
      await _tap(tester, '替换原文');
      expect(c.activeStory.book.chapter('a')?.text, '保留上章。');
      expect(c.activeStory.book.chapter('b')?.text, '修改末段。');
      await _waitForFeedback(tester, '已应用 AI 改写');

      const text = '保留。\n  选中🌙\n另一行。\n  尾声。';
      c.importStoryText(title: 'Other', content: text);
      await tester.pumpAndSettle();
      final field = tester
          .widgetList<TextField>(find.byType(TextField))
          .firstWhere((field) => field.controller?.text == text);
      field.controller!.selection = TextSelection(
        baseOffset: text.indexOf('\n'),
        extentOffset: text.indexOf('尾声'),
      );
      await _startRewrite(tester);
      expect(c.excerpts.last, '选中🌙\n另一行。');
      c.rewrites.last.complete('新内容。');
      await _advance(tester);
      await _tap(tester, '替换原文');
      expect(c.activeStory.content, '保留。\n  新内容。\n  尾声。');
    },
    variant: both,
  );

  testWidgets('Rewrite refuses a different chapter with identical prose', (
    tester,
  ) async {
    final c = await _open(tester);
    const book = StoryBook(
      chapters: [
        StoryChapter(id: 'first', title: '开头', text: '同一段'),
        StoryChapter(id: 'other', title: '结尾', text: '同一段'),
      ],
    );
    c.importStoryBook('测试', book);
    c.selectChapter('first');
    await tester.pumpAndSettle();
    await _startRewrite(tester);
    c.selectChapter('other');
    c.rewrites.single.complete('错误覆盖');
    await _advance(tester);
    await _tap(tester, '替换原文');
    expect(c.activeStory.content, book.content);
    expect(c.activeChapterId, 'other');
    await _waitForChangeWarning(tester);
  }, variant: both);

  testWidgets('Rewrite checks story identity and original text on apply', (
    tester,
  ) async {
    final c = await _open(tester);
    await _startRewrite(tester);
    c.importStoryText(title: 'Beta', content: 'Original');
    c.rewrites.single.complete('Wrong story');
    await _advance(tester);
    await _tap(tester, '替换原文');
    expect(c.activeStory.title, 'Beta');
    expect(c.activeStory.content, 'Original');
    await _waitForChangeWarning(tester);

    await _startRewrite(tester);
    c.rewrites.last.complete('Outdated');
    await _advance(tester);
    c.updateActiveStory(
      c.activeStory.copyWith(content: 'Edited'),
      bumpContentVersion: true,
      immediatePersist: true,
    );
    await _tap(tester, '替换原文');
    expect(c.activeStory.content, 'Edited');
    await _waitForChangeWarning(tester);

    await _startRewrite(tester);
    c.rewrites.last.complete('Valid rewrite');
    await _advance(tester);
    await _tap(tester, '替换原文');
    expect(c.activeStory.content, 'Valid rewrite');
    c.undoLastStoryContinuation();
    expect(c.activeStory.content, 'Edited');
  }, variant: both);

  testWidgets('Lore extraction stays bound through request and confirmation', (
    tester,
  ) async {
    final c = await _open(tester);
    const proposals = [
      LorebookEntry(id: '', name: 'Iris', keys: ['Iris'], content: 'Pilot'),
    ];
    await _tap(tester, '设定集 (0)');
    await _tap(tester, 'AI 提取设定');
    c.importStoryText(title: 'Beta', content: 'Other');
    c.extractions.single.complete(proposals);
    await _advance(tester);
    expect(find.text('导入选中词条'), findsNothing);

    await _tap(tester, 'AI 提取设定');
    c.extractions.last.complete(proposals);
    await _advance(tester);
    c.importStoryText(title: 'Gamma', content: 'New');
    await _tap(tester, '导入选中词条');
    expect(c.stories.every((story) => story.lorebook.isEmpty), isTrue);

    await _tap(tester, 'AI 提取设定');
    c.extractions.last.complete(proposals);
    await _advance(tester);
    await _tap(tester, '导入选中词条');
    expect(c.activeStory.lorebook.single.name, 'Iris');
    await tester.pump(const Duration(seconds: 1));
  }, variant: both);

  testWidgets('A manual lore edit applies only to its original story', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, '设定集 (0)');
    Future<void> fillEntry() async {
      await _tap(tester, '新增词条');
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      final save = find.widgetWithText(FilledButton, '保存词条');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(fields.first, 'Iris');
      await tester.enterText(fields.last, 'Pilot');
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    }

    await fillEntry();
    c.createBlankStory(title: 'Beta');
    await _tap(tester, '保存词条');
    await _waitForChangeWarning(tester);
    expect(c.stories.every((story) => story.lorebook.isEmpty), isTrue);

    await fillEntry();
    await _tap(tester, '保存词条');
    expect(c.activeStory.lorebook.single.content, 'Pilot');
    await tester.pump(const Duration(seconds: 1));
  }, variant: both);

  testWidgets('Changing story cancels a pending gallery picker', (
    tester,
  ) async {
    final c = await _open(tester);
    await _tap(tester, '关联画廊插图');
    c.createBlankStory(title: 'Beta');
    c.gallery.complete();
    await _advance(tester);
    expect(find.textContaining('故事或正文已变更'), findsOneWidget);
    expect(c.activeStory.illustrations, isEmpty);
  }, variant: both);

  testWidgets(
    'Compact shelf filters in place and targets the original menu item after reorder',
    (tester) async {
      final c = await _open(tester, compact: true);
      final first = c.activeStory.id;
      final second = c.createBlankStory(title: 'Beta').id;
      c.toggleStoryPin(first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('故事书架'));
      await tester.pumpAndSettle();

      final alpha = find.byKey(ValueKey(first));
      final beta = find.byKey(ValueKey(second));
      final search = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(search, 'Beta');
      await tester.pumpAndSettle();
      expect(alpha, findsNothing);
      expect(beta, findsOneWidget);
      await tester.enterText(search, '');
      await tester.pumpAndSettle();
      await _tap(tester, '★ 星标');
      expect(alpha, findsOneWidget);
      expect(beta, findsNothing);
      c.toggleStoryPin(first);
      await tester.pumpAndSettle();
      expect(beta, findsOneWidget);
      c.toggleStoryPin(first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: alpha,
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await tester.pumpAndSettle();
      c.toggleStoryPin(first);
      c.toggleStoryPin(second);
      await tester.pumpAndSettle();
      await _tap(tester, '复制故事');
      expect(c.activeStory.title, 'Alpha (副本)');
    },
    variant: both,
  );
}
