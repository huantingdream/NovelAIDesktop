import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/shell/drive_sync_indicator.dart';
import 'package:novel_ai_desktop/shared/widgets/app_update_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_update_test.dart' show release;

const _platforms = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.android,
});

class _NoStorage extends StorageService {
  @override
  Future<AppPersistedState> load() => throw StateError('Unexpected read');
  @override
  Future<void> save(AppPersistedState state) =>
      throw StateError('Unexpected write');
}

class _Controller extends AppController {
  _Controller(this.language) : super(storage: _NoStorage());
  @override
  final AppLanguage language;
  @override
  S get strings => S(language);
  @override
  bool isSyncingDrive = true;
  @override
  bool isSyncingCloudImages = true;
  @override
  int pendingDriveUploads = 3;
  @override
  bool isGeneratingStory = true;
  @override
  bool isGenerating = false;
  @override
  bool isConvertingAi = false;
  @override
  bool isMigratingDrive = false;
  @override
  bool isConnectingDrive = false;
  @override
  int batchProgressCurrent = 0;
  @override
  int batchProgressTotal = 0;
  @override
  final ValueNotifier<DriveTaskProgress> driveTaskProgress = ValueNotifier(
    const DriveTaskProgress(
      syncPhase: DriveSyncPhase.pictures,
      storyProcessed: 3,
      storyTotal: 8,
      galleryChecked: 4,
      galleryTotal: 10,
      galleryDownloaded: 2,
      uploadTotal: 5,
    ),
  );

  void publish() => notifyListeners();

  @override
  void dispose() {
    driveTaskProgress.dispose();
    super.dispose();
  }
}

class _StatusController extends _Controller {
  _StatusController(super.language);

  @override
  GoogleDriveConfig drive = GoogleDriveConfig(
    accessToken: 'test',
    rootFolderId: 'folder',
    syncConfig: true,
    lastSyncAtMs: DateTime(2026, 12, 15, 18, 32).millisecondsSinceEpoch,
  );
  @override
  DriveSyncIssue? driveSyncIssue;
  @override
  String get driveStatusMessage => 'Private file name';
}

Finder _task(String name) => find.byKey(ValueKey('update-task-$name'));

double? _fraction(WidgetTester tester, String name) {
  final indicator = find.descendant(
    of: _task(name),
    matching: find.byType(LinearProgressIndicator),
  );
  expect(indicator, findsOneWidget, reason: name);
  return tester.widget<LinearProgressIndicator>(indicator).value;
}

void _expectText(String task, String text) {
  expect(
    find.descendant(
      of: _task(task),
      matching: find.textContaining(text, findRichText: true),
    ),
    findsWidgets,
    reason: task,
  );
}

bool _installEnabled(WidgetTester tester, _Controller controller) {
  final button = find.ancestor(
    of: find.text(controller.strings.t('下载并安装', 'Download & install')),
    matching: find.bySubtype<FilledButton>(),
  );
  return tester.widget<FilledButton>(button).onPressed != null;
}

Future<void> _waitForIo(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(done(), isTrue);
}

Future<void> _dialog(
  WidgetTester tester,
  AppLanguage language,
  Future<void> Function(_Controller controller) inspect,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = DesktopPlatform.isAndroid
      ? const Size(320, 568)
      : const Size(960, 640);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final controller = _Controller(language);
  addTearDown(controller.dispose);
  const channel = MethodChannel('novelai_desktop/window');
  final methods = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    methods.add(call.method);
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: const Scaffold(body: SizedBox.shrink()),
    ),
  );
  final context = tester.element(find.byType(Scaffold));
  final requests = <Uri>[];
  await http.runWithClient(
    () async {
      final check = AppUpdateDialog.check(context, controller);
      // Indeterminate task bars never settle until the dialog closes.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final dialog = find.byType(AlertDialog);
      final later = find.text(controller.strings.t('稍后', 'Later'));
      try {
        expect(tester.widget<AlertDialog>(dialog).scrollable, isTrue);
        expect(
          find.text(controller.strings.t('发现新版本 v99.0.0', 'Update to v99.0.0')),
          findsOneWidget,
        );
        await inspect(controller);
        expect(later.hitTestable(), findsOneWidget);
      } finally {
        if (later.evaluate().isNotEmpty) {
          await tester.tap(later);
          await tester.pumpAndSettle();
        }
      }
      await check;
      expect(dialog, findsNothing);
    },
    () => MockClient((request) async {
      requests.add(request.url);
      if (request.url.host != 'api.github.com' ||
          !request.url.path.endsWith('/releases/latest')) {
        throw StateError('No installer downloads allowed');
      }
      final fixture = release(
        'v99.0.0',
        mac: DesktopPlatform.isMacOS,
        android: DesktopPlatform.isAndroid,
      );
      return http.Response(jsonEncode(fixture), 200);
    }),
  );
  expect(requests, hasLength(1));
  expect(methods, isEmpty);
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
  for (final language in AppLanguage.values) {
    testWidgets(
      'Drive indicator shows only sync tasks, live progress and last result (${language.name})',
      (tester) async {
        final mobile = DesktopPlatform.isMobile;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = mobile
            ? const Size(320, 568)
            : const Size(960, 640);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final c = _StatusController(language);
        addTearDown(c.dispose);
        final t = c.strings.t;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(AppThemePreset.obsidian),
            home: Scaffold(
              body: ListenableBuilder(
                listenable: c,
                builder: (context, _) => DriveSyncIndicator(
                  controller: c,
                  maxWidth: mobile ? 44 : 210,
                  mobile: mobile,
                ),
              ),
            ),
          ),
        );
        final button = find.byKey(const ValueKey('drive-status-button'));
        if (!mobile) expect(find.text('≈52%  +2'), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
        _expectText('drive', '3 / 8');
        _expectText('gallery', '4 / 10');
        _expectText('upload', '2 / 5');
        expect(_task('story'), findsNothing);
        c.driveTaskProgress.value = const DriveTaskProgress(
          syncPhase: DriveSyncPhase.writing,
          uploadTotal: 5,
          galleryChecked: 7,
          galleryTotal: 10,
        );
        await tester.pumpAndSettle();
        expect(_fraction(tester, 'drive'), 0.84);
        _expectText('gallery', '7 / 10');
        c
          ..isSyncingDrive = false
          ..isSyncingCloudImages = false
          ..pendingDriveUploads = 0
          ..driveSyncIssue = DriveSyncIssue.conflict
          ..publish();
        await tester.pumpAndSettle();
        expect(_task('drive'), findsNothing);
        final warning = find.text(t('同步冲突待处理', 'Sync conflicts'));
        expect(warning, findsWidgets);
        expect(find.textContaining('Private file name'), findsNothing);
        c
          ..driveSyncIssue = null
          ..publish();
        await tester.pumpAndSettle();
        expect(warning, findsNothing);
        expect(find.textContaining('2026-12-15 18:32'), findsOneWidget);
        await tester.tap(find.text(t('同步设置', 'Drive settings')).hitTestable());
        await tester.pumpAndSettle();
        expect(c.destination, AppDestination.settings);
        expect(c.settingsTabIndex, 1);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    testWidgets(
      'Concurrent tasks update in place and finishing only unlocks install (${language.name})',
      (tester) => _dialog(tester, language, (c) async {
        for (final task in ['drive', 'gallery', 'upload', 'story']) {
          expect(_task(task), findsOneWidget);
        }
        expect(_installEnabled(tester, c), isFalse);
        final t = c.strings.t;
        _expectText(
          'drive',
          t('封面、插图和立绘', 'covers, illustrations and portraits'),
        );
        _expectText('drive', '3 / 8');
        _expectText('gallery', '4 / 10');
        _expectText('gallery', t('已下载 2', 'Downloaded 2'));
        _expectText('upload', '2 / 5');
        _expectText('story', t('续写故事', 'Continuing the story'));
        final before = _fraction(tester, 'drive')!;
        expect(before, inExclusiveRange(0.0, 1.0));
        expect(_fraction(tester, 'gallery'), closeTo(4 / 10, .0001));
        expect(_fraction(tester, 'upload'), closeTo(2 / 5, .0001));
        expect(_fraction(tester, 'story'), isNull);

        // Progress changes independently of the controller's busy flags.
        c.driveTaskProgress.value = const DriveTaskProgress(
          syncPhase: DriveSyncPhase.pictures,
          storyProcessed: 6,
          storyTotal: 8,
          galleryChecked: 7,
          galleryTotal: 10,
          galleryDownloaded: 3,
          uploadTotal: 5,
        );
        await tester.pump();
        _expectText('drive', '6 / 8');
        _expectText('gallery', '7 / 10');
        expect(_fraction(tester, 'drive'), greaterThan(before));
        expect(_fraction(tester, 'gallery'), closeTo(7 / 10, .0001));
        c.pendingDriveUploads = 1;
        c.publish();
        await tester.pump();
        expect(_fraction(tester, 'upload'), closeTo(4 / 5, .0001));

        c.driveTaskProgress.value = const DriveTaskProgress(
          syncPhase: DriveSyncPhase.reviewing,
        );
        await tester.pump();
        _expectText('drive', t('等待确认同步冲突', 'Waiting for conflict review'));
        for (final task in ['drive', 'gallery', 'upload']) {
          expect(_fraction(tester, task), isNull);
        }
        c.isSyncingDrive = false;
        c.isSyncingCloudImages = false;
        c.pendingDriveUploads = 0;
        c.publish();
        await tester.pump();
        for (final task in ['drive', 'gallery', 'upload']) {
          expect(_task(task), findsNothing);
        }
        expect(_task('story'), findsOneWidget);
        expect(_installEnabled(tester, c), isFalse);
        c.isGeneratingStory = false;
        c.publish();
        await tester.pump();
        expect(_task('story'), findsNothing);
        expect(_installEnabled(tester, c), isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(_installEnabled(tester, c), isTrue);

        // A task that starts after the offer must also block installation.
        final starts = <String, ValueChanged<bool>>{
          'drive': (v) => c.isSyncingDrive = v,
          'gallery': (v) => c.isSyncingCloudImages = v,
          'upload': (v) => c.pendingDriveUploads = v ? 1 : 0,
          'migrate': (v) => c.isMigratingDrive = v,
          'connect': (v) => c.isConnectingDrive = v,
          'image': (v) => c.isGenerating = v,
          'convert': (v) => c.isConvertingAi = v,
        };
        for (final task in starts.entries) {
          task.value(true);
          c.publish();
          await tester.pump();
          expect(_task(task.key), findsOneWidget);
          expect(_installEnabled(tester, c), isFalse, reason: task.key);
          task.value(false);
          c.publish();
          await tester.pump();
          expect(_installEnabled(tester, c), isTrue, reason: task.key);
        }
      }),
      variant: _platforms,
    );

    testWidgets(
      'All task rows fit the scrollable dialog and Later works while busy (${language.name})',
      (tester) => _dialog(tester, language, (c) async {
        c.isGenerating = true;
        c.isConvertingAi = true;
        c.isMigratingDrive = true;
        c.isConnectingDrive = true;
        c.publish();
        await tester.pump();
        for (final task in [
          'drive',
          'gallery',
          'upload',
          'story',
          'image',
          'convert',
          'migrate',
          'connect',
        ]) {
          expect(_task(task), findsOneWidget);
        }
        for (final task in ['image', 'convert', 'migrate', 'connect']) {
          expect(_fraction(tester, task), isNull);
        }
        c.batchProgressCurrent = 2;
        c.batchProgressTotal = 4;
        c.publish();
        await tester.pump();
        expect(_fraction(tester, 'image'), inExclusiveRange(0.0, 1.0));
        _expectText('image', '2 / 4');
        expect(_installEnabled(tester, c), isFalse);
        final lastLabel = find.text(
          c.strings.t('AI 转换提示词', 'Converting prompts'),
        );
        await tester.ensureVisible(lastLabel);
        await tester.pump();
        expect(lastLabel.hitTestable(), findsOneWidget);
      }),
      variant: _platforms,
    );
  }

  for (final corrupt in [false, true]) {
    testWidgets(
      'Android pauses a download for new tasks and ${corrupt ? "rejects a changed cache" : "reuses the verified APK"} on manual install',
      (tester) async {
        expect(DesktopPlatform.isAndroid, isTrue);
        const window = MethodChannel('novelai_desktop/window');
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger = tester.binding.defaultBinaryMessenger;
        final temp = Directory.systemTemp.createTempSync(
          'update-progress-test-',
        );
        final apk = File(
          p.join(temp.path, 'updates', 'NovelAI-Studio-v99.0.0.apk'),
        );
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(paths, (call) async {
          if (call.method != 'getTemporaryDirectory') {
            throw MissingPluginException();
          }
          return temp.path;
        });
        messenger.setMockMethodCallHandler(window, (call) async {
          calls.add(call);
          return call.method == 'installApk' ? 'launched' : null;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(window, null);
          messenger.setMockMethodCallHandler(paths, null);
          temp.deleteSync(recursive: true);
        });
        // Do not start even the mock download if path_provider is not isolated.
        expect((await getTemporaryDirectory()).path, temp.path);

        final c = _Controller(AppLanguage.zh)
          ..isSyncingDrive = false
          ..isSyncingCloudImages = false
          ..pendingDriveUploads = 0
          ..isGeneratingStory = false;
        addTearDown(c.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.build(AppThemePreset.obsidian),
            home: const Scaffold(body: SizedBox.shrink()),
          ),
        );
        final context = tester.element(find.byType(Scaffold));
        final finishDownload = Completer<void>();
        var inFlight = false;
        var checks = 0, downloads = 0;
        Stream<List<int>> firstDownload() async* {
          yield [1];
          inFlight = true;
          await finishDownload.future;
          yield [2, 3];
        }

        await http.runWithClient(
          () async {
            final check = AppUpdateDialog.check(context, c);
            await tester.pumpAndSettle();
            expect(_installEnabled(tester, c), isTrue);
            await tester.tap(find.text('下载并安装'));
            await _waitForIo(tester, () => inFlight);
            c.isSyncingDrive = true;
            c.isGenerating = true;
            c.publish();
            await tester.pump();
            expect(_task('drive'), findsOneWidget);
            expect(_task('image'), findsOneWidget);
            finishDownload.complete();
            final install = find.text('立即安装');
            await _waitForIo(tester, () => install.evaluate().isNotEmpty);
            final button = find.ancestor(
              of: install,
              matching: find.bySubtype<FilledButton>(),
            );
            expect(tester.widget<FilledButton>(button).onPressed, isNull);
            expect(find.textContaining('安装包已下载并校验'), findsOneWidget);
            expect(apk.readAsBytesSync(), [1, 2, 3]);
            expect(calls, isEmpty);
            expect(downloads, 1);

            c.isGenerating = false;
            c.publish();
            await tester.pump();
            expect(tester.widget<FilledButton>(button).onPressed, isNull);
            c.isSyncingDrive = false;
            c.publish();
            await tester.pumpAndSettle();
            expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
            expect(calls, isEmpty);
            expect(downloads, 1);

            // Keep the size unchanged so only checksum verification can detect the change.
            if (corrupt) apk.writeAsBytesSync([1, 2, 4]);
            await tester.tap(install);
            await _waitForIo(tester, () => calls.isNotEmpty);
            await tester.pumpAndSettle();
            await check;
            expect(find.byType(AlertDialog), findsNothing);
            expect(checks, 1);
            expect(downloads, corrupt ? 2 : 1);
            expect(calls.single.method, 'installApk');
            expect(calls.single.arguments, apk.path);
            expect(apk.readAsBytesSync(), [1, 2, 3]);
          },
          () => MockClient.streaming((request, _) async {
            if (request.url.host == 'api.github.com' &&
                request.url.path.endsWith('/releases/latest')) {
              checks++;
              final metadata = jsonEncode(release('v99.0.0', android: true));
              return http.StreamedResponse(
                Stream.value(utf8.encode(metadata)),
                200,
              );
            }
            if (!request.url.path.endsWith('/NovelAI-Studio-Android.apk')) {
              throw StateError('Unexpected installer request');
            }
            downloads++;
            return http.StreamedResponse(
              downloads == 1 ? firstDownload() : Stream.value([1, 2, 3]),
              200,
              contentLength: 3,
            );
          }),
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.android}),
    );
  }
}
