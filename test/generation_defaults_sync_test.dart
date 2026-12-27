import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/generation_defaults.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/services/drive_restore.dart';
import 'package:novel_ai_desktop/core/services/drive_sync.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';

void main() {
  final storage = StorageService();
  AppPersistedState device(NaiModel model, int stamp, {bool sync = true}) =>
      AppPersistedState(
        drive: GoogleDriveConfig(syncConfig: sync),
        generationDefaults: GenerationDefaults.fromConfig(
          GenerationConfig(
            model: model,
            width: 1216,
            height: 832,
            prompt: 'private draft',
            negativePrompt: 'private negative',
            seed: 1234567,
          ),
          updatedAt: stamp,
        ),
      );
  final local = device(NaiModel.v45Full, 100);
  final newer = device(NaiModel.v5Full, 200);
  final export = storage.buildPortableBackupJson;
  final old = export(const AppPersistedState());

  test('Only whitelisted defaults travel with a configuration snapshot', () {
    final raw = export(newer);
    expect(raw, isNot(contains('private')));
    final prefs = jsonDecode(raw)['prefs'] as Map;
    expect(prefs.keys, contains('generationDefaults'));
    expect(prefs['generationDefaults'], isNot(contains('seed')));
    expect(prefs.keys, isNot(contains('closeToTray')));
    expect(prefs.keys, isNot(contains('rememberWindow')));
    prefs['generationDefaults']['accessToken'] = 'private-test-marker';
    final filtered = StorageService.buildPartialDriveSnapshot(
      localPayloadJson: old,
      previousPayloadJson: jsonEncode({'prefs': prefs}),
      syncConfig: false,
    );
    expect(filtered, isNot(contains('private-test-marker')));
    final read = storage.parseBackupJson(filtered).generationDefaults;
    expect(read.toJson(), newer.generationDefaults.toJson());
    expect(storage.parseBackupJson(old).generationDefaults.updatedAt, 0);
  });

  test('Sync follows the configuration switch, timestamps, conflict choices and history', () {
    final plan = DriveSyncPlan(storage, [export(newer), old, export(local)]);
    final merged = plan.resolve(local, DriveConflictPolicy.merge);
    expect(merged.state.generationDefaults.config.model, NaiModel.v5Full);
    expect(merged.conflicts, 1);
    expect(merged.details.single.key, 'settings/generationDefaults');
    final keep = plan.resolve(local, DriveConflictPolicy.local);
    expect(keep.state.generationDefaults.config.model, NaiModel.v45Full);
    expect(keep.state.generationDefaults.updatedAt, greaterThan(200));
    final statsOnly = device(NaiModel.v4Full, 100, sync: false);
    expect(
      plan
          .resolve(statsOnly, DriveConflictPolicy.remote)
          .state
          .generationDefaults
          .config
          .model,
      NaiModel.v4Full,
    );
    final baseline = DriveSyncPlan(storage, [
      export(local),
    ]).syncedRevisionDigests(local);
    final clean = DriveSyncPlan(storage, [
      export(newer),
    ], baseline: baseline).resolve(local, DriveConflictPolicy.ask);
    expect(clean.conflicts, 0);
    expect(clean.state.generationDefaults.config.model, NaiModel.v5Full);
    final reverted = restoreDriveConfiguration(newer, export(local), storage);
    expect(reverted.generationDefaults.config.model, NaiModel.v45Full);
    expect(reverted.generationDefaults.updatedAt, greaterThan(200));
    expect(
      restoreDriveConfiguration(
        newer,
        old,
        storage,
      ).generationDefaults.config.model,
      NaiModel.v5Full,
    );
  });
}
