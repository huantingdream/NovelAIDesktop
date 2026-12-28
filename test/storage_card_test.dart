import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/services/storage_space.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/features/settings/storage_card.dart';

const _preview = StorageSpace(
  configBytes: 128,
  storyBytes: 2048,
  storyCount: 17,
  usageBytes: 1024,
  backupBytes: 3072,
  draftBytes: 512,
  assetBytes: 1024 * 1024 * 2,
  retiredBytes: 8192,
  reclaimableBytes: 4096,
  cacheBytes: 16384,
  tombstoneCount: 21,
);

class _Controller extends AppController {
  int scans = 0;
  final requests = <({StorageSpace preview, bool cache})>[];
  StorageSpace report = _preview;
  Completer<StorageSpace>? pending;
  bool fail = false;

  @override
  S strings = const S(AppLanguage.zh);

  @override
  Future<StorageSpace> inspectStorage() async {
    scans++;
    if (fail) throw StateError('internal error');
    return await pending?.future ?? report;
  }

  @override
  Future<StorageSpace> cleanStorage(
    StorageSpace preview, {
    bool clearCache = false,
  }) async {
    requests.add((preview: preview, cache: clearCache));
    if (fail) throw StateError('internal error');
    return StorageSpace(
      retiredBytes: 4096,
      cacheBytes: clearCache ? 0 : preview.cacheBytes,
      tombstoneCount: 21,
    );
  }
}

Future<_Controller> _open(
  WidgetTester tester, {
  bool english = false,
  bool page = false,
  double scale = 1,
  Size size = const Size(320, 568),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = _Controller()..setSettingsTabIndex(3);
  addTearDown(c.dispose);
  if (english) c.strings = const S(AppLanguage.en);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: page
            ? SettingsPage(controller: c)
            : SingleChildScrollView(child: StorageCard(controller: c)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))).load();
  });
  const platforms = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  testWidgets(
    'Settings scan on demand and require explicit cleanup confirmation',
    (tester) async {
      final mobile = {
        TargetPlatform.android,
        TargetPlatform.iOS,
      }.contains(defaultTargetPlatform);
      final c = await _open(
        tester,
        page: true,
        size: mobile ? const Size(320, 568) : const Size(1100, 750),
      );
      expect(c.scans, 0);
      await _tap(tester, '统计空间占用');
      expect(c.scans, 1);
      expect(find.text('故事存档（17 篇）'), findsOneWidget);
      expect(find.text('8 KiB'), findsOneWidget);
      expect(find.textContaining('21 条同步删除标记'), findsOneWidget);
      await _tap(tester, '安全清理');
      expect(find.text('预计可释放 4 KiB'), findsOneWidget);
      expect(find.textContaining('Anlas'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      await _tap(tester, '取消');
      expect(c.requests, isEmpty);
      await _tap(tester, '安全清理');
      await _tap(tester, '确认清理');
      expect(c.requests, [(preview: _preview, cache: false)]);
      expect(c.scans, 1);
      expect(find.textContaining('21 条同步删除标记'), findsOneWidget);
      expect(find.text('16 KiB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );

  testWidgets(
    'English preview totals optional cache, never all retired fragments',
    (tester) async {
      final c = await _open(tester, english: true, size: const Size(568, 320));
      await _tap(tester, 'Check storage');
      await _tap(tester, 'Safe cleanup');
      await _tap(tester, 'Clear cache (16 KiB)');
      expect(find.text('Estimated savings · 20 KiB'), findsOneWidget);
      await _tap(tester, 'Confirm cleanup');
      expect(c.requests, [(preview: _preview, cache: true)]);
      expect(find.text('4 KiB'), findsOneWidget);
      expect(find.text('16 KiB'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: platforms,
  );

  testWidgets(
    'Cache-only cleanup requires opting in and rejects stale previews after errors',
    (tester) async {
      final c = await _open(tester, english: true);
      c.report = const StorageSpace(cacheBytes: 8192, failures: 1);
      await _tap(tester, 'Check storage');
      expect(find.textContaining('Totals may be incomplete'), findsOneWidget);
      await _tap(tester, 'Safe cleanup');
      final button = find.widgetWithText(FilledButton, 'Confirm cleanup');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await _tap(tester, 'Clear cache (8 KiB)');
      c.fail = true;
      await _tap(tester, 'Confirm cleanup');
      expect(c.requests.single.cache, isTrue);
      expect(find.text('Safe cleanup'), findsNothing);
      expect(find.textContaining('internal error'), findsNothing);
      await _tap(tester, 'Check storage');
      expect(find.textContaining('Operation incomplete'), findsOneWidget);
      c.fail = false;
      await _tap(tester, 'Check storage');
      expect(find.textContaining('Operation incomplete'), findsNothing);
      expect(c.scans, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Large text on a narrow screen keeps protected fragments out of cleanup',
    (tester) async {
      final c = await _open(tester, english: true, scale: 1.6);
      c.report = const StorageSpace(retiredBytes: 512, tombstoneCount: 1);
      await _tap(tester, 'Check storage');
      expect(find.text('Nothing to clean up.'), findsOneWidget);
      await _tap(tester, 'Safe cleanup');
      expect(find.text('Review cleanup'), findsNothing);
      expect(c.requests, isEmpty);

      c.report = const StorageSpace(retiredBytes: 512, reclaimableBytes: 128);
      await _tap(tester, 'Refresh');
      await _tap(tester, 'Safe cleanup');
      expect(find.text('Estimated savings · 128 B'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
      await _tap(tester, 'Cancel');
      expect(c.requests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Pending scan ignores duplicate requests and late results after disposal',
    (tester) async {
      final c = await _open(tester);
      c.pending = Completer<StorageSpace>();
      await tester.tap(find.text('统计空间占用'));
      await tester.pump();
      await tester.tap(find.text('统计空间占用'));
      expect(c.scans, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      c.pending!.complete(_preview);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
