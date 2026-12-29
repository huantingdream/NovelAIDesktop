import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/prompt_tools.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/studio_library_panel.dart';
import 'package:novel_ai_desktop/shared/widgets/category_browser_dialog.dart';

class _MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
  });

  group('SnippetCategory smart defaults & JSON compatibility', () {
    test(
      'assigns smart defaults across base, negative, and character targets',
      () {
        for (final name in [
          '画风',
          '质量词',
          '场景',
          '露骨度',
          '时刻进程（Base）',
          '多人（Base）',
        ]) {
          final cat = SnippetCategory(
            name: name,
            target: SnippetTarget.positive,
          );
          expect(cat.selectionMode, CategorySelectionMode.single, reason: name);
          expect(cat.singleCharacter, isFalse, reason: name);
          expect(cat.toJson(), {'name': name, 'target': 'positive'});
        }

        for (final name in ['光影', '氛围', '镜头构图', '细节']) {
          final cat = SnippetCategory(
            name: name,
            target: SnippetTarget.positive,
          );
          expect(cat.selectionMode, CategorySelectionMode.toggle, reason: name);
          expect(cat.toJson(), {'name': name, 'target': 'positive'});
        }

        for (final name in ['反向词', '负面词']) {
          final cat = SnippetCategory(
            name: name,
            target: SnippetTarget.negative,
          );
          expect(cat.selectionMode, CategorySelectionMode.toggle, reason: name);
          expect(cat.toJson(), {'name': name, 'target': 'negative'});
        }

        for (final name in ['体型', '姿势']) {
          final cat = SnippetCategory(
            name: name,
            target: SnippetTarget.character,
          );
          expect(cat.selectionMode, CategorySelectionMode.single, reason: name);
          expect(cat.singleCharacter, isFalse, reason: name);
          expect(cat.toJson(), {'name': name, 'target': 'character'});
        }

        for (final name in ['服装', '发型', '表情', '状态', '属性', '道具玩法', '题材玩法']) {
          final cat = SnippetCategory(
            name: name,
            target: SnippetTarget.character,
          );
          expect(cat.selectionMode, CategorySelectionMode.toggle, reason: name);
          expect(cat.singleCharacter, isFalse, reason: name);
          expect(cat.toJson(), {'name': name, 'target': 'character'});
        }

        const maleDedicated = SnippetCategory(
          name: '男性（单独角色框）',
          target: SnippetTarget.character,
        );
        expect(maleDedicated.singleCharacter, isTrue);
        expect(maleDedicated.dedicatedCharacterSlot, isTrue);
        expect(maleDedicated.selectionMode, CategorySelectionMode.single);
        expect(maleDedicated.toJson(), {
          'name': '男性（单独角色框）',
          'target': 'character',
        });

        const custom = SnippetCategory(
          name: '自定义杂项',
          target: SnippetTarget.positive,
        );
        expect(custom.selectionMode, CategorySelectionMode.append);
        expect(custom.toJson(), {'name': '自定义杂项', 'target': 'positive'});

        const charNeg = SnippetCategory(
          name: '角色负面',
          target: SnippetTarget.characterNegative,
        );
        expect(charNeg.selectionMode, CategorySelectionMode.toggle);
        expect(charNeg.toJson(), {
          'name': '角色负面',
          'target': 'characterNegative',
        });
      },
    );

    test('preserves overridden modes across JSON round-trip and renames', () {
      const style = SnippetCategory(name: '画风', target: SnippetTarget.positive);
      final renamed = style.copyWith(name: 'My Style');
      expect(renamed.toJson(), {
        'name': 'My Style',
        'target': 'positive',
        'selectionMode': 'single',
      });
      expect(
        SnippetCategory.fromJson(renamed.toJson()).selectionMode,
        CategorySelectionMode.single,
      );

      final overridden = style.copyWith(
        selectionMode: CategorySelectionMode.append,
      );
      expect(overridden.toJson(), {
        'name': '画风',
        'target': 'positive',
        'selectionMode': 'append',
      });
      expect(
        SnippetCategory.fromJson(overridden.toJson()).selectionMode,
        CategorySelectionMode.append,
      );

      const lead = SnippetCategory(name: '角色', target: SnippetTarget.character);
      final promoted = lead.copyWith(dedicatedCharacterSlot: true);
      expect(promoted.toJson(), {
        'name': '角色',
        'target': 'character',
        'dedicatedCharacterSlot': true,
      });
      expect(
        SnippetCategory.fromJson(promoted.toJson()).dedicatedCharacterSlot,
        isTrue,
      );

      final disabledLead = lead.copyWith(singleCharacter: false);
      expect(disabledLead.dedicatedCharacterSlot, isFalse);
      expect(disabledLead.selectionMode, CategorySelectionMode.append);
      expect(disabledLead.toJson(), {
        'name': '角色',
        'target': 'character',
        'singleCharacter': false,
      });
    });
  });

  group('PromptTools segment helpers', () {
    test('matches, removes, and replaces only on prompt boundaries', () {
      const prompt = 'cat ears, cat, concat, blurry';
      expect(PromptTools.containsPromptSegment(prompt, 'cat'), isTrue);
      expect(PromptTools.containsPromptSegment(prompt, 'ear'), isFalse);
      expect(PromptTools.containsPromptSegment(prompt, 'cat ears'), isTrue);

      final removedMid = PromptTools.removePromptSegment(prompt, 'cat');
      expect(removedMid, 'cat ears, concat, blurry');

      final removedFirst = PromptTools.removePromptSegment(
        'lowres,\nbad anatomy,\nwatermark',
        'lowres',
      );
      expect(removedFirst, 'bad anatomy,\nwatermark');

      final removedLast = PromptTools.removePromptSegment(
        'lowres,\nbad anatomy',
        'bad anatomy',
      );
      expect(removedLast, 'lowres');

      final replaced = PromptTools.replacePromptSegment(prompt, 'cat', 'dog');
      expect(replaced, 'cat ears, dog, concat, blurry');

      expect(PromptTools.removePromptSegment('only_tag', 'only_tag'), isEmpty);
    });
  });

  group('AppController smart selection & dedicated slots', () {
    test('base positive single replaces in place, toggles off, and drag does not deselect', () {
      final c = AppController(storage: _MemoryStorage());
      addTearDown(c.dispose);
      const s1 = Snippet(
        id: 'style1',
        name: 'Anime',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'anime style',
      );
      const s2 = Snippet(
        id: 'style2',
        name: 'Oil',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'oil painting',
      );
      const tail = Snippet(
        id: 'tail',
        name: 'Details',
        category: '细节',
        target: SnippetTarget.positive,
        content: 'sparkle',
      );
      c.upsertSnippet(s1);
      c.upsertSnippet(s2);
      c.upsertSnippet(tail);

      c.applySnippetsToStudio(items: [s1], replace: false, allowToggle: true);
      c.applySnippetsToStudio(items: [tail], replace: false, allowToggle: true);
      expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['style1', 'tail']);

      c.applySnippetsToStudio(items: [s2], replace: false, allowToggle: true);
      expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['style2', 'tail']);

      // Drag (allowToggle: false) never duplicates or removes active single item.
      c.applySnippetsToStudio(items: [s2], replace: false);
      expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['style2', 'tail']);

      // Tap again removes it.
      c.applySnippetsToStudio(items: [s2], replace: false, allowToggle: true);
      expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['tail']);
    });

    test(
      'base positive toggle stacks without duplicates and supports undo',
      () {
        final c = AppController(storage: _MemoryStorage());
        addTearDown(c.dispose);
        const light1 = Snippet(
          id: 'l1',
          name: 'Sunlight',
          category: '光影',
          target: SnippetTarget.positive,
          content: 'sunlight',
        );
        const light2 = Snippet(
          id: 'l2',
          name: 'Rim light',
          category: '光影',
          target: SnippetTarget.positive,
          content: 'rim light',
        );
        c.upsertSnippet(light1);
        c.upsertSnippet(light2);

        c.applySnippetsToStudio(
          items: [light1],
          replace: false,
          allowToggle: true,
        );
        c.applySnippetsToStudio(
          items: [light2],
          replace: false,
          allowToggle: true,
        );
        expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['l1', 'l2']);

        // Toggle off first.
        c.applySnippetsToStudio(
          items: [light1],
          replace: false,
          allowToggle: true,
        );
        expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['l2']);

        c.undoStudioChange();
        expect(c.promptBlocks.map((b) => b.sourceSnippetId), ['l1', 'l2']);
      },
    );

    test('base negative toggle and single mode respect segment boundaries', () {
      final c = AppController(storage: _MemoryStorage());
      addTearDown(c.dispose);
      c.addCategory(
        const SnippetCategory(
          name: '露骨度反向',
          target: SnippetTarget.negative,
          selectionMode: CategorySelectionMode.single,
        ),
      );
      const negA = Snippet(
        id: 'n1',
        name: 'General',
        category: '反向词',
        target: SnippetTarget.negative,
        content: 'lowres, bad anatomy',
      );
      const negB = Snippet(
        id: 'n2',
        name: 'Anti-censor',
        category: '反向词',
        target: SnippetTarget.negative,
        content: 'censored, mosaic',
      );
      const s1 = Snippet(
        id: 'sn1',
        name: 'Mode A',
        category: '露骨度反向',
        target: SnippetTarget.negative,
        content: 'bar censor',
      );
      const s2 = Snippet(
        id: 'sn2',
        name: 'Mode B',
        category: '露骨度反向',
        target: SnippetTarget.negative,
        content: 'light censor',
      );
      for (final s in [negA, negB, s1, s2]) {
        c.upsertSnippet(s);
      }

      c.applySnippetsToStudio(items: [negA], replace: false, allowToggle: true);
      c.applySnippetsToStudio(items: [negB], replace: false, allowToggle: true);
      c.applySnippetsToStudio(items: [negB], replace: false);
      expect(c.config.negativePrompt, 'lowres, bad anatomy,\ncensored, mosaic');

      c.applySnippetsToStudio(items: [s1], replace: false, allowToggle: true);
      c.applySnippetsToStudio(items: [s2], replace: false, allowToggle: true);
      expect(
        c.config.negativePrompt,
        'lowres, bad anatomy,\ncensored, mosaic,\nlight censor',
      );

      c.applySnippetsToStudio(items: [negA], replace: false, allowToggle: true);
      expect(c.config.negativePrompt, 'censored, mosaic,\nlight censor');
    });

    test(
      'character pose/body single and outfit toggle keep master role intact',
      () {
        final c = AppController(storage: _MemoryStorage());
        addTearDown(c.dispose);
        const hero = Snippet(
          id: 'hero',
          name: '斯卡蒂',
          category: '角色',
          target: SnippetTarget.character,
          content: 'skadi',
        );
        const pose1 = Snippet(
          id: 'p1',
          name: 'Standing',
          category: '姿势',
          target: SnippetTarget.character,
          content: 'standing',
        );
        const pose2 = Snippet(
          id: 'p2',
          name: 'Sitting',
          category: '姿势',
          target: SnippetTarget.character,
          content: 'sitting',
        );
        const outfit1 = Snippet(
          id: 'o1',
          name: 'Dress',
          category: '服装',
          target: SnippetTarget.character,
          content: 'white dress',
        );
        const outfit2 = Snippet(
          id: 'o2',
          name: 'Open coat',
          category: '服装',
          target: SnippetTarget.character,
          content: 'open coat',
        );
        for (final s in [hero, pose1, pose2, outfit1, outfit2]) {
          c.upsertSnippet(s);
        }

        c.applySnippetsToStudio(
          items: [hero],
          replace: false,
          allowToggle: true,
        );
        c.applySnippetsToStudio(
          items: [pose1],
          replace: false,
          allowToggle: true,
        );
        c.applySnippetsToStudio(
          items: [outfit1],
          replace: false,
          allowToggle: true,
        );
        c.applySnippetsToStudio(
          items: [outfit2],
          replace: false,
          allowToggle: true,
        );
        expect(c.characterPromptBlocks(0).map((b) => b.sourceSnippetId), [
          'hero',
          'p1',
          'o1',
          'o2',
        ]);

        // Switching pose replaces only pose1, keeps hero & outfits.
        c.applySnippetsToStudio(
          items: [pose2],
          replace: false,
          allowToggle: true,
        );
        expect(c.characterPromptBlocks(0).map((b) => b.sourceSnippetId), [
          'hero',
          'p2',
          'o1',
          'o2',
        ]);

        // Toggling off outfit1 keeps everything else.
        c.applySnippetsToStudio(
          items: [outfit1],
          replace: false,
          allowToggle: true,
        );
        expect(c.characterPromptBlocks(0).map((b) => b.sourceSnippetId), [
          'hero',
          'p2',
          'o2',
        ]);
      },
    );

    test('dedicated character slot routes male archetype to its own slot', () {
      final c = AppController(storage: _MemoryStorage());
      addTearDown(c.dispose);
      const hero = Snippet(
        id: 'skadi',
        name: '斯卡蒂',
        category: '角色',
        target: SnippetTarget.character,
        content: 'skadi',
      );
      const suit = Snippet(
        id: 'suit',
        name: '西装男',
        category: '男性（单独角色框）',
        target: SnippetTarget.character,
        content: '1boy, suit',
      );
      const muscle = Snippet(
        id: 'muscle',
        name: '肌肉男',
        category: '男性（单独角色框）',
        target: SnippetTarget.character,
        content: '1boy, muscular',
      );
      for (final s in [hero, suit, muscle]) {
        c.upsertSnippet(s);
      }

      c.applySnippetsToStudio(
        items: [hero],
        replace: false,
        allowToggle: true,
        allowDedicatedSlot: true,
      );
      expect(c.config.characters, hasLength(1));
      expect(c.characterMasterId(0), 'skadi');

      // Clicking 西装男 while Role #1 holds 斯卡蒂 creates Role #2.
      final slot = c.applySnippetsToStudio(
        items: [suit],
        replace: false,
        allowToggle: true,
        allowDedicatedSlot: true,
      );
      expect(slot, 1);
      expect(c.config.characters, hasLength(2));
      expect(c.characterMasterId(0), 'skadi');
      expect(c.characterMasterId(1), 'suit');

      // Clicking 肌肉男 reuses Role #2 instead of creating Role #3.
      final slot2 = c.applySnippetsToStudio(
        items: [muscle],
        replace: false,
        allowToggle: true,
        allowDedicatedSlot: true,
      );
      expect(slot2, 1);
      expect(c.config.characters, hasLength(2));
      expect(c.characterMasterId(0), 'skadi');
      expect(c.characterMasterId(1), 'muscle');

      // Clicking 肌肉男 again deselects it from Role #2.
      final slot3 = c.applySnippetsToStudio(
        items: [muscle],
        replace: false,
        allowToggle: true,
        allowDedicatedSlot: true,
      );
      expect(slot3, 1);
      expect(c.characterMasterId(1), isNull);
      expect(c.characterMasterId(0), 'skadi');

      // Explicit drop onto Role #1 (allowDedicatedSlot: false) still targets Role #1.
      final explicit = c.applySnippetsToStudio(
        items: [suit],
        targetCharacterIndex: 0,
        replace: false,
        allowDedicatedSlot: false,
      );
      expect(explicit, 0);
      expect(c.characterMasterId(0), 'suit');
    });
  });

  group('Drive sync category mode conflict detection', () {
    test(
      'detects conflict when selectionMode or dedicatedCharacterSlot differs',
      () {
        final storage = StorageService();
        const base = SnippetCategory(
          name: '自定义分类',
          target: SnippetTarget.positive,
          selectionMode: CategorySelectionMode.append,
        );
        final local = AppPersistedState(
          drive: const GoogleDriveConfig(syncConfig: true),
          categories: [
            base.copyWith(
              subgroups: const ['A'],
              selectionMode: CategorySelectionMode.single,
            ),
          ],
          categoryUpdatedAt: const {'自定义分类': 200},
        );
        final remote = AppPersistedState(
          drive: const GoogleDriveConfig(syncConfig: true),
          categories: [
            base.copyWith(
              subgroups: const ['B'],
              selectionMode: CategorySelectionMode.toggle,
            ),
          ],
          categoryUpdatedAt: const {'自定义分类': 250},
        );
        final plan = DriveSyncPlan(storage, [
          storage.buildPortableBackupJson(remote),
        ]);
        final result = plan.resolve(local, DriveConflictPolicy.ask);
        expect(result.details.where((c) => c.kind == 'category'), hasLength(1));
      },
    );
  });

  testWidgets(
    'StudioLibraryPanel highlights active toggle/single/dedicated snippets without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = DesktopPlatform.isMobile
          ? const Size(320, 740)
          : const Size(420, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final c = AppController(storage: _MemoryStorage());
      addTearDown(c.dispose);
      const hero = Snippet(
        id: 'skadi',
        name: '斯卡蒂',
        category: '角色',
        target: SnippetTarget.character,
        content: 'skadi',
      );
      const suit = Snippet(
        id: 'suit',
        name: '西装男',
        category: '男性（单独角色框）',
        target: SnippetTarget.character,
        content: '1boy, suit',
      );
      const style = Snippet(
        id: 'style1',
        name: '清透画风',
        category: '画风',
        target: SnippetTarget.positive,
        content: 'clean anime',
      );
      for (final s in [hero, suit, style]) {
        c.upsertSnippet(s);
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => StudioLibraryPanel(controller: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('斯卡蒂').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('selected-character-skadi')),
        findsOneWidget,
      );
      expect(find.text('已选角色'), findsOneWidget);

      await tester.tap(find.text('西装男').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('selected-character-suit')),
        findsOneWidget,
      );
      expect(find.text('已选 #2'), findsOneWidget);

      await tester.tap(find.text('清透画风').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('selected-snippet-style1')),
        findsOneWidget,
      );
      expect(find.text('已选'), findsOneWidget);

      await tester.tap(find.text('清透画风').hitTestable());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('selected-snippet-style1')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'StudioLibraryPanel distinguishes special categories with mode badges on desktop and 320px mobile',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = DesktopPlatform.isMobile
          ? const Size(320, 740)
          : const Size(420, 820);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final c = AppController(storage: _MemoryStorage());
      addTearDown(c.dispose);
      for (final cat in const [
        SnippetCategory(name: '角色', target: SnippetTarget.character),
        SnippetCategory(name: '男性（单独角色框）', target: SnippetTarget.character),
        SnippetCategory(name: '画风', target: SnippetTarget.positive),
        SnippetCategory(name: '反向词', target: SnippetTarget.negative),
        SnippetCategory(name: '杂项备注', target: SnippetTarget.positive),
      ]) {
        c.addCategory(cat);
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => StudioLibraryPanel(controller: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open the category directory dialog (2-pane on desktop, tree on mobile).
      await tester.tap(find.byTooltip('按分类快速筛选'));
      await tester.pumpAndSettle();

      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      final dialogScroll = find
          .descendant(of: dialog, matching: find.byType(ListView))
          .first;

      Future<Finder> scrollDialogTo(String label) async {
        final target = find.descendant(of: dialog, matching: find.text(label));
        for (var i = 0; i < 12 && target.evaluate().isEmpty; i++) {
          await tester.drag(dialogScroll, const Offset(0, -180));
          await tester.pumpAndSettle();
        }
        expect(target, findsWidgets, reason: 'Expected "$label" in dialog');
        return target;
      }

      for (final label in ['单选', '独立框']) {
        await scrollDialogTo(label);
      }
      expect(
        categoryModeBadge(
          const SnippetCategory(name: '画风', target: SnippetTarget.positive),
          true,
        ).color,
        snippetTargetColor(SnippetTarget.positive),
      );
      expect(
        categoryModeBadge(
          const SnippetCategory(name: '姿势', target: SnippetTarget.character),
          true,
        ).color,
        snippetTargetColor(SnippetTarget.character),
      );
      expect(
        categoryModeBadge(
          const SnippetCategory(name: '角色', target: SnippetTarget.character),
          true,
        ).color,
        snippetTargetColor(SnippetTarget.character),
      );
      expect(
        categoryModeBadge(
          const SnippetCategory(
            name: '男性（单独角色框）',
            target: SnippetTarget.character,
          ),
          true,
        ).color,
        snippetTargetColor(SnippetTarget.character),
      );
      for (final legendLabel in ['基础正向', '基础反向', '人物正向', '人物反向']) {
        expect(
          find.descendant(of: dialog, matching: find.text(legendLabel)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: dialog, matching: find.textContaining('单选：切换自动替换')),
        findsOneWidget,
      );

      // Multi-select (反向词) and ordinary append (杂项备注) rows stay clean without badges.
      final negText = await scrollDialogTo('反向词');
      final negRow = find
          .ancestor(of: negText.first, matching: find.byType(Row))
          .first;
      expect(
        find.descendant(of: negRow, matching: find.text('开关')),
        findsNothing,
      );
      expect(
        find.descendant(of: negRow, matching: find.text('多选')),
        findsNothing,
      );

      final ordinaryText = await scrollDialogTo('杂项备注');
      final ordinaryRow = find
          .ancestor(of: ordinaryText.first, matching: find.byType(Row))
          .first;
      expect(
        find.descendant(of: ordinaryRow, matching: find.text('追加')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );
}
