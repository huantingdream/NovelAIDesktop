import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

import 'sync_dedup_gallery_unification_test.dart' show FakeSharedDriveService;

const _sample = Snippet(
  id: 'sample',
  name: 'Sky',
  category: 'Old',
  target: SnippetTarget.positive,
  content: 'blue',
  updatedAt: 1,
);
const _config = GoogleDriveConfig(
  rootFolderId: 'shared',
  accountEmail: 'test@example.invalid',
  accessToken: 'mock',
  deviceId: 'A',
  syncConfig: true,
  syncStats: true,
  autoSync: false,
);

void main() {
  late Directory temp;
  late FakeSharedDriveService drive;
  final devices = <AppController>[];
  StorageService storage(String id) =>
      StorageService(customFilePath: p.join(temp.path, '$id.json'));
  Future<AppController> open(String id, {bool existing = false}) async {
    final disk = storage(id);
    if (!existing) {
      await disk.save(
        AppPersistedState(
          drive: _config.copyWith(deviceId: id),
          categories: const [
            SnippetCategory(name: 'Old', target: SnippetTarget.positive),
          ],
          snippets: const [_sample],
        ),
      );
    }
    final app = AppController(storage: disk, driveService: drive);
    devices.add(app);
    await app.initialize();
    await app.refreshCloudImages(silent: true);
    return app;
  }

  setUp(() async {
    drive = FakeSharedDriveService();
    temp = await Directory.systemTemp.createTemp('drive_workflow_');
  });
  tearDown(() async {
    for (final d in devices) {
      d.dispose();
    }
    devices.clear();
    await temp.delete(recursive: true);
  });

  test('Two devices merge a rename and an offline edit, restart, revert and republish', () async {
    final a = await open('A');
    final b = await open('B');
    expect((await a.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    expect((await b.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    final initial = (await a.listDriveHistory()).first;
    a.renameCategory('Old', 'New');
    b.upsertSnippet(b.snippets.single.copyWith(content: 'clouds'));
    expect((await a.syncGoogleDriveNow(silent: true)).uploadedSnapshot, isTrue);
    expect((await b.syncGoogleDriveNow(silent: true)).uploadedSnapshot, isTrue);
    expect((await a.syncGoogleDriveNow(silent: true)).uploadedSnapshot, isTrue);
    for (final c in [a, b]) {
      expect(c.snippets.single.content, 'clouds');
      expect(c.categories.map((x) => x.name), ['角色词', 'New']);
      expect(c.defaultSnippetCategoryName, 'New');
      expect(c.snippets.single.category, 'New');
      expect(c.exportBackupJson(), isNot(contains('syncBaseline')));
    }
    final before = Map.of(drive.snapshotsByFileName);
    devices.remove(a);
    a.dispose();
    final reopened = await open('A', existing: true);
    expect(reopened.drive.syncBaseline['snippet/sample'], isNotNull);
    reopened.updateDriveConfig(
      reopened.drive.copyWith(
        autoSync: true,
        conflictPolicy: DriveConflictPolicy.remote,
      ),
    );
    await reopened.restoreDriveHistory(initial);
    expect(reopened.snippets.single.content, 'blue');
    expect(reopened.categories.map((x) => x.name), ['角色词', 'Old']);
    expect(reopened.drive.autoSync, isFalse);
    expect(reopened.drive.conflictPolicy, DriveConflictPolicy.ask);
    expect(drive.snapshotsByFileName, before);
    expect((await reopened.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    expect((await b.syncGoogleDriveNow()).uploadedSnapshot, isTrue);
    expect(b.snippets.single.content, 'blue');
    expect(b.categories.map((x) => x.name), ['角色词', 'Old']);
    expect((await reopened.listDriveHistory()).length, greaterThan(1));
  });

  test(
    'A peer updating during manual conflict review invalidates the choice',
    () async {
      final a = await open('A');
      final b = await open('B');
      await a.syncGoogleDriveNow();
      await b.syncGoogleDriveNow();
      a.upsertSnippet(_sample.copyWith(content: 'A edits'));
      b.upsertSnippet(_sample.copyWith(content: 'B edits'));
      await b.syncGoogleDriveNow();
      final previous = a.drive.syncBaseline;
      final before = drive.snapshotsByFileName['nai-desktop-sync-A.json'];
      expect(
        (await a.syncGoogleDriveNow(silent: true)).uploadedSnapshot,
        isFalse,
      );
      final result = await a.syncGoogleDriveNow(
        resolveDetails: (details) async {
          expect(details.single.key, 'snippet/sample');
          b.upsertSnippet(_sample.copyWith(content: 'B edits again'));
          await b.syncGoogleDriveNow();
          return {details.single.key: DriveConflictPolicy.remote};
        },
      );
      expect(result.uploadedSnapshot, isFalse);
      expect(a.snippets.single.content, 'A edits');
      expect(a.drive.syncBaseline, previous);
      expect(drive.snapshotsByFileName['nai-desktop-sync-A.json'], before);
      expect(
        (await a.syncGoogleDriveNow(
          resolveDetails: (details) async {
            expect(details.single.remote!['content'], 'B edits again');
            return {details.single.key: DriveConflictPolicy.remote};
          },
        )).uploadedSnapshot,
        isTrue,
      );
      expect(a.snippets.single.content, 'B edits again');
    },
  );

  test(
    'Scope and partial-sync changes do not leak or clear unrelated baselines',
    () async {
      final a = await open('A');
      await a.syncGoogleDriveNow();
      final saved = a.drive.syncBaseline['snippet/sample'];
      expect(saved, isNotNull);
      a.updateDriveConfig(a.drive.copyWith(syncConfig: false));
      await a.syncGoogleDriveNow();
      expect(a.drive.syncBaseline['snippet/sample'], saved);
      a.updateDriveConfig(a.drive.copyWith(rootFolderId: 'other'));
      expect(a.drive.syncBaseline, isEmpty);
      expect(await a.listDriveHistory(), isEmpty);
      await a.disconnectGoogleDrive();
      expect(
        a.drive.syncConfig || a.drive.syncStats || a.drive.uploadImages,
        isFalse,
      );
    },
  );
}
