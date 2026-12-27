import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/shortcut_bindings.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/models/workflow_preferences.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/shortcut_preferences.dart';
import 'package:novel_ai_desktop/features/studio/image_tools_dialog.dart';

class _Local extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Controller extends AppController {
  _Controller() : super(storage: _Local());

  int images = 0, continuations = 0;
  bool signedIn = true;
  @override
  bool get isLoggedIn => signedIn;
  @override
  Future<List<GeneratedImageResult>> generateImages() async {
    images++;
    return [];
  }

  @override
  Future<void> continueStory({String guidance = ''}) async {
    continuations++;
  }
}

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  final mod = DesktopPlatform.isMacOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(mod);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(mod);
  await tester.pump();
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

  test(
    'only supported unique explicit overrides survive import and export',
    () {
      expect(
        ShortcutBindings.sanitize({
          'submit': 'Primary+1',
          'studio': 'Primary+2',
          'library': 'invalid',
          'gallery': 'Primary+Shift+G',
          'settings': 'Primary+5',
          'account': 'Primary+Shift+G',
          'toggleLibrary': 'Primary+C',
          'untrusted': 'private',
        }),
        isEmpty,
      );
      final defaults = ShortcutBindings(const {});
      expect(ShortcutAction.values.map(defaults.value).toList(), [
        'Primary+Enter',
        'Primary+1',
        'Primary+2',
        'Primary+3',
        'Primary+4',
        'Primary+5',
        'Primary+B',
        'Primary+K',
      ]);
      expect(ShortcutBindings.isValid('Primary+Alt+Shift+Enter'), isTrue);
      expect(ShortcutBindings.isValid('Primary+Q'), isFalse);
      expect(ShortcutBindings.isValid('Primary+Shift+Z'), isFalse);
      expect(ShortcutBindings.isValid('G'), isFalse);
      const swapped = {
        'studio': 'Primary+3',
        'gallery': 'Primary+1',
        'submit': 'Primary+Shift+G',
      };
      const workflow = WorkflowPreferences(
        shortcuts: {...swapped, 'unknown': 'private'},
      );
      final data = workflow.toJson();
      expect(jsonEncode(data), isNot(contains('private')));
      expect(WorkflowPreferences.read(data).shortcuts, swapped);
    },
  );

  testWidgets('recording prevents conflicts, allows cancellation and resets', (
    tester,
  ) async {
    final c = _Controller();
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(440, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.porcelain),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ListenableBuilder(
              listenable: c,
              builder: (_, _) => ShortcutPreferences(controller: c),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('shortcut-submit');
    await _press(tester, LogicalKeyboardKey.digit1);
    expect(find.textContaining('已用于'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('save-shortcut')))
          .onPressed,
      isNull,
    );
    await _press(tester, LogicalKeyboardKey.keyC);
    expect(find.textContaining('保留'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.keyG, shift: true);
    await tap('save-shortcut');
    expect(c.workflow.shortcuts, {'submit': 'Primary+Shift+G'});
    expect(
      find.text('${DesktopPlatform.primaryModifierLabel} + Shift + G'),
      findsOneWidget,
    );
    await tap('shortcut-submit');
    await _press(tester, LogicalKeyboardKey.keyL);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(c.workflow.shortcuts, {'submit': 'Primary+Shift+G'});
    await tap('reset-shortcut-submit');
    expect(c.workflow.shortcuts, isEmpty);
    c.setLanguage(AppLanguage.en);
    c.updateWorkflow(
      c.workflow.copyWith(
        shortcuts: {'submit': 'Primary+G', 'library': 'Primary+6'},
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset all shortcuts'));
    await tester.pumpAndSettle();
    expect(c.workflow.shortcuts, isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('shell dispatches custom keys only to the active workspace', (
    tester,
  ) async {
    final c = _Controller();
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    c.updateWorkflow(
      c.workflow.copyWith(
        shortcuts: const {
          'submit': 'Primary+Shift+G',
          'settings': 'Primary+6',
          'toggleLibrary': 'Primary+J',
          'openSnippets': 'Primary+L',
        },
      ),
    );
    await tester.pumpWidget(NovelAiDesktopApp(controller: c));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.enter);
    expect(c.images, 0);
    await _press(tester, LogicalKeyboardKey.keyG, shift: true);
    expect(c.images, 1);
    final pane = c.showLibraryPane;
    await _press(tester, LogicalKeyboardKey.keyJ);
    expect(c.showLibraryPane, !pane);
    c.setStudioMode(StudioWorkspaceMode.story);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.keyG, shift: true);
    expect((c.images, c.continuations), (1, 1));
    await _press(tester, LogicalKeyboardKey.digit6);
    await tester.pumpAndSettle();
    expect(c.destination, AppDestination.settings);
    await _press(tester, LogicalKeyboardKey.keyG, shift: true);
    expect((c.images, c.continuations), (1, 1));
    await _press(tester, LogicalKeyboardKey.keyL);
    expect(c.destination, AppDestination.studio);
    expect(c.studioMode, StudioWorkspaceMode.image);
    expect(c.showLibraryPane, isTrue);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);

  testWidgets('image tools hint and submission use the same custom binding', (
    tester,
  ) async {
    final c = _Controller()..signedIn = false;
    addTearDown(c.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    c.updateWorkflow(
      c.workflow.copyWith(shortcuts: const {'submit': 'Primary+Shift+G'}),
    );
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppThemePreset.obsidian),
        home: Scaffold(
          body: ImageToolsDialog(controller: c, bytes: png),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.text(ShortcutBindings.display('Primary+Shift+G', compact: true)),
      findsOneWidget,
    );
    await _press(tester, LogicalKeyboardKey.enter);
    expect(find.textContaining('登录 NovelAI'), findsNothing);
    await _press(tester, LogicalKeyboardKey.keyG, shift: true);
    expect(find.textContaining('登录 NovelAI'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: _desktop);
}
