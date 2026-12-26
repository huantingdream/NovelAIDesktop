import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/ai_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/character_prompts_panel.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _AiFixture extends AppController {
  _AiFixture() : super(storage: _Storage());

  @override
  Future<AiConvertResult> convertWithAi({
    required String input,
    required AiConvertMode mode,
    required AiStyle style,
    required AiSyntax syntax,
    required bool includeNegative,
    required bool splitCharacters,
  }) async => AiConvertResult(
    positive: 'sunset',
    negative: 'noise',
    roles: const [],
    summary: 'Result',
    model: 'test',
    elapsedMs: 1,
    sourceInput: input,
    createdAt: DateTime.utc(2026),
  );
}

Future<void> _contextMenu(WidgetTester tester, Finder target) async {
  if (DesktopPlatform.isMobile) {
    await tester.longPress(target);
  } else {
    await tester.tap(
      target,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
}

const _snippet = Snippet(
  id: 'a',
  name: 'Original',
  category: '画风',
  target: SnippetTarget.positive,
  content: 'portrait',
);
const _preset = Preset(id: 'a', name: 'Original', prompt: 'portrait');

Future<AppController> _showPanel(
  WidgetTester tester, {
  bool presets = false,
}) async {
  tester.view.physicalSize = const Size(800, 550);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = AppController(storage: _Storage());
  addTearDown(controller.dispose);
  if (presets) {
    controller.upsertPreset(_preset);
    controller.setLibraryTabIndex(2);
  } else {
    controller.upsertSnippet(_snippet);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => StudioLibraryPanel(controller: controller),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  const platforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
  });

  const allPlatforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  for (final presets in [false, true]) {
    testWidgets(
      '${presets ? 'Preset' : 'Snippet'} context menu stars the original without applying it',
      (tester) async {
        final c = await _showPanel(tester, presets: presets);
        if (!DesktopPlatform.isMobile) {
          tester.view.physicalSize = const Size(1150, 740);
          await tester.pumpAndSettle();
        }
        final config = c.config;
        await _contextMenu(tester, find.text('Original'));
        await tester.tap(find.textContaining('星标置顶').hitTestable());
        await tester.pumpAndSettle();
        expect(
          presets ? c.presets.single.pinned : c.snippets.single.pinned,
          isTrue,
        );
        expect(c.config, same(config));
        expect(tester.takeException(), isNull);
      },
      variant: allPlatforms,
    );
  }

  testWidgets(
    'AI result header lets users copy the negative prompt and keeps the positive text selectable',
    (tester) async {
      final c = _AiFixture()..setLibraryTabIndex(1);
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: StudioLibraryPanel(controller: c)),
        ),
      );
      await tester.enterText(find.byType(TextField).last, 'test');
      await tester.ensureVisible(find.text('生成提示词'));
      await tester.tap(find.text('生成提示词'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Result'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsOneWidget);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _contextMenu(tester, find.text('Result'));
      await tester.tap(find.text('复制反向提示词'));
      await tester.pumpAndSettle();
      expect(copied, 'noise');
    },
    variant: allPlatforms,
  );

  testWidgets('A rename can finish after resize removes the character panel', (
    tester,
  ) async {
    final c = AppController(storage: _Storage())..addCharacter();
    addTearDown(c.dispose);
    tester.view.physicalSize = const Size(1024, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: LayoutBuilder(
            builder: (_, box) => box.maxWidth >= 920
                ? SingleChildScrollView(
                    child: CharacterPromptsPanel(controller: c),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('重命名角色'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Renamed',
    );
    tester.view.physicalSize = const Size(880, 720);
    await tester.pumpAndSettle();
    expect(find.byType(CharacterPromptsPanel), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(c.config.characters.single.name, 'Renamed');
    expect(tester.takeException(), isNull);
  }, variant: platforms);

  testWidgets(
    'Category confirmation still works when the original panel is unmounted',
    (tester) async {
      final c = await _showPanel(tester);
      await tester.tap(find.byTooltip('管理分类与子分组'));
      await tester.pumpAndSettle();
      final remove = find.descendant(
        of: find.byKey(const ValueKey('cat-sort-画风')),
        matching: find.byTooltip('删除分类'),
      );
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();
      c.setLibraryTabIndex(2);
      await tester.pumpAndSettle();
      expect(find.byTooltip('管理分类与子分组'), findsNothing);
      await tester.tap(find.text('删除分类'));
      await tester.pumpAndSettle();
      expect(c.snippets.single.category, isEmpty);
      expect(find.byKey(const ValueKey('cat-sort-画风')), findsNothing);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );

  for (final presets in [false, true]) {
    testWidgets(
      '${presets ? 'Preset' : 'Snippet'} dialog can outlive its panel',
      (tester) async {
        final c = await _showPanel(tester, presets: presets);
        if (presets) {
          await tester.tap(find.byTooltip('保存当前为预设'));
        } else {
          await tester.tap(find.byTooltip('词块操作'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('编辑词块'));
        }
        await tester.pumpAndSettle();
        final name = find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .first;
        await tester.enterText(name, 'Saved');
        c.setLibraryTabIndex(presets ? 0 : 2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        if (presets) {
          expect(c.presets.map((p) => p.name), contains('Saved'));
        } else {
          expect(c.snippets.single.name, 'Saved');
        }
        expect(tester.takeException(), isNull);
      },
      variant: platforms,
    );
  }

  testWidgets('A stale category menu cannot filter by a deleted category', (
    tester,
  ) async {
    final c = await _showPanel(tester);
    await tester.tap(find.byTooltip('按分类快速筛选'));
    await tester.pumpAndSettle();
    c.deleteCategory('画风');
    await tester.pumpAndSettle();
    await tester.tap(find.text('画风').hitTestable());
    await tester.pumpAndSettle();
    expect(c.snippets.single.category, isEmpty);
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('画风 (0)'), findsNothing);
  }, variant: platforms);

  testWidgets('Removing a selected subgroup clears the hidden filter', (
    tester,
  ) async {
    final c = await _showPanel(tester);
    c.upsertSnippet(_snippet.copyWith(subgroup: 'Winter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('画风'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Winter'));
    await tester.pumpAndSettle();
    c.upsertSnippet(_snippet);
    await tester.pumpAndSettle();
    expect(find.text('Winter'), findsNothing);
    expect(find.text('Original'), findsOneWidget);
  }, variant: platforms);

  for (final presets in [false, true]) {
    testWidgets(
      '${presets ? 'Preset' : 'Snippet'} menu keeps its target after reordering',
      (tester) async {
        final c = await _showPanel(tester, presets: presets);
        await tester.tap(find.byTooltip(presets ? '更多套用方式' : '词块操作'));
        await tester.pumpAndSettle();
        if (presets) {
          c.upsertPreset(_preset.copyWith(id: 'b', name: 'New', pinned: true));
        } else {
          c.upsertSnippet(
            _snippet.copyWith(id: 'b', name: 'New', pinned: true),
          );
        }
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('New')).dy,
          lessThan(tester.getTopLeft(find.text('Original')).dy),
        );
        await tester.tap(find.text(presets ? '删除预设' : '删除词块'));
        await tester.pumpAndSettle();
        expect(presets ? c.presets.single.id : c.snippets.single.id, 'b');
        expect(tester.takeException(), isNull);
      },
      variant: platforms,
    );
  }

  for (final removed in [false, true]) {
    testWidgets(
      'Short snippet sheet handles ${removed ? 'removal' : 'reordering'}',
      (tester) async {
        final c = await _showPanel(tester);
        await tester.longPress(find.text('Original'));
        await tester.pumpAndSettle();
        c.upsertSnippet(_snippet.copyWith(id: 'b', name: 'New', pinned: true));
        if (removed) c.deleteSnippet('a');
        await tester.pumpAndSettle();
        final action = find.text('删除词块');
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action.hitTestable());
        await tester.pumpAndSettle();
        expect(c.snippets.single.id, 'b');
        expect(tester.takeException(), isNull);
      },
      variant: platforms,
    );
  }
}
