import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/shared/widgets/sparkle_update.dart';
import 'package:path/path.dart' as p;

const _desktop = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});
const _mobile = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});
const _before = '窗外下着雪。';
const _after = '窗外下着雪。\n她把最后一句写在书页上。';
const _initial = AppPersistedState(
  stories: [StoryDocument(id: 'book', title: '冬夜', content: _before)],
  activeStoryId: 'book',
);

// Keep the real journal, serialization and file writes. Only control when
// a save can start and whether the device accepts it.
class _Storage extends StorageService {
  _Storage(String path) : super(customFilePath: path);

  bool fail = false;
  int writes = 0;
  Completer<void>? gate;
  Future<void>? latest;

  @override
  Future<void> save(AppPersistedState state) => latest = _write(state);

  Future<void> _write(AppPersistedState state) async {
    writes++;
    if (gate != null) await gate!.future;
    if (fail) throw const FileSystemException('No space');
    await super.save(state);
  }

  Future<String> reopen() async {
    final fresh = StorageService(customFilePath: customFilePath);
    return (await fresh.load()).stories.single.content;
  }
}

Future<({AppController app, _Storage store, List<String> calls})> _edit(
  WidgetTester tester,
  int elapsed,
) async {
  tester.view.physicalSize = DesktopPlatform.isMobile
      ? const Size(390, 844)
      : const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const channel = MethodChannel('novelai_desktop/window');
  final calls = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call.method);
    return call.method == 'isMaximized' ? false : null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

  final session = (await tester.runAsync(() async {
    final dir = await Directory.systemTemp.createTemp('novelai-exit-');
    addTearDown(() => dir.delete(recursive: true));
    final store = _Storage(p.join(dir.path, 'state.json'));
    await store.save(_initial);
    final app = AppController(storage: store);
    addTearDown(() async {
      // Disposing a mounted editor can enqueue a final reading position.
      final previous = store.latest;
      app.dispose();
      if (!identical(store.latest, previous)) await store.latest;
    });
    await app.initialize();
    app.setStudioMode(StudioWorkspaceMode.story);
    return (app: app, store: store, calls: calls);
  }))!;
  await tester.pumpWidget(NovelAiDesktopApp(controller: session.app));
  await tester.pumpAndSettle();
  session.store.latest = null;
  session.store.writes = 0;
  await tester.enterText(
    find.byWidgetPredicate(
      (w) => w is TextField && w.expands && w.controller?.text == _before,
    ),
    _after,
  );
  await tester.pump(Duration(milliseconds: elapsed));
  // At 100 ms only the editor has changed. At 400 ms the controller has
  // received the edit but the 650 ms delayed save has not run.
  expect(session.app.activeStoryText, elapsed == 100 ? _before : _after);
  expect(session.store.latest, isNull);
  return session;
}

void main() {
  testWidgets(
    'Sparkle restart saves the final story and keeps the recovery checkpoint',
    (tester) async {
      final s = await _edit(tester, 100);
      const version = 'v99.0.0';
      final update = AppUpdate.parse({
        'tag_name': version,
        'draft': false,
        'prerelease': false,
        'assets': [
          for (final name in [
            'NovelAI-Desktop-macOS.pkg',
            'NovelAI-Desktop-macOS.zip',
            'appcast.xml',
          ])
            {
              'name': name,
              'state': 'uploaded',
              'size': 1024,
              'digest': 'sha256:${'a' * 64}',
              'browser_download_url':
                  '${AppUpdate.releases}/download/$version/$name',
            },
        ],
      }, macOS: true)!;
      const channel = MethodChannel('novelai_desktop/sparkle');
      final messenger = tester.binding.defaultBinaryMessenger;
      const latest = '安装前最后一次修改。';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'start');
        expect(await s.store.reopen(), _after);
        s.app.updateActiveStory(
          s.app.activeStory.copyWith(content: latest),
          bumpContentVersion: true,
        );
        s.store.fail = true;
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.cancel,
        );
        s.store.fail = false;
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
        return 'finished';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.runAsync(() async {
        s.app.addPromptBlock(content: 'Winter night');
        expect(
          await SparkleUpdate.start(s.app, update, mounted: () => true),
          SparkleResult.finished,
        );
        expect(await s.store.reopen(), latest);
        expect(await (await s.store.studioDraftFile()).exists(), isTrue);
      });
      await tester.pump();
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'Slow exit blocks pointer, keyboard and repeated quit, then unlocks on failure',
    (tester) async {
      final s = await _edit(tester, 100);
      final editor = find.byWidgetPredicate(
        (w) => w is TextField && w.expands && w.controller?.text == _after,
      );
      expect(tester.testTextInput.hasAnyClients, isTrue);
      late Future<AppExitResponse> first;
      late Future<AppExitResponse> second;
      await tester.runAsync(() async {
        s.store.gate = Completer<void>();
        first = tester.binding.handleRequestAppExit();
        second = tester.binding.handleRequestAppExit();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(s.store.writes, 1);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      await tester.tap(editor, warnIfMissed: false);
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isFalse);
      final destination = s.app.destination;
      final modifier = DesktopPlatform.isMacOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(s.app.destination, destination);
      await tester.runAsync(() async {
        s.store.fail = true;
        s.store.gate!.complete();
        expect(await first, AppExitResponse.cancel);
        expect(await second, AppExitResponse.cancel);
      });
      await tester.pump();
      expect(s.calls.where((e) => e == 'showWindow'), hasLength(1));
      await tester.tap(editor);
      await tester.pump();
      expect(tester.testTextInput.hasAnyClients, isTrue);
      const newText = '保存失败后仍然能继续编辑。';
      await tester.enterText(editor, newText);
      await tester.runAsync(() async {
        s.store.fail = false;
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
        expect(await s.store.reopen(), newText);
      });
    },
    variant: _desktop,
  );

  testWidgets(
    'A final story update arriving after the exit snapshot is also persisted',
    (tester) async {
      final s = await _edit(tester, 100);
      const latest = '已完成的续写也要一起保存。';
      await tester.runAsync(() async {
        s.store.gate = Completer<void>();
        final request = tester.binding.handleRequestAppExit();
        await Future<void>.delayed(Duration.zero);
        expect(s.store.writes, 1);
        s.app.updateActiveStory(
          s.app.activeStory.copyWith(content: latest),
          bumpContentVersion: true,
        );
        s.store.gate!.complete();
        expect(await request, AppExitResponse.exit);
        expect(s.store.writes, 2);
        expect(await s.store.reopen(), latest);
      });
    },
    variant: _desktop,
  );

  for (final elapsed in [100, 400]) {
    testWidgets('Desktop exit waits for the story write at ${elapsed}ms', (
      tester,
    ) async {
      final s = await _edit(tester, elapsed);
      await tester.runAsync(() async {
        s.store.gate = Completer<void>();
        var finished = false;
        final request = tester.binding.handleRequestAppExit().whenComplete(
          () => finished = true,
        );
        try {
          await Future<void>.delayed(Duration.zero);
          expect(s.store.latest, isNotNull);
          expect(finished, isFalse);
          expect(await s.store.reopen(), _before);
        } finally {
          s.store.gate!.complete();
        }
        expect(await request, AppExitResponse.exit);
        expect(await s.store.reopen(), _after);
      });
      expect(s.calls, isNot(contains('showWindow')));
    }, variant: _desktop);

    testWidgets('Mobile background flushes story edits at ${elapsed}ms', (
      tester,
    ) async {
      final s = await _edit(tester, elapsed);
      await tester.runAsync(() async {
        final change = tester.binding.handleAppLifecycleStateChanged;
        change(AppLifecycleState.resumed);
        change(AppLifecycleState.inactive);
        change(AppLifecycleState.hidden);
        change(AppLifecycleState.paused);
        try {
          expect(s.store.latest, isNotNull);
          await s.store.latest;
          expect(await s.store.reopen(), _after);
        } finally {
          change(AppLifecycleState.hidden);
          change(AppLifecycleState.inactive);
          change(AppLifecycleState.resumed);
        }
      });
      await tester.pump();
      expect(s.app.activeStoryText, _after);
    }, variant: _mobile);
  }

  testWidgets(
    'A newer on-disk revision cancels desktop exit without overwriting it',
    (tester) async {
      final s = await _edit(tester, 400);
      const external = '另一窗口已经保存的文字。';
      await tester.runAsync(() async {
        final other = StorageService(customFilePath: s.store.customFilePath);
        final state = await other.load();
        await other.save(
          AppPersistedState(
            stories: [state.stories.single.copyWith(content: external)],
            activeStoryId: state.activeStoryId,
          ),
        );
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.cancel,
        );
        expect(await s.store.reopen(), external);
      });
      await tester.pump();
      expect(s.calls, contains('showWindow'));
      expect(s.app.activeStoryText, _after);
      expect(s.app.stateConflict, isTrue);
      expect(find.textContaining('已阻止覆盖'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '重试'), findsNothing);
    },
    variant: _desktop,
  );

  testWidgets(
    'A failed save cancels exit, restores the window and keeps the draft',
    (tester) async {
      final s = await _edit(tester, 100);
      await tester.runAsync(() async {
        s.app.addPromptBlock(content: 'Winter night');
        await s.app.flushStudioDraft();
        final draft = await s.store.studioDraftFile();
        expect(await draft.exists(), isTrue);
        s.store.fail = true;
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.cancel,
        );
        expect(await s.store.reopen(), _before);
        expect(await draft.exists(), isTrue);
      });
      await tester.pump();
      expect(s.calls, contains('showWindow'));
      expect(s.app.activeStoryText, _after);
      expect(find.textContaining('本地保存失败'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
      s.store.fail = false;
      await tester.runAsync(() async {
        expect(
          await tester.binding.handleRequestAppExit(),
          AppExitResponse.exit,
        );
        expect(await s.store.reopen(), _after);
        expect(await (await s.store.studioDraftFile()).exists(), isFalse);
      });
      await tester.pump();
      expect(find.textContaining('本地保存失败'), findsNothing);
    },
    variant: _desktop,
  );
}
