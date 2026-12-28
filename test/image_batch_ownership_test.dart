import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/generation_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/studio_images.dart';
import 'package:novel_ai_desktop/core/services/google_drive_service.dart';
import 'package:novel_ai_desktop/core/services/image_archive.dart';
import 'package:novel_ai_desktop/core/services/novelai_api.dart';
import 'package:novel_ai_desktop/core/services/novelai_auth.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:path/path.dart' as p;

const _first = Preset(
  id: 'dawn',
  name: '晨雾',
  prompt: 'mist',
  seed: 20,
  nSamples: 2,
);
const _second = Preset(id: 'night', name: '夜色', prompt: 'stars', nSamples: 1);
const _target = GoogleDriveConfig(
  accountEmail: 'one@example.invalid',
  rootFolderId: 'folder',
  clientId: 'client',
  accessToken: 'fixture',
  autoSync: false,
  uploadImages: true,
);
const _archive = ArchiveConfig(
  saveRootDir: 'in-memory',
  dirTemplate: '{preset}',
  fileTemplate: '{index}',
);

final _offline = MockClient((_) => throw StateError('Network disabled'));

class _Storage extends StorageService {
  @override
  Future<void> save(AppPersistedState state) async {}
}

class _Auth extends NovelAiAuthService {
  _Auth() : super(client: _offline);

  @override
  Future<AccountSubscription> fetchSubscription(
    String token, {
    String? accountHint,
  }) async => AccountSubscription(
    tier: SubscriptionTier.opus,
    active: true,
    checkedAt: DateTime.now(),
    fixedAnlas: 0,
    purchasedAnlas: 0,
  );
}

class _Gate {
  final _entered = Completer<void>();
  final _release = Completer<void>();

  Future<void> get entered =>
      _entered.future.timeout(const Duration(seconds: 3));
  void release() => _release.complete();
  Future<void> pause() {
    _entered.complete();
    return _release.future;
  }
}

class _Images extends NovelAiImageService {
  _Images() : super(client: _offline);
  final requests = <GenerationConfig>[];
  final gate = _Gate();
  int? pauseAt;

  @override
  Future<List<GeneratedImageResult>> generate({
    required String token,
    required GenerationConfig config,
    StudioImages images = const StudioImages(),
  }) async {
    final call = requests.length;
    requests.add(config);
    if (call == pauseAt) await gate.pause();
    return [
      for (var i = 0; i < config.nSamples; i++)
        GeneratedImageResult(
          bytes: Uint8List.fromList([call, i]),
          seed: (config.seed ?? 0) + i,
          createdAt: DateTime.utc(2026),
          modelId: config.resolvedApiModelId,
          width: 1,
          height: 1,
          prompt: config.prompt,
          negativePrompt: '',
        ),
    ];
  }
}

class _Archive extends ImageArchiveService {
  final saves = <({String preset, String batch, int index})>[];
  final templates = <(String?, String?)>[];
  final gate = _Gate();
  int? pauseAt;

  @override
  Future<String> savePng({
    required Uint8List bytes,
    required ArchiveConfig config,
    required DateTime when,
    required String presetName,
    required String batchId,
    required int index,
    required int? seed,
    String? overrideDirTemplate,
    String? overrideFileTemplate,
  }) async {
    saves.add((preset: presetName, batch: batchId, index: index));
    templates.add((overrideDirTemplate, overrideFileTemplate));
    if (index == pauseAt) await gate.pause();
    return p.join(config.saveRootDir, presetName, '$index.png');
  }
}

class _Drive extends GoogleDriveService {
  _Drive() : super(client: _offline);
  final uploads = <({GoogleDriveConfig target, String path})>[];

  @override
  Future<({String fileId, String fileName, GoogleDriveConfig updatedConfig})>
  uploadPng({
    required GoogleDriveConfig config,
    required String relativePath,
    required Uint8List bytes,
  }) async {
    uploads.add((target: config, path: relativePath));
    return (
      fileId: 'id-${uploads.length}',
      fileName: p.basename(relativePath),
      updatedConfig: config,
    );
  }
}

class _Controller extends AppController {
  _Controller(_Images images, _Archive archive, _Drive drive)
    : super(
        storage: _Storage(),
        imageService: images,
        archiveService: archive,
        driveService: drive,
        authService: _Auth(),
      );

  @override
  Future<void> refreshGallery() async {}

  @override
  Future<CloudGalleryRefreshResult> checkCloudImagesForUpdates({
    bool silent = true,
    bool force = false,
  }) async => const CloudGalleryRefreshResult();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Images images;
  late _Archive archive;
  late _Drive drive;
  late _Controller app;
  setUp(() {
    images = _Images();
    archive = _Archive();
    drive = _Drive();
    app = _Controller(images, archive, drive)
      ..updateArchiveConfig(_archive)
      ..setSubscriptionPollingPaused(true);
    addTearDown(app.dispose);
  });

  test(
    'undo restores the previous preset identity, including no preset',
    () async {
      app.applyPresetToStudio(_first);
      app.undoStudioChange();
      expect(app.activePresetName, isEmpty);
      await app.generateImages();
      expect(archive.saves.single.preset, '默认');
      app.applyPresetToStudio(_first);
      app.applyPresetToStudio(_second);
      expect(app.activePresetName, _second.name);
      app.undoStudioChange();
      expect(app.activePresetName, _first.name);
      expect(app.config.prompt, _first.prompt);
      await app.generateImages();
      expect(archive.saves.skip(1).map((e) => e.preset), [
        _first.name,
        _first.name,
      ]);
    },
  );

  test('native batch retains its preset in local and Drive paths through a token refresh', () async {
    app.updateDriveConfig(_target);
    app.applyPresetToStudio(_first);
    images.pauseAt = 0;
    final batch = app.generateImages();
    await images.gate.entered;
    app.applyPresetToStudio(_second);
    app.updateDriveConfig(_target.copyWith(accessToken: 'renewed'));
    images.gate.release();
    final results = await batch;
    expect(images.requests.single.nSamples, 2);
    expect(results.map((r) => r.prompt), [_first.prompt, _first.prompt]);
    expect(app.activePresetName, _second.name);
    expect(archive.saves.map((e) => e.preset), [_first.name, _first.name]);
    expect(archive.saves.map((e) => e.batch).toSet(), hasLength(1));
    expect(drive.uploads.map((e) => e.path), [
      p.join(_first.name, '01.png'),
      p.join(_first.name, '02.png'),
    ]);
    expect(
      drive.uploads.every((e) => e.target.accessToken == 'renewed'),
      isTrue,
    );
    expect(results.every(app.hasGeneratedCloudCopy), isTrue);
    await app.generateImages();
    expect(archive.saves.last.preset, _second.name);
    expect(drive.uploads.last.path, p.join(_second.name, '01.png'));
  });

  test(
    'manual save uses the original preset even after switching presets twice',
    () async {
      app.updateArchiveConfig(_archive.copyWith(autoSave: false));
      app.applyPresetToStudio(_first);
      images.pauseAt = 0;
      final batch = app.generateImages();
      await images.gate.entered;
      app.applyPresetToStudio(_second);
      images.gate.release();
      final results = await batch;
      expect(archive.saves, isEmpty);
      app.applyPresetToStudio(_second.copyWith(name: '星空'));
      await app.ensureGeneratedImageSaved(results.last);
      expect(archive.saves.single.preset, _first.name);
      expect(archive.saves.single.index, 1);
    },
  );

  test(
    'custom archive fields survive round trip, undo and deferred saves',
    () async {
      final folder = Preset.fromJson(
        _second.copyWith(customDirTemplate: r'海边\{preset}').toJson(),
      );
      final name = Preset.fromJson(
        _second.copyWith(customFileTemplate: '月亮_{index}').toJson(),
      );
      app.updateDriveConfig(_target);
      app.applyPresetToStudio(folder);
      app.applyPresetToStudio(name);
      app.undoStudioChange();
      await app.generateImages();
      expect(archive.templates.single, (r'海边\{preset}', null));
      expect(drive.uploads.single.path, p.join('海边', '夜色', '01.png'));
      app.updateArchiveConfig(_archive.copyWith(autoSave: false));
      app.applyPresetToStudio(name);
      final deferred = (await app.generateImages()).single;
      app.applyPresetToStudio(folder);
      await app.ensureGeneratedImageSaved(deferred);
      expect(archive.templates.last, (null, '月亮_{index}'));
      expect(drive.uploads.last.path, p.join('夜色', '月亮_01.png'));
    },
  );

  final other = _target.copyWith(accountEmail: 'two@example.invalid');
  final anonymous = _target.copyWith(accountEmail: '');
  final disabled = _target.copyWith(uploadImages: false);
  for (final entry in <String, (GoogleDriveConfig, GoogleDriveConfig)>{
    'account changes': (_target, other),
    'root folder changes': (_target, _target.copyWith(rootFolderId: 'another')),
    'client changes': (_target, _target.copyWith(clientId: 'another')),
    'anonymous grant changes': (
      anonymous,
      anonymous.copyWith(accessToken: 'another'),
    ),
    'upload is disabled': (_target, disabled),
    'upload was initially disabled': (disabled, _target),
    'Drive connects after generation starts': (
      const GoogleDriveConfig(),
      _target,
    ),
    'Drive disconnects during generation': (_target, const GoogleDriveConfig()),
  }.entries) {
    test('no retroactive upload when ${entry.key}', () async {
      app.updateDriveConfig(entry.value.$1);
      app.applyPresetToStudio(_first);
      images.pauseAt = 0;
      final batch = app.generateImages();
      await images.gate.entered;
      app.updateDriveConfig(entry.value.$2);
      images.gate.release();
      final results = await batch;
      expect(results, hasLength(2));
      expect(results.every((e) => e.savedPath != null), isTrue);
      expect(drive.uploads, isEmpty);
      expect(results.any(app.hasGeneratedCloudCopy), isFalse);
      expect(app.pendingDriveUploads, 0);
    });
  }

  test('a Drive switch while saving locally affects neither this result nor later items', () async {
    app.updateDriveConfig(_target);
    app.applyPresetToStudio(_first);
    archive.pauseAt = 0;
    final batch = app.generateImages();
    await archive.gate.entered;
    app.applyPresetToStudio(_second);
    app.updateDriveConfig(other);
    archive.gate.release();
    final results = await batch;
    expect(drive.uploads, isEmpty);
    expect(results.any(app.hasGeneratedCloudCopy), isFalse);
    expect(archive.saves.map((e) => e.preset), [_first.name, _first.name]);
    await app.generateImages();
    expect(drive.uploads.single.target.accountEmail, other.accountEmail);
    expect(drive.uploads.single.path, p.join(_second.name, '01.png'));
  });

  test('Opus queue keeps the first upload and never redirects the second to a different account', () async {
    await app.loginWithToken('fixture');
    app.updateDriveConfig(_target);
    app.applyPresetToStudio(_first);
    images.pauseAt = 1;
    final batch = app.generateImages();
    await images.gate.entered;
    expect(app.batchProgressCurrent, 2);
    expect(app.batchProgressTotal, 2);
    expect(drive.uploads.single.target.accountEmail, _target.accountEmail);
    app.applyPresetToStudio(_second);
    app.updateDriveConfig(other);
    images.gate.release();
    final results = await batch;
    expect(images.requests.map((e) => e.nSamples), [1, 1]);
    expect(results.map((r) => r.seed), [20, 21]);
    expect(archive.saves.map((e) => e.preset), [_first.name, _first.name]);
    expect(drive.uploads, hasLength(1));
    expect(app.hasGeneratedCloudCopy(results.first), isTrue);
    expect(app.hasGeneratedCloudCopy(results.last), isFalse);
  });

  test('a stale NovelAI session does not upload its late results', () async {
    await app.loginWithToken('fixture');
    app.updateDriveConfig(_target);
    app.applyPresetToStudio(_second);
    images.pauseAt = 0;
    final batch = app.generateImages();
    await images.gate.entered;
    await app.logout();
    images.gate.release();
    final results = await batch;
    expect(results.single.savedPath, isNotNull);
    expect(app.hasGeneratedCloudCopy(results.single), isFalse);
    expect(drive.uploads, isEmpty);
  });
}
