import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/drive_history.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/settings_page.dart';

const config = GoogleDriveConfig(
  owner: '0123456789abcdef0123456789abcdef',
  rootFolderId: 'test',
  deviceId: 'test',
  accessToken: 'mock',
  syncConfig: true,
  syncStats: true,
  autoSync: false,
);
const local = AppPersistedState(
  drive: config,
  presets: [
    Preset(id: 'p', name: 'local', updatedAt: 40),
    Preset(id: 'mine', name: 'mine'),
  ],
  snippets: [
    Snippet(
      id: 's',
      name: 's',
      category: 'C',
      target: SnippetTarget.positive,
      content: 'local',
      updatedAt: 10,
    ),
  ],
  categories: [
    SnippetCategory(
      name: 'C',
      target: SnippetTarget.positive,
      subgroups: ['L'],
    ),
  ],
  usageEvents: [UsageEvent(id: 'u', timestampMs: 2, count: 1)],
);
final peer = jsonEncode({
  'schema': 1,
  'items': [
    {'id': 'p', 'name': 'peer', 'updatedAt': 30},
    {'id': 'theirs', 'name': 'theirs'},
  ],
  'snippets': [
    {
      'id': 's',
      'name': 's',
      'category': 'C',
      'content': 'peer',
      'updatedAt': 20,
    },
  ],
  'settings': {
    'snippetCategories': [
      {
        'name': 'C',
        'target': 'negative',
        'subgroups': ['R'],
      },
    ],
  },
  'events': [
    {'id': 'u', 'time': 2, 'count': 3},
    {'id': 'u2', 'time': 7, 'count': 2},
  ],
});

class MemoryStorage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _MemoryHistory extends DriveHistory {
  _MemoryHistory(super.storage);

  @override
  Future<void> record(
    GoogleDriveConfig drive,
    String portableJson, {
    required bool beforeSync,
  }) async {}
}

class FakeDrive extends GoogleDriveService {
  String? written;
  bool fail = false;
  Completer<void>? holdRead;
  int reads = 0, writes = 0;

  @override
  Future<
    ({
      List<String> remotePayloads,
      String? fileId,
      GoogleDriveConfig updatedConfig,
    })
  >
  readSyncSnapshots({required GoogleDriveConfig config}) async {
    reads++;
    await holdRead?.future;
    return (remotePayloads: [peer], fileId: 'my-file', updatedConfig: config);
  }

  @override
  Future<GoogleDriveConfig> writeSyncSnapshot({
    required GoogleDriveConfig config,
    required String? fileId,
    required String localPayloadJson,
    bool verifyRemote = true,
  }) async {
    writes++;
    if (fail) throw const GoogleDriveException('offline');
    written = localPayloadJson;
    return config.copyWith(lastSyncAtMs: 123);
  }

  @override
  Future<({List<DriveCloudImage> images, GoogleDriveConfig updatedConfig})>
  listCloudImages({required GoogleDriveConfig config, int limit = 240}) async =>
      (images: <DriveCloudImage>[], updatedConfig: config);
}

AppController controller(FakeDrive drive) {
  final storage = MemoryStorage();
  final c = AppController(
    storage: storage,
    driveService: drive,
    driveHistory: _MemoryHistory(storage),
  );
  c.updateDriveConfig(config);
  c.upsertPreset(local.presets.first);
  addTearDown(c.dispose);
  return c;
}

void main() {
  final plan = DriveSyncPlan(StorageService(), [
    peer,
    '{"items":[{"id":"p","name":"old","updatedAt":1}]}',
  ]);
  test('Old category metadata stays deleted locally, while remote choices and new snippets are preserved', () {
    final unassigned = AppPersistedState(
      drive: config,
      snippets: [local.snippets.single.copyWith(category: '', updatedAt: 30)],
      deletedCategoryNames: const {'C'},
    );
    for (final policy in [
      DriveConflictPolicy.local,
      DriveConflictPolicy.merge,
    ]) {
      final merged = plan.resolve(unassigned, policy).state;
      expect(merged.snippets.single.category, isEmpty);
      expect(merged.categories, isEmpty);
      expect(
        StorageService().buildPortableBackupJson(merged),
        isNot(contains('deletedCategoryNames')),
      );
    }
    final remote = plan.resolve(unassigned, DriveConflictPolicy.remote).state;
    expect(remote.categories.single.name, 'C');
    expect(remote.snippets.single.category, 'C');
    final incoming = plan
        .resolve(
          const AppPersistedState(drive: config, deletedCategoryNames: {'C'}),
          DriveConflictPolicy.merge,
        )
        .state;
    expect(incoming.categories.single.name, 'C');
    expect(incoming.snippets.single.content, 'peer');
  });
  test(
    'Merge keeps newest per ID, combines categories and de-duplicates usage',
    () {
      final r = plan.resolve(local, DriveConflictPolicy.merge);
      expect(r.conflicts, 4);
      expect(r.state.presets.map((p) => p.name), ['local', 'mine', 'theirs']);
      expect(r.state.snippets.single.content, 'peer');
      expect(r.state.categories.single.subgroups, ['L', 'R']);
      expect(r.state.usageEvents.map((e) => e.count), [2, 1]);
    },
  );
  test(
    'Choosing either side affects conflicts only, including older revisions',
    () {
      final a = plan.resolve(local, DriveConflictPolicy.local).state;
      final b = plan.resolve(local, DriveConflictPolicy.remote).state;
      expect(a.snippets.single.content, 'local');
      expect(a.snippets.single.updatedAt, greaterThan(20));
      expect(a.categories.single.subgroups, ['L']);
      expect(b.presets.first.name, 'peer');
      expect(b.presets.first.updatedAt, greaterThan(40));
      expect(b.categories.single.subgroups, ['R']);
      expect(b.usageEvents.last.count, 3);
      for (final r in [a, b]) {
        expect(r.presets.map((p) => p.id), ['p', 'mine', 'theirs']);
        expect(r.usageEvents.length, 2);
      }
    },
  );
  test('Older settings ask by default, preferences survive reload and disabled data stays local', () {
    expect(
      GoogleDriveConfig.fromJson({}).conflictPolicy,
      DriveConflictPolicy.ask,
    );
    final c = config.copyWith(
      syncConfig: false,
      conflictPolicy: DriveConflictPolicy.remote,
    );
    expect(
      GoogleDriveConfig.fromJson(c.toJson()).conflictPolicy,
      c.conflictPolicy,
    );
    final r = plan.resolve(AppPersistedState(drive: c), c.conflictPolicy);
    expect(r.state.presets, isEmpty);
    expect(r.state.usageEvents.length, 2);
    final roundtrip = DriveSyncPlan(StorageService(), [
      StorageService().buildPortableBackupJson(local),
    ]);
    expect(roundtrip.resolve(local, DriveConflictPolicy.ask).conflicts, 0);
  });
  test('Automatic sync waits, cancel writes nothing, resolved snapshot is uploaded without credentials', () async {
    final d = FakeDrive();
    final c = controller(d);
    expect(
      (await c.syncGoogleDriveNow(silent: true)).uploadedSnapshot,
      isFalse,
    );
    await c.syncGoogleDriveNow(
      resolveConflicts: (count) async {
        expect(count, 1);
        return null;
      },
    );
    expect(d.written, isNull);
    expect(c.drive.lastSyncAtMs, 0);
    expect(c.presets.single.name, 'local');
    await c.syncGoogleDriveNow(
      resolveConflicts: (_) async => DriveConflictPolicy.local,
    );
    expect(c.drive.lastSyncAtMs, 123);
    expect(d.written, isNot(contains('accessToken')));
    expect(
      StorageService().parseBackupJson(d.written!).presets.map((p) => p.name),
      ['local', 'theirs'],
    );
    expect((await c.syncGoogleDriveNow(silent: true)).uploadedSnapshot, isTrue);
  });
  test(
    'Failed write or concurrent edit never overwrites the local library',
    () async {
      final d = FakeDrive()..fail = true;
      final c = controller(d);
      await expectLater(
        c.syncGoogleDriveNow(
          resolveConflicts: (_) async => DriveConflictPolicy.remote,
        ),
        throwsA(isA<GoogleDriveException>()),
      );
      expect(c.presets.single.name, 'local');
      d.fail = false;
      await c.syncGoogleDriveNow(
        resolveConflicts: (_) async {
          c.upsertPreset(const Preset(id: 'p', name: 'new edit'));
          return DriveConflictPolicy.remote;
        },
      );
      expect(c.presets.single.name, 'new edit');
      expect(d.written, isNull);
    },
  );
  testWidgets(
    'Drive title bar respects sync scopes, blocks repeated taps and reviews conflicts before writing',
    (t) async {
      final mobile = DesktopPlatform.isMobile;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = mobile
          ? const Size(320, 568)
          : const Size(960, 640);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final d = FakeDrive()..holdRead = Completer<void>();
      final c = controller(d)..selectDestination(AppDestination.account);
      await t.pumpWidget(NovelAiDesktopApp(controller: c));
      await t.pumpAndSettle();
      final quick = find.byKey(const ValueKey('drive-quick-sync'));
      final details = find.byKey(const ValueKey('drive-status-details'));
      final now = find.byKey(const ValueKey('drive-sync-now'));
      final sync = mobile ? now : quick;
      final conflict = find.text('Drive 同步发现 1 项冲突');

      Future<void> tap(Finder target) async {
        await t.tap(target.hitTestable());
        await t.pumpAndSettle();
      }

      Future<void> closeDetails() async {
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();
      }

      for (final disabled in [
        config.copyWith(accessToken: '', rootFolderId: ''),
        config.copyWith(
          syncConfig: false,
          syncStats: false,
          uploadImages: true,
        ),
      ]) {
        c.updateDriveConfig(disabled);
        await t.pumpAndSettle();
        expect(quick, findsNothing);
        await tap(details);
        expect(now, findsNothing);
        await closeDetails();
      }
      c.updateDriveConfig(config);
      await t.pumpAndSettle();
      expect(d.reads, 0);
      if (mobile) {
        expect(quick, findsNothing);
        await tap(details);
      }
      await tap(sync);
      expect(c.isSyncingDrive, isTrue);
      expect(d.reads, 1);
      expect(d.writes, 0);
      if (mobile) {
        await tap(details);
        expect(t.widget<FilledButton>(now).onPressed, isNull);
      } else {
        expect(t.widget<IconButton>(quick).onPressed, isNull);
      }
      await t.tapAt(t.getCenter(sync));
      if (mobile) await closeDetails();
      expect(d.reads, 1);
      d.holdRead!.complete();
      await t.pumpAndSettle();
      expect(conflict, findsOneWidget);
      expect(d.writes, 0);
      await tap(find.text('取消'));
      expect(c.isSyncingDrive, isFalse);
      expect(c.presets.single.name, 'local');
      expect(c.drive.lastSyncAtMs, 0);
      expect(d.writes, 0);

      if (mobile) await tap(details);
      await tap(sync);
      expect(conflict, findsOneWidget);
      expect(d.writes, 0);
      await tap(find.text('接受远端'));
      expect(d.writes, 1);
      expect(c.isSyncingDrive, isFalse);
      expect(c.drive.lastSyncAtMs, 123);
      expect(c.presets.first.name, 'peer');
      expect(
        StorageService().parseBackupJson(d.written!).presets.first.name,
        'peer',
      );
      expect(t.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  testWidgets(
    'Drive settings use the current theme and prompt before accepting remote',
    (t) async {
      t.view.physicalSize = const Size(1100, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final d = FakeDrive();
      final c = controller(d);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(c.themePreset),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => SettingsPage(controller: c),
            ),
          ),
        ),
      );
      await t.tap(find.text('存图与 Drive'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('立即同步 Drive'));
      await t.pumpAndSettle();
      await t.tap(find.text('立即同步 Drive'));
      // The sync spinner stays active while the modal awaits a decision.
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Drive 同步发现 1 项冲突'), findsOneWidget);
      expect(d.written, isNull);
      await t.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('接受远端'),
        ),
      );
      await t.pumpAndSettle();
      expect(c.presets.first.name, 'peer');
      expect(c.drive.conflictPolicy, DriveConflictPolicy.ask);
    },
  );
  test('DriveSyncPlan ignores malformed payloads and subgroup ordering differences', () {
    const catLocal = AppPersistedState(
      drive: config,
      categories: [
        SnippetCategory(
          name: 'Style',
          target: SnippetTarget.positive,
          subgroups: ['A', 'B'],
        ),
      ],
    );
    final reorderedPeer = jsonEncode({
      'settings': {
        'snippetCategories': [
          {
            'name': 'Style',
            'target': 'positive',
            'subgroups': ['B', 'A'],
          },
        ],
      },
    });
    final plan = DriveSyncPlan(StorageService(), [
      '{broken json',
      reorderedPeer,
    ]);
    final resolution = plan.resolve(catLocal, DriveConflictPolicy.ask);
    expect(resolution.conflicts, 0);
  });
}
