import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kSecondaryMouseButton;
import 'package:flutter/services.dart'
    show FontLoader, rootBundle, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/studio/character_prompts_panel.dart';
import 'package:novel_ai_desktop/features/studio/prompt_blocks_editor.dart';

class _Memory extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

const _all = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
  TargetPlatform.iOS,
});

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

Future<AppController> _show(WidgetTester tester, {bool roles = false}) async {
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(320, 760)
      : const Size(900, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = AppController(storage: _Memory());
  addTearDown(c.dispose);
  if (roles) {
    c.addCharacter();
    c.addCharacter();
    c.updateCharacter(0, const CharacterPrompt(name: 'Alice'));
    c.updateCharacter(1, const CharacterPrompt(name: 'Bob'));
    c.addCharacterPromptBlock(
      0,
      title: 'Outfit',
      content: 'dress',
      weight: 1.5,
    );
  } else {
    c.addPromptBlock(title: 'Scene', content: 'sky', weight: 1.5);
    c.addPromptBlock(title: 'Light', content: 'sun');
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => roles
                ? CharacterPromptsPanel(controller: c)
                : PromptBlocksEditor(controller: c),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

// An open editor also contains the title as editable text.
Finder _title(String label) =>
    find.byWidgetPredicate((w) => w is Text && w.data == label);

Finder get _blockFields => find.descendant(
  of: find.byType(PromptBlocksList),
  matching: find.byType(TextField),
);

List<String> _values(WidgetTester tester) => [
  for (final field in tester.widgetList<TextField>(_blockFields))
    field.controller!.text,
];

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<TestGesture> _hover(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: tester.getCenter(target));
  addTearDown(mouse.removePointer);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  return mouse;
}

Future<void> _menu(WidgetTester tester, Finder target) async {
  final point = tester.getCenter(target.first);
  await _openAt(tester, point);
}

Future<void> _openAt(WidgetTester tester, Offset point) async {
  if (DesktopPlatform.isMobile) {
    await tester.longPressAt(point);
  } else {
    await tester.tapAt(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  }
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(PopupMenuItem<String>, name));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _dialog(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(of: find.byType(AlertDialog), matching: find.text(name)),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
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
  testWidgets(
    'Hovering anywhere on a chip previews the latest content without editing',
    (tester) async {
      final c = await _show(tester);
      final scene = tester.getCenter(_title('Scene'));
      final light = tester.getCenter(_title('Light'));
      final mouse = await _hover(tester, find.text('×1.5'));
      expect(find.text('sky'), findsOneWidget);
      expect(_blockFields, findsNothing);
      await mouse.moveTo(light);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('sky'), findsNothing);
      expect(find.text('sun'), findsOneWidget);
      expect(_blockFields, findsNothing);
      await mouse.down(light);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(_title('sun'), findsNothing);
      expect(_values(tester), ['Light', 'sun']);
      await tester.enterText(_blockFields.last, 'dusk,\nsoft shadows');
      await tester.pumpAndSettle();
      await mouse.moveTo(scene);
      await _tap(tester, find.byTooltip('收起编辑器'));
      await mouse.moveTo(light);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('dusk,\nsoft shadows'), findsOneWidget);
      await mouse.moveTo(const Offset(740, 700));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('dusk,\nsoft shadows'), findsNothing);
      expect(c.promptBlocks.last.content, 'dusk,\nsoft shadows');
      expect(_blockFields, findsNothing);
    },
    variant: _desktop,
  );

  testWidgets('A short preview lets the pointer reach a chip in the next row', (
    tester,
  ) async {
    final c = await _show(tester);
    tester.view.physicalSize = const Size(320, 400);
    const name = 'Another block on a new row';
    c.addPromptBlock(title: name);
    await tester.pumpAndSettle();
    final next = tester.getTopLeft(_title(name)) + const Offset(5, 5);
    final mouse = await _hover(tester, _title('Scene'));
    expect(find.text('sky'), findsOneWidget);
    final preview = find.descendant(
      of: find.byType(PromptBlocksList),
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getRect(preview).contains(next), isTrue);
    await mouse.moveTo(next);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('sky'), findsNothing);
    expect(find.text('暂无提示词'), findsOneWidget);
    c.setLanguage(AppLanguage.en);
    await tester.pumpAndSettle();
    expect(find.text('No prompt yet'), findsOneWidget);
    expect(_blockFields, findsNothing);
  }, variant: _desktop);

  testWidgets(
    'Long character previews scroll independently without selecting the role',
    (tester) async {
      final c = await _show(tester, roles: true);
      final b = c.characterPromptBlocks(0).single;
      final content = List.generate(
        80,
        (i) => 'line $i, long dress',
      ).join('\n');
      c.updateCharacterPromptBlock(
        0,
        b.id,
        b.copyWith(content: content, muted: true),
      );
      await tester.pumpAndSettle();
      final chip = tester.getRect(_title('Outfit'));
      final mouse = await _hover(tester, _title('Outfit'));
      final body = find.text(content);
      expect(body, findsOneWidget);
      final before = tester.getTopLeft(body);
      final point = before + const Offset(12, 12);
      await mouse.moveTo(point);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.sendEventToBinding(
        PointerScrollEvent(position: point, scrollDelta: const Offset(0, 150)),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(body).dy, lessThan(before.dy));
      expect(tester.getRect(_title('Outfit').first), chip);
      expect(_blockFields, findsNothing);
      expect(c.activeCharacterIndex, 1);
      expect(c.characterPromptBlocks(0).single.muted, isTrue);
    },
    variant: _desktop,
  );

  testWidgets(
    'Only titles and custom weights show until a single editor is opened',
    (tester) async {
      final c = await _show(tester);
      expect(_blockFields, findsNothing);
      expect(find.text('sky'), findsNothing);
      expect(find.text('sun'), findsNothing);
      expect(find.text('×1.5'), findsOneWidget);
      expect(find.text('×1.0'), findsNothing);
      final grips = find.byIcon(Icons.drag_indicator_rounded);
      expect(grips, findsNWidgets(2));
      expect(tester.getCenter(grips.first).dy, tester.getCenter(grips.last).dy);

      await _tap(tester, _title('Scene'));
      expect(_values(tester), ['Scene', 'sky']);
      await tester.enterText(_blockFields.last, 'stars');
      await tester.pumpAndSettle();
      await _tap(tester, _title('Light'));
      expect(_values(tester), ['Light', 'sun']);
      await _tap(tester, _title('Light'));
      expect(_blockFields, findsNothing);
      await _tap(tester, _title('Scene'));
      expect(_values(tester), ['Scene', 'stars']);
      await _tap(tester, find.byTooltip('收起编辑器'));
      expect(_blockFields, findsNothing);
      expect(c.promptBlocks.first.content, 'stars');
    },
    variant: _all,
  );

  testWidgets(
    'Long titles wrap across a short dock and opening reveals the editor',
    (tester) async {
      final c = await _show(tester);
      tester.view.physicalSize = const Size(320, 160);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      c.addPromptBlock(title: '  ');
      for (var i = 0; i < 8; i++) {
        c.addPromptBlock(title: 'Long block name that needs truncation $i');
      }
      await tester.pumpAndSettle();
      expect(_blockFields, findsNothing);
      expect(_title('未命名'), findsOneWidget);
      expect(
        tester.getTopLeft(_title('Long block name that needs truncation 7')).dy,
        greaterThan(160),
      );
      await tester.tap(_title('Scene'));
      await tester.pumpAndSettle();
      expect(_blockFields.hitTestable(), findsNWidgets(2));
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(_title('Untitled'), findsOneWidget);
      expect(_values(tester), ['Scene', 'sky']);
      await _tap(tester, find.byTooltip('Collapse editor'));
      expect(_blockFields, findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _all,
  );

  testWidgets(
    'Edited character chips retain their title and switch without mixing',
    (tester) async {
      final c = await _show(tester, roles: true);
      const master = Snippet(
        id: 'first',
        name: 'First',
        category: '角色词',
        target: SnippetTarget.character,
        content: 'red hair',
      );
      c.applySnippetsToStudio(
        items: [master],
        targetCharacterIndex: 0,
        replace: false,
      );
      await tester.pumpAndSettle();
      expect(_blockFields, findsNothing);
      await _tap(tester, _title('First'));
      await tester.enterText(_blockFields.last, 'curly red hair');
      await tester.pumpAndSettle();
      expect(_title('First'), findsOneWidget);
      expect(c.characterMasterId(0), master.id);
      c.applySnippetsToStudio(
        items: [
          master.copyWith(id: 'second', name: 'Second', content: 'blue hair'),
        ],
        targetCharacterIndex: 0,
        replace: false,
      );
      await tester.pumpAndSettle();
      expect(_blockFields, findsNothing);
      expect(_title('First'), findsNothing);
      expect(_title('Second'), findsOneWidget);
      expect(c.config.characters.first.prompt, '1.5::dress::,\nblue hair');
      c.undoStudioChange();
      await tester.pumpAndSettle();
      expect(_blockFields, findsNothing);
      await _tap(tester, _title('First'));
      expect(_values(tester), ['First', 'curly red hair']);
    },
    variant: _all,
  );

  testWidgets(
    'Adding a block opens the new empty editor instead of the previous one',
    (tester) async {
      final c = await _show(tester);
      await _tap(tester, _title('Scene'));
      await _tap(tester, find.text('添加积木块'));
      expect(c.promptBlocks, hasLength(3));
      expect(_values(tester), [c.promptBlocks.last.title, '']);
      await tester.enterText(_blockFields.last, 'snow');
      await tester.pumpAndSettle();
      expect(c.promptBlocks.last.content, 'snow');
      expect(c.promptBlocks.first.content, 'sky');
    },
    variant: _all,
  );

  testWidgets(
    'Creating the first block on another character opens an independent editor',
    (tester) async {
      final c = await _show(tester, roles: true);
      expect(_blockFields, findsNothing);
      await _tap(tester, _title('Outfit'));
      await _tap(tester, find.text('新建积木块'));
      final newTitle = c.characterPromptBlocks(1).single.title;
      expect(_values(tester), ['Outfit', 'dress', newTitle, '']);
      await tester.enterText(_blockFields.last, 'hat');
      await tester.pumpAndSettle();
      await _tap(tester, _title('Outfit'));
      expect(_values(tester), [newTitle, 'hat']);
      expect(c.characterPromptBlocks(0).single.content, 'dress');
      expect(c.config.characters.last.prompt, 'hat');
    },
    variant: _all,
  );

  testWidgets(
    'Role remove buttons stay at the right edge across names, focus and widths',
    (tester) async {
      final c = await _show(tester, roles: true);
      c.updateCharacter(
        1,
        c.config.characters[1].copyWith(name: 'Long role name ' * 12),
      );
      for (final width in [900.0, 320.0]) {
        tester.view.physicalSize = Size(width, 820);
        for (final active in [0, 1]) {
          c.selectActiveCharacter(active);
          await tester.pumpAndSettle();
          final centers = <double>[];
          for (var i = 0; i < 2; i++) {
            final card = find.byKey(ValueKey('role-$i-2'));
            final remove = find.descendant(
              of: card,
              matching: find.widgetWithIcon(IconButton, Icons.close_rounded),
            );
            expect(
              tester.getRect(card).right - tester.getRect(remove).right,
              closeTo(12, 0.1),
            );
            centers.add(tester.getCenter(remove).dx);
          }
          expect(centers.first, centers.last);
          expect(tester.takeException(), isNull);
        }
      }
    },
    variant: _desktop,
  );

  testWidgets(
    'role header selects, renames and checks identity before removal',
    (tester) async {
      final c = await _show(tester, roles: true);
      await _menu(tester, find.text('Alice'));
      expect(c.activeCharacterIndex, 1);
      await _choose(tester, '设为写入目标');
      expect(c.activeCharacterIndex, 0);
      await _menu(tester, find.text('Alice'));
      await _choose(tester, '重命名角色');
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Ann',
      );
      await _dialog(tester, '保存');
      expect(c.config.characters.first.name, 'Ann');
      await _menu(tester, find.text('Ann'));
      await _choose(tester, '移除角色');
      c.updateCharacter(0, const CharacterPrompt(name: 'Replacement'));
      await tester.pumpAndSettle();
      await _dialog(tester, '移除角色');
      expect(c.config.characters.first.name, 'Replacement');
      await _menu(tester, find.text('Bob'));
      await _choose(tester, '移除角色');
      await _dialog(tester, '移除角色');
      expect(c.config.characters.single.name, 'Replacement');
    },
    variant: _all,
  );

  testWidgets(
    'nested block menu copies the weighted text without changing target',
    (tester) async {
      final c = await _show(tester, roles: true);
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _menu(tester, find.text('Outfit'));
      await _choose(tester, '带权重复制');
      expect(copied, '1.5::dress::');
      expect(c.activeCharacterIndex, 1);
      await _menu(tester, find.text('Outfit'));
      await _choose(tester, '静音');
      expect(c.characterPromptBlocks(0).single.muted, isTrue);
      expect(c.characterPromptBlocks(1), isEmpty);
      expect(c.activeCharacterIndex, 1);
    },
    variant: _all,
  );

  testWidgets('removing a working block is immediate and undoable', (
    tester,
  ) async {
    final c = await _show(tester);
    await _menu(tester, find.text('Scene'));
    await _choose(tester, '删除积木块');
    expect(find.byType(AlertDialog), findsNothing);
    expect(c.promptBlocks.single.title, 'Light');
    c.undoStudioChange();
    await tester.pumpAndSettle();
    expect(c.promptBlocks.first.title, 'Scene');
    expect(c.promptBlocks, hasLength(2));
  }, variant: _all);

  testWidgets('the toolbar menu and drag keep editing the same block', (
    tester,
  ) async {
    final c = await _show(tester);
    await _tap(tester, _title('Scene'));
    final title = tester.getRect(find.byType(TextField).first);
    // Wide cards have a gap between the collapse button and title. On a phone the
    // weight controls move to their own row with empty space on the left.
    final point = DesktopPlatform.isMobile
        ? Offset(
            (tester.getRect(find.byIcon(Icons.chevron_right_rounded)).right +
                    tester.getRect(find.byIcon(Icons.remove).first).left) /
                2,
            tester.getCenter(find.byIcon(Icons.add).first).dy,
          )
        : title.centerLeft - const Offset(1, 0);
    await _openAt(tester, point);
    await _choose(tester, '静音');
    expect(c.promptBlocks.first.muted, isTrue);
    final grips = find.byIcon(Icons.drag_indicator_rounded);
    final start = tester.getCenter(grips.first);
    final end =
        tester.getRect(_title('Light')).centerRight - const Offset(2, 0);
    final drag = await tester.startGesture(
      start,
      kind: DesktopPlatform.isMobile
          ? PointerDeviceKind.touch
          : PointerDeviceKind.mouse,
    );
    await tester.pump();
    for (var i = 1; i <= 10; i++) {
      await drag.moveTo(Offset.lerp(start, end, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('sun'), findsNothing);
    await drag.up();
    await tester.pumpAndSettle();
    expect(c.promptBlocks.last.title, 'Scene');
    expect(c.promptBlocks.last.muted, isTrue);
    expect(_values(tester), ['Scene', 'sky']);
    await tester.enterText(_blockFields.last, 'clouds');
    await tester.pumpAndSettle();
    expect(c.promptBlocks.first.content, 'sun');
    expect(c.promptBlocks.last.content, 'clouds');
    expect(find.text('带权重复制'), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: _all);

  testWidgets(
    'closing a character card while its menu is open cancels the action',
    (tester) async {
      final c = await _show(tester, roles: true);
      await _menu(tester, find.text('Alice'));
      c.removeCharacter(0);
      await tester.pumpAndSettle();
      await _choose(tester, '移除角色');
      expect(find.byType(AlertDialog), findsNothing);
      expect(c.config.characters.single.name, 'Bob');
    },
    variant: _all,
  );

  testWidgets('focused title and content retain native text gestures', (
    tester,
  ) async {
    final c = await _show(tester);
    await _tap(tester, _title('Scene'));
    final fields = find.byType(TextField);
    for (final i in [0, 1]) {
      final field = fields.at(i);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'edited $i');
      await tester.pumpAndSettle();
      await _menu(tester, field);
      expect(find.text('带权重复制'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(18, 640));
      await tester.pumpAndSettle();
    }
    expect(c.promptBlocks.first.title, 'edited 0');
    expect(c.promptBlocks.first.content, 'edited 1');
  }, variant: _all);
}
