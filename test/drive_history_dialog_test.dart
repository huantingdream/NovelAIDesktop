import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/services/drive_history.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/drive_history_dialog.dart';

class _HistoryController extends AppController {
  GoogleDriveConfig _connection = const GoogleDriveConfig(
    accessToken: 'mock',
    rootFolderId: 'root',
    deviceId: 'test',
    syncConfig: true,
  );
  bool failList = false;
  bool failRestore = false;
  final restored = <String>[];
  final entries = [
    for (final before in [false, true])
      DriveHistoryEntry(
        id: before ? 'before' : 'after',
        timestampMs: DateTime(
          2026,
          12,
          26,
          10,
          before ? 5 : 6,
        ).millisecondsSinceEpoch,
        beforeSync: before,
        snippets: before ? 12 : 13,
        presets: 2,
        categories: 4,
        stories: 3,
      ),
  ];

  @override
  GoogleDriveConfig get drive => _connection;

  @override
  void updateDriveConfig(GoogleDriveConfig next) {
    _connection = next;
    notifyListeners();
  }

  @override
  Future<List<DriveHistoryEntry>> listDriveHistory() async {
    if (failList) throw StateError('cannot read');
    return entries;
  }

  @override
  Future<void> restoreDriveHistory(DriveHistoryEntry entry) async {
    if (failRestore) throw StateError('cannot restore');
    restored.add(entry.id);
  }
}

Future<void> _open(
  WidgetTester tester,
  _HistoryController controller, {
  bool zh = true,
}) async {
  addTearDown(controller.dispose);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = zh ? const Size(1100, 720) : const Size(360, 640);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(AppThemePreset.obsidian),
      home: const Scaffold(),
    ),
  );
  showDialog<bool>(
    context: tester.element(find.byType(Scaffold)),
    builder: (_) => DriveHistoryDialog(controller: controller, zh: zh),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'history restores only the chosen local version after confirmation',
    (tester) async {
      final controller = _HistoryController();
      await _open(tester, controller);
      expect(find.text('同步前'), findsOneWidget);
      expect(find.text('已同步'), findsOneWidget);
      expect(find.text('词块 13 · 分类 4 · 预设 2 · 故事 3'), findsOneWidget);
      expect(find.text('2026-12-26 10:06:00'), findsOneWidget);
      await tester.tap(find.text('恢复到本地').last);
      await tester.pumpAndSettle();
      expect(find.text('2026-12-26 10:05:00 · 同步前'), findsOneWidget);
      expect(find.textContaining('原图和用量统计不受影响'), findsOneWidget);
      expect(find.textContaining('暂停自动同步'), findsOneWidget);
      expect(controller.restored, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.restored, isEmpty);
      await tester.tap(find.text('恢复到本地').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(controller.restored, ['before']);
      expect(find.byType(DriveHistoryDialog), findsNothing);
    },
  );

  testWidgets('sync settings and account changes invalidate pending restore', (
    tester,
  ) async {
    final controller = _HistoryController();
    controller.updateDriveConfig(controller.drive.copyWith(syncConfig: false));
    await _open(tester, controller, zh: false);
    expect(find.textContaining('Enable library'), findsOneWidget);
    await tester.tap(find.text('Restore locally').first);
    await tester.pumpAndSettle();
    expect(find.text('Confirm restore'), findsNothing);
    controller.updateDriveConfig(controller.drive.copyWith(syncConfig: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore locally').first);
    await tester.pumpAndSettle();
    controller.updateDriveConfig(
      controller.drive.copyWith(rootFolderId: 'different'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm restore'));
    await tester.pumpAndSettle();
    expect(controller.restored, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Drive connection changed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history can retry a failed read and show the empty state', (
    tester,
  ) async {
    final controller = _HistoryController()..failList = true;
    await _open(tester, controller);
    expect(find.text('无法读取本机同步历史'), findsOneWidget);
    controller.failList = false;
    controller.entries.clear();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('此设备暂无同步历史'), findsOneWidget);
    expect(find.text('恢复到本地'), findsNothing);
  });

  testWidgets('a failed restore keeps history visible and allows retry', (
    tester,
  ) async {
    final controller = _HistoryController()..failRestore = true;
    await _open(tester, controller);
    await tester.tap(find.text('恢复到本地').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认恢复'));
    await tester.pumpAndSettle();
    expect(controller.restored, isEmpty);
    expect(find.textContaining('恢复失败'), findsOneWidget);
    expect(find.text('恢复到本地'), findsNWidgets(2));
  });
}
