import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart'
    show FontLoader, rootBundle, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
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

  testWidgets(
    'block removal checks for intervening edits and accepts cancellation',
    (tester) async {
      final c = await _show(tester);
      final first = c.promptBlocks.first;
      await _menu(tester, find.text('Scene'));
      await _choose(tester, '删除积木块');
      await _dialog(tester, '取消');
      expect(c.promptBlocks, hasLength(2));
      await _menu(tester, find.text('Scene'));
      await _choose(tester, '删除积木块');
      c.updatePromptBlock(first.id, first.copyWith(content: 'rain'));
      await tester.pumpAndSettle();
      await _dialog(tester, '删除');
      expect(c.promptBlocks.first.content, 'rain');
      await _menu(tester, find.text('Scene'));
      await _choose(tester, '删除积木块');
      await _dialog(tester, '删除');
      expect(c.promptBlocks.single.title, 'Light');
    },
    variant: _all,
  );

  testWidgets('the toolbar menu leaves the reorder grip draggable', (
    tester,
  ) async {
    final c = await _show(tester);
    final title = tester.getRect(find.byType(TextField).first);
    // Wide cards have a gap between the grip and title. On a phone the
    // weight controls move to their own row with empty space on the left.
    final point = DesktopPlatform.isMobile
        ? Offset(title.left, tester.getCenter(find.byIcon(Icons.add).first).dy)
        : title.centerLeft - const Offset(1, 0);
    await _openAt(tester, point);
    await _choose(tester, '静音');
    expect(c.promptBlocks.first.muted, isTrue);
    final grips = find.byIcon(Icons.drag_indicator_rounded);
    final start = tester.getCenter(grips.first);
    final end = tester.getCenter(grips.last);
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
    await drag.up();
    await tester.pumpAndSettle();
    expect(c.promptBlocks.last.title, 'Scene');
    expect(c.promptBlocks.last.muted, isTrue);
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
