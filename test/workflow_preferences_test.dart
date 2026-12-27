import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/workflow_preferences.dart';
import 'package:novel_ai_desktop/core/services/cache_budget.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/workflow_settings.dart';
import 'package:novel_ai_desktop/features/studio/generation_confirmation.dart';
import 'package:path/path.dart' as p;

class _Storage extends StorageService {
  AppPersistedState? state;
  @override
  Future<void> save(AppPersistedState state) async {
    this.state = state;
  }
}

class _Controller extends AppController {
  _Controller(_Storage storage) : super(storage: storage);
  @override
  bool get isLoggedIn => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Desktop settings open the workflow tab with both cache selectors',
    (tester) async {
      final c = _Controller(_Storage());
      addTearDown(c.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(body: SettingsPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('操作与快捷键'));
      await tester.pumpAndSettle();
      expect(c.settingsTabIndex, 4);
      expect(find.byType(DropdownButtonFormField<int>), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
  test('A configured memory limit is applied to the app image cache', () {
    final cache = ImageCache();
    final c = AppController(storage: _Storage(), decodedImages: cache);
    addTearDown(c.dispose);
    final budget = LocalPreferences.imageBudgets.firstWhere(
      (mib) => mib != 100,
    );
    c.updateLocalPreferences(LocalPreferences(imageCacheMiB: budget));
    expect(cache.maximumSizeBytes, budget * 1024 * 1024);
  });
  test('Confirm strictly above the threshold, including an unknown charge', () {
    const prefs = WorkflowPreferences(confirmCost: true, threshold: 20);
    expect(prefs.confirm(null), isTrue);
    expect(prefs.confirm(20), isFalse);
    expect(prefs.confirm(21), isTrue);
    expect(prefs.copyWith(confirmCost: false).confirm(null), isFalse);
    expect(prefs.copyWith(threshold: 0).confirm(0), isFalse);
  });
  test('Cost and shortcut settings sync without copying device options or unknown fields', () async {
    final storage = _Storage();
    final c = AppController(storage: storage);
    addTearDown(c.dispose);
    c.updateLocalPreferences(
      const LocalPreferences(sound: true, notifications: true),
    );
    c.updateWorkflow(
      const WorkflowPreferences(
        confirmCost: true,
        threshold: 5,
        shortcuts: {'submit': 'Primary+Shift+G', 'test': 'private marker'},
      ),
    );
    await Future<void>.delayed(Duration.zero);
    final raw = c.exportBackupJson();
    for (final key in [
      'private marker',
      'notifications',
      'sound',
      'diskCacheMiB',
      'localPreferences',
      'draftRecovery',
      'startMinimized',
    ]) {
      expect(raw, isNot(contains(key)));
    }
    expect(storage.state!.localPreferences.notifications, isTrue);
    final partial = StorageService.buildPartialDriveSnapshot(
      localPayloadJson: raw,
      previousPayloadJson: null,
      syncConfig: true,
    );
    expect(jsonDecode(partial)['prefs']['workflow']['threshold'], 5);
    final plan = DriveSyncPlan(storage, [raw]);
    final result = plan.resolve(
      const AppPersistedState(drive: GoogleDriveConfig(syncConfig: true)),
      DriveConflictPolicy.merge,
    );
    expect(result.state.workflow.shortcuts, {'submit': 'Primary+Shift+G'});
    expect(result.state.workflow.threshold, 5);
    expect(
      plan
          .resolve(const AppPersistedState(), DriveConflictPolicy.remote)
          .state
          .workflow
          .updatedAt,
      0,
    );
  });
  test('Cache cleanup removes only generated thumbnails and encoded vectors, oldest first', () async {
    final root = await Directory.systemTemp.createTemp('cache-scope');
    addTearDown(() => root.delete(recursive: true));
    final budget = CacheBudget(temporary: root, applicationCache: root);
    Future<File> write(String dir, String name) async {
      final f = File(p.join(root.path, dir, name));
      await f.parent.create(recursive: true);
      return f.writeAsString('1234');
    }

    final original = await write('vibes-v1', 'my-original.png');
    final data = await write('vibes-v1', 'other.bin');
    final vibe = await write('vibes-v1', '${'a' * 64}.bin');
    final thumb = await write('novelai_drive_thumbs', 'abc_100.thumb');
    await thumb.setLastModified(DateTime(2020));
    expect((await budget.scan()).bytes, 8);
    expect((await budget.scan(limitBytes: 4)).bytes, 4);
    expect(await thumb.exists(), false);
    expect(await vibe.exists(), true);
    expect((await budget.scan(limitBytes: 0)).bytes, 0);
    expect(await vibe.exists(), false);
    expect(await data.exists(), true);
    expect(await original.exists(), true);
  });
  testWidgets(
    'Cost cancel and preferences work in narrow layouts',
    (tester) async {
      final c = _Controller(_Storage());
      addTearDown(c.dispose);
      c.updateWorkflow(c.workflow.copyWith(confirmCost: true, threshold: 0));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppThemePreset.obsidian),
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => WorkflowSettings(controller: c),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('超出费用阈值时确认'), findsOneWidget);
      final pending = confirmGenerationCost(
        tester.element(find.byType(WorkflowSettings)),
        c,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(await pending, isFalse);
      c.setLanguage(AppLanguage.en);
      await tester.pumpAndSettle();
      expect(find.text('Clear cache'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
