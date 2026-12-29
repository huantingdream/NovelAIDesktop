import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../l10n/app_strings.dart';
import '../models/account_models.dart';
import '../models/ai_models.dart';
import '../models/drive_models.dart';
import '../models/gallery_models.dart';
import '../models/generation_defaults.dart';
import '../models/workflow_preferences.dart';
import '../models/generation_models.dart';
import '../models/prompt_models.dart';
import '../models/story_models.dart';
import '../models/story_script.dart';
import '../theme/app_theme.dart';
import 'credential_vault.dart';
import 'state_journal.dart';
import 'local_archive.dart';
import 'store_codec.dart';
import 'storage_space.dart';
import 'storage_maintenance.dart';
import 'cache_budget.dart';
import 'network_proxy.dart';
import 'snippet_dedup.dart';
import 'snippet_tree.dart';

class AppPersistedState {
  const AppPersistedState({
    this.themePreset = AppThemePreset.obsidian,
    this.language = AppLanguage.zh,
    this.sidebarExpanded = true,
    this.closeToTray = true,
    this.alwaysShowTrayIcon = true,
    this.rememberWindow = true,
    this.startMinimized = false,
    this.tagSuggestionsEnabled = true,
    this.draftRecoveryEnabled = true,
    this.novelAiToken = '',
    this.apiBaseUrl = 'https://image.novelai.net',
    this.imageBaseUrl = 'https://image.novelai.net',
    this.textBaseUrl = 'https://text.novelai.net',
    this.subscription,
    this.archive = const ArchiveConfig(),
    this.drive = const GoogleDriveConfig(),
    this.proxy = const NetworkProxyConfig(),
    this.snippets = const [],
    this.categories = const [],
    this.deletedCategoryNames = const {},
    this.deletedCategoryTimestamps = const {},
    this.categoryUpdatedAt = const {},
    this.deletedSnippetIds = const {},
    this.deletedPresetIds = const {},
    this.deletedStoryIds = const {},
    this.deletedGalleryCollectionIds = const {},
    this.presets = const [],
    this.aiProfiles = const [],
    this.activeAiProfileId,
    this.usageEvents = const [],
    this.favoriteImagePaths = const {},
    this.galleryCollections = const [],
    this.galleryImageCollections = const {},
    this.galleryImageCollectionsUpdatedAt = const {},
    this.customEstimateCost = 17,
    this.generationDefaults = const GenerationDefaults(),
    this.workflow = const WorkflowPreferences(),
    this.localPreferences = const LocalPreferences(),
    this.stories = const [],
    this.activeStoryId,
    this.storyProgress = const {},
    this.storyConfig = const StoryGenerationConfig(),
    this.storyScripts = const [],
    this.storyEvents = const [],
  });

  final AppThemePreset themePreset;
  final AppLanguage language;
  final bool sidebarExpanded;
  final bool closeToTray;
  final bool alwaysShowTrayIcon;
  final bool rememberWindow;
  final bool startMinimized;
  final bool tagSuggestionsEnabled;
  final bool draftRecoveryEnabled;
  final String novelAiToken;
  final String apiBaseUrl;
  final String imageBaseUrl;
  final String textBaseUrl;
  final AccountSubscription? subscription;
  final ArchiveConfig archive;
  final GoogleDriveConfig drive;
  final NetworkProxyConfig proxy;
  final List<Snippet> snippets;
  final List<SnippetCategory> categories;
  // Device-local legacy set kept for backwards compatibility.
  final Set<String> deletedCategoryNames;
  // Synced category tombstones (`categoryName -> deletedAtMs`) and timestamps
  // (`categoryName -> updatedAtMs`) so category deletions, renames, and
  // subgroup removals sync cleanly across devices without resurrecting.
  final Map<String, int> deletedCategoryTimestamps;
  final Map<String, int> categoryUpdatedAt;
  // Tombstones (`id -> deletedAtMs`) synced across devices so deletions never
  // resurrect as duplicates on the next sync.
  final Map<String, int> deletedSnippetIds;
  final Map<String, int> deletedPresetIds;
  final Map<String, int> deletedStoryIds;
  final Map<String, int> deletedGalleryCollectionIds;
  final List<Preset> presets;
  final List<AiProfile> aiProfiles;
  final String? activeAiProfileId;
  final List<UsageEvent> usageEvents;
  final Set<String> favoriteImagePaths;
  final List<GalleryCollection> galleryCollections;
  final Map<String, List<String>> galleryImageCollections;
  final Map<String, int> galleryImageCollectionsUpdatedAt;
  final int customEstimateCost;
  final GenerationDefaults generationDefaults;
  final WorkflowPreferences workflow;
  final LocalPreferences localPreferences;
  final List<StoryDocument> stories;
  final String? activeStoryId;
  final Map<String, StoryProgress> storyProgress;
  final StoryGenerationConfig storyConfig;
  final List<StoryScript> storyScripts;
  final List<StoryUsageEvent> storyEvents;
}

class BackupImportSummary {
  const BackupImportSummary({
    required this.importedPresets,
    required this.importedSnippets,
    required this.importedEvents,
    this.importedStories = 0,
    this.importedGalleryCollections = 0,
    required this.sourceKind,
  });

  final int importedPresets;
  final int importedSnippets;
  final int importedEvents;
  final int importedStories;
  final int importedGalleryCollections;
  final String sourceKind;
}

class StorageService {
  StorageService({this.customFilePath, DeviceKeyReader? keyReader})
    : _vault = CredentialVault(reader: keyReader);
  final CredentialVault _vault;
  final _journal = StateJournal();

  final String? customFilePath;
  Future<void> _saveQueue = Future<void>.value();

  Future<File> _stateFile() async {
    if (customFilePath != null) {
      return File(customFilePath!);
    }
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'novelai_desktop_state.json'));
  }

  Future<Directory> storyAssetDirectory() async =>
      Directory(p.join((await _stateFile()).parent.path, 'StoryAssets'));

  // The local crash checkpoint never enters the app state, backup or Drive.
  Future<File> studioDraftFile() async =>
      File('${(await _stateFile()).path}.studio-draft.json');

  // Reuse only the last committed generation. Older references may have
  // legitimately been collected by the time a later undo is saved.
  final _savedBooks = Map<StoryDocument, String>.identity();
  String? _savedUsage;
  List<UsageEvent> _images = const [];
  List<StoryUsageEvent> _runs = const [];
  int _pending = 0;
  final _maintenance = StorageMaintenance();
  Future<StorageSpace> inspectStorage(CacheBudget cache) async {
    await _saveQueue.catchError((_) {});
    return _maintenance.inspect(await _stateFile(), _journal, cache);
  }

  Future<StorageSpace> cleanStorage(
    StorageSpace preview,
    CacheBudget cache, {
    bool clearCache = false,
  }) async {
    await _saveQueue.catchError((_) {});
    return _maintenance.clean(
      await _stateFile(),
      _journal,
      cache,
      preview,
      clearCache: clearCache,
    );
  }

  Future<StoreBatch> _split(String snapshot) async {
    if (snapshot.length < 65536) return StoreCodec.split(snapshot);
    return Isolate.run(() => StoreCodec.split(snapshot));
  }

  void _remember(
    List<StoryDocument> stories,
    List<String> names,
    String? usage,
    List<UsageEvent> images,
    List<StoryUsageEvent> runs,
  ) {
    _images = List.of(images);
    _runs = List.of(runs);
    _savedUsage = usage;
    _savedBooks.clear();
    if (stories.length != names.length) return;
    for (var i = 0; i < names.length; i++) {
      _savedBooks[stories[i]] = names[i];
    }
  }

  Future<List<String>> _expand(File file, JsonObject json) async {
    if (json['version'] == StoreCodec.version) {
      final names = await LocalArchive(file).hydrate(json);
      _validate(json);
      return names;
    }
    if (json.containsKey(StoreCodec.shelf) ||
        json.containsKey(StoreCodec.usage) ||
        json.containsKey('deletionArchive')) {
      throw const FormatException();
    }
    return const [];
  }

  Future<AppPersistedState> load() async {
    await _saveQueue.catchError((_) {});
    File? file;
    try {
      file = await _stateFile();
      final raw = await _journal.read(file);
      if (raw == null) {
        if (await StateJournal.previous(file).exists() ||
            await LocalArchive(file).exists()) {
          throw const FormatException();
        }
        _journal.accepted();
        return _defaultInitialState();
      }
      final json = _decode(raw);
      if (json.isEmpty &&
          (await StateJournal.previous(file).exists() ||
              await LocalArchive(file).exists())) {
        throw const FormatException();
      }
      var usage = json[StoreCodec.usage] as String?;
      var names = await _expand(file, json);
      await _vault.unlock(json);
      final state = _parseState(json);
      _journal.accepted();
      if (json.isNotEmpty && json['version'] != StoreCodec.version) {
        // Split the validated original maps, not model defaults. Keep fields
        // unknown to this release intact during the upgrade.
        json.remove('credentialBox');
        await _vault.protect(json);
        final batch = await _split(jsonEncode(json));
        await LocalArchive(file).commit(_journal, batch, migration: true);
        names = batch.books;
        usage = batch.config[StoreCodec.usage] as String?;
      }
      _remember(
        state.stories,
        names,
        usage,
        state.usageEvents,
        state.storyEvents,
      );
      return state;
    } on StateReadFailure catch (e) {
      _journal.block(newer: e.newer);
      rethrow;
    } catch (e) {
      _journal.block();
      throw StateReadFailure(
        locked: e is VaultUnavailable,
        hasPrevious: file != null && await StateJournal.previous(file).exists(),
      );
    }
  }

  static Map<String, dynamic> _decode(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final version = int.tryParse((data['version'] ?? 1).toString());
    if (version == null || version > StoreCodec.version) {
      throw const StateReadFailure(newer: true);
    }
    _validate(data);
    return data;
  }

  static void _validate(JsonObject data) {
    for (final key in [
      'archive',
      'drive',
      'proxy',
      'storyConfig',
      'generationDefaults',
    ]) {
      if (data[key] != null && data[key] is! Map) throw const FormatException();
    }
    for (final key in [
      'stories',
      'snippets',
      'presets',
      'aiProfiles',
      'galleryCollections',
    ]) {
      final values = data[key];
      final seen = <String>{};
      if (values != null &&
          (values is! List ||
              values.any(
                (e) =>
                    e is! Map ||
                    (e['id'] ?? '').toString().isEmpty ||
                    key == 'aiProfiles' && !seen.add(e['id'].toString()),
              ))) {
        throw const FormatException();
      }
    }
  }

  /// Called only after an explicit choice on the startup recovery screen.
  Future<void> recover({bool previous = false, bool resetLogin = false}) async {
    final file = await _stateFile();
    final json = previous
        ? _decode(await StateJournal.previous(file).readAsString())
        : resetLogin
        ? _decode(await file.readAsString())
        : <String, dynamic>{};
    await _expand(file, json);
    CredentialVault.detach(json);
    json.remove('credentialBox');
    json.remove('subscription');
    if (json['drive'] case final Map<String, dynamic> drive) {
      json['drive'] = GoogleDriveConfig.fromJson(drive).disconnected().toJson()
        ..remove('accessToken')
        ..remove('refreshToken')
        ..remove('clientSecret');
    }
    _parseState(json);
    // Explicit recovery clears the login. Keep the old device key intact,
    // even when it may only be temporarily locked. Future sign-ins use a
    // separate slot and create a key only when credentials are saved.
    json['credentialKeyId'] = const Uuid().v4().replaceAll('-', '');
    final batch = await _split(jsonEncode(json));
    await LocalArchive(file).commit(_journal, batch, recovery: true);
    _vault.selectKey(json);
  }

  AppPersistedState _parseState(Map<String, dynamic> json) {
    final snippets = (json['snippets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(Snippet.fromJson)
        .where((s) => s.id.isNotEmpty)
        .toList();
    final categories = (json['categories'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SnippetCategory.fromJson)
        .where((c) => c.name.isNotEmpty)
        .toList();
    final presets = (json['presets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(Preset.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    final aiProfiles = (json['aiProfiles'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AiProfile.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    final usageEvents = (json['usageEvents'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(UsageEvent.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();
    final favorites = (json['favoriteImagePaths'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toSet();
    final galleryCollections =
        (json['galleryCollections'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GalleryCollection.fromJson)
            .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
            .toList();
    final galleryImageCollections = _parseImageCollectionMap(
      json['galleryImageCollections'],
      keepEmpty: true,
    );
    final galleryImageCollectionsUpdatedAt = <String, int>{};
    for (final entry in _parseTimestampMap(
      json['galleryImageCollectionsUpdatedAt'],
    ).entries) {
      final norm = SyncDedupHelper.normalizeGalleryImageKey(entry.key);
      if (norm.isNotEmpty &&
          entry.value > (galleryImageCollectionsUpdatedAt[norm] ?? 0)) {
        galleryImageCollectionsUpdatedAt[norm] = entry.value;
      }
    }
    final deletedCategoryTimestamps = _parseTimestampMap(
      json['deletedCategoryTimestamps'],
    );
    final categoryUpdatedAt = _parseTimestampMap(json['categoryUpdatedAt']);
    final deletedSnippetIds = _parseTimestampMap(json['deletedSnippetIds']);
    final deletedPresetIds = _parseTimestampMap(json['deletedPresetIds']);
    final deletedStoryIds = _parseTimestampMap(json['deletedStoryIds']);
    final deletedGalleryCollectionIds = _parseTimestampMap(
      json['deletedGalleryCollectionIds'],
    );
    final stories = (json['stories'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(StoryDocument.fromJson)
        .where((s) => s.id.isNotEmpty)
        .toList();
    final storyEvents = (json['storyEvents'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(StoryUsageEvent.fromJson)
        .where((e) => e.id.isNotEmpty)
        .toList();

    return AppPersistedState(
      themePreset: AppThemePreset.fromString(json['themePreset']?.toString()),
      language: AppLanguage.fromString(json['language']?.toString()),
      sidebarExpanded: json['sidebarExpanded'] != false,
      closeToTray: json['closeToTray'] != false,
      alwaysShowTrayIcon: json['alwaysShowTrayIcon'] != false,
      rememberWindow: json['rememberWindow'] != false,
      startMinimized: json['startMinimized'] == true,
      tagSuggestionsEnabled: json['tagSuggestionsEnabled'] != false,
      draftRecoveryEnabled: json['draftRecoveryEnabled'] != false,
      novelAiToken: (json['novelAiToken'] ?? '').toString(),
      apiBaseUrl: (() {
        final saved = (json['apiBaseUrl'] ?? '').toString().trim();
        if (saved.isEmpty || saved == 'https://api.novelai.net') {
          return 'https://image.novelai.net';
        }
        return saved;
      })(),
      imageBaseUrl: (json['imageBaseUrl'] ?? 'https://image.novelai.net')
          .toString(),
      textBaseUrl: (json['textBaseUrl'] ?? 'https://text.novelai.net')
          .toString(),
      subscription: json['subscription'] is Map<String, dynamic>
          ? AccountSubscription.fromJson(
              json['subscription'] as Map<String, dynamic>,
            )
          : null,
      archive: json['archive'] is Map<String, dynamic>
          ? ArchiveConfig.fromJson(json['archive'] as Map<String, dynamic>)
          : const ArchiveConfig(),
      drive: json['drive'] is Map<String, dynamic>
          ? GoogleDriveConfig.fromJson(json['drive'] as Map<String, dynamic>)
          : const GoogleDriveConfig(),
      proxy: json['proxy'] is Map<String, dynamic>
          ? NetworkProxyConfig.fromJson(json['proxy'] as Map<String, dynamic>)
          : const NetworkProxyConfig(),
      snippets: snippets,
      categories: json['categories'] == null
          ? SnippetTreeHelper.defaultCategories
          : categories,
      deletedCategoryNames: (json['deletedCategoryNames'] as List? ?? const [])
          .whereType<String>()
          .toSet(),
      deletedCategoryTimestamps: deletedCategoryTimestamps,
      categoryUpdatedAt: categoryUpdatedAt,
      deletedSnippetIds: deletedSnippetIds,
      deletedPresetIds: deletedPresetIds,
      deletedStoryIds: deletedStoryIds,
      deletedGalleryCollectionIds: deletedGalleryCollectionIds,
      presets: presets,
      aiProfiles: aiProfiles,
      activeAiProfileId: json['activeAiProfileId']?.toString(),
      usageEvents: usageEvents,
      favoriteImagePaths: favorites,
      galleryCollections: galleryCollections,
      galleryImageCollections: galleryImageCollections,
      galleryImageCollectionsUpdatedAt: galleryImageCollectionsUpdatedAt,
      customEstimateCost:
          num.tryParse(json['customEstimateCost'].toString())?.toInt() ?? 17,
      workflow: WorkflowPreferences.read(json['workflow']),
      localPreferences: LocalPreferences.read(json['localPreferences']),
      generationDefaults: json['generationDefaults'] is Map<String, dynamic>
          ? GenerationDefaults.fromJson(
              json['generationDefaults'] as Map<String, dynamic>,
            )
          : const GenerationDefaults(),
      stories: stories.isEmpty
          ? defaultStarterStories()
                .where((s) => !deletedStoryIds.containsKey(s.id))
                .toList()
          : stories,
      activeStoryId: json['activeStoryId']?.toString(),
      storyProgress: StoryProgress.read(json['storyProgress']),
      storyScripts: StoryScript.readList(json['storyScripts']),
      storyConfig: json['storyConfig'] is Map<String, dynamic>
          ? StoryGenerationConfig.fromJson(
              json['storyConfig'] as Map<String, dynamic>,
            )
          : const StoryGenerationConfig(),
      storyEvents: storyEvents,
    );
  }

  Future<void> save(AppPersistedState state) {
    final books = List<StoryDocument>.of(state.stories);
    final images = List.of(state.usageEvents);
    final runs = List.of(state.storyEvents);
    final reuseUsage =
        _pending == 0 &&
        _savedUsage != null &&
        listEquals(_images, images) &&
        listEquals(_runs, runs);
    final payload = <String, dynamic>{
      'version': StoreCodec.version,
      'themePreset': state.themePreset.name,
      'language': state.language.name,
      'sidebarExpanded': state.sidebarExpanded,
      'closeToTray': state.closeToTray,
      'alwaysShowTrayIcon': state.alwaysShowTrayIcon,
      'rememberWindow': state.rememberWindow,
      'startMinimized': state.startMinimized,
      'tagSuggestionsEnabled': state.tagSuggestionsEnabled,
      'draftRecoveryEnabled': state.draftRecoveryEnabled,
      'novelAiToken': state.novelAiToken,
      'apiBaseUrl': state.apiBaseUrl,
      'imageBaseUrl': state.imageBaseUrl,
      'textBaseUrl': state.textBaseUrl,
      if (state.subscription != null)
        'subscription': state.subscription!.toJson(),
      'archive': state.archive.toJson(),
      'drive': state.drive.toJson(),
      'proxy': state.proxy.toJson(),
      'snippets': state.snippets.map((e) => e.toJson()).toList(),
      'categories': state.categories.map((e) => e.toJson()).toList(),
      if (state.deletedCategoryNames.isNotEmpty)
        'deletedCategoryNames': state.deletedCategoryNames.toList(),
      if (state.deletedCategoryTimestamps.isNotEmpty)
        'deletedCategoryTimestamps': SyncDedupHelper.pruneTombstones(
          state.deletedCategoryTimestamps,
        ),
      if (state.categoryUpdatedAt.isNotEmpty)
        'categoryUpdatedAt': state.categoryUpdatedAt,
      if (state.deletedSnippetIds.isNotEmpty)
        'deletedSnippetIds': SyncDedupHelper.pruneTombstones(
          state.deletedSnippetIds,
        ),
      if (state.deletedPresetIds.isNotEmpty)
        'deletedPresetIds': SyncDedupHelper.pruneTombstones(
          state.deletedPresetIds,
        ),
      if (state.deletedStoryIds.isNotEmpty)
        'deletedStoryIds': SyncDedupHelper.pruneTombstones(
          state.deletedStoryIds,
        ),
      if (state.deletedGalleryCollectionIds.isNotEmpty)
        'deletedGalleryCollectionIds': SyncDedupHelper.pruneTombstones(
          state.deletedGalleryCollectionIds,
        ),
      'presets': state.presets.map((e) => e.toJson()).toList(),
      'aiProfiles': state.aiProfiles
          .map((e) => e.toJson(includeKey: true))
          .toList(),
      'activeAiProfileId': state.activeAiProfileId,
      if (reuseUsage)
        StoreCodec.usage: _savedUsage
      else
        'usageEvents': images.map((e) => e.toJson()).toList(),
      'favoriteImagePaths': state.favoriteImagePaths.toList(),
      if (state.galleryCollections.isNotEmpty)
        'galleryCollections': state.galleryCollections
            .map((e) => e.toJson())
            .toList(),
      if (state.galleryImageCollections.isNotEmpty)
        'galleryImageCollections': state.galleryImageCollections,
      if (state.galleryImageCollectionsUpdatedAt.isNotEmpty)
        'galleryImageCollectionsUpdatedAt':
            state.galleryImageCollectionsUpdatedAt,
      'customEstimateCost': state.customEstimateCost,
      'generationDefaults': state.generationDefaults.toJson(),
      'workflow': state.workflow.toJson(),
      'localPreferences': state.localPreferences.toJson(),
      'stories': [
        for (final e in books)
          (_pending == 0 ? _savedBooks[e] : null) ?? e.toJson(),
      ],
      'activeStoryId': state.activeStoryId,
      'storyProgress': {
        for (final e in state.storyProgress.entries) e.key: e.value.toJson(),
      },
      'storyConfig': state.storyConfig.toJson(),
      'storyScripts': state.storyScripts.map((e) => e.toJson()).toList(),
      if (!reuseUsage && runs.isNotEmpty)
        'storyEvents': runs.map((e) => e.toJson()).toList(),
    };
    // Freeze mutable lists before asynchronous keychain or disk work.
    final snapshot = jsonEncode(payload);
    _pending++;
    _saveQueue = _saveQueue
        .catchError((_) {})
        .then((_) async {
          final batch = await _split(snapshot);
          await _vault.protect(batch.config);
          await LocalArchive(await _stateFile()).commit(_journal, batch);
          _remember(
            books,
            batch.books,
            batch.config[StoreCodec.usage] as String?,
            images,
            runs,
          );
        })
        .whenComplete(() => _pending--);
    return _saveQueue;
  }

  /// Exports a portable JSON backup strictly excluding NovelAI tokens and AI API keys.
  /// Compatible with `novelai-chrome-assistant` backup schema (`kind: novelai-assistant`),
  /// including inline `{ id, deleted: true, updatedAt }` tombstones.
  String buildPortableBackupJson(
    AppPersistedState state, {
    bool storiesOnly = false,
  }) {
    final activePresetIds = state.presets.map((e) => e.id).toSet();
    final activeSnippetIds = state.snippets.map((e) => e.id).toSet();
    final activeStoryIds = state.stories.map((e) => e.id).toSet();
    final activeCollectionIds = state.galleryCollections
        .map((e) => e.id)
        .toSet();

    final presetPayload = <Map<String, dynamic>>[
      ...state.presets.map((e) => e.toJson()),
      for (final e in SyncDedupHelper.pruneTombstones(
        state.deletedPresetIds,
      ).entries)
        if (!activePresetIds.contains(e.key))
          {'id': e.key, 'deleted': true, 'updatedAt': e.value},
    ];
    final snippetPayload = <Map<String, dynamic>>[
      ...state.snippets.map((e) => e.toJson()),
      for (final e in SyncDedupHelper.pruneTombstones(
        state.deletedSnippetIds,
      ).entries)
        if (!activeSnippetIds.contains(e.key))
          {'id': e.key, 'deleted': true, 'updatedAt': e.value},
    ];
    final storyPayload = <Map<String, dynamic>>[
      ...state.stories.map((e) => e.toPortableJson()),
      for (final e in SyncDedupHelper.pruneTombstones(
        state.deletedStoryIds,
      ).entries)
        if (!activeStoryIds.contains(e.key))
          {'id': e.key, 'deleted': true, 'updatedAt': e.value},
    ];
    if (storiesOnly) {
      final now = DateTime.now().millisecondsSinceEpoch;
      return const JsonEncoder.withIndent('  ').convert({
        'kind': 'novelai-stories',
        'version': 1,
        'exportedAt': now,
        'updatedAt': now,
        'stories': storyPayload,
        if (state.storyEvents.isNotEmpty)
          'storyEvents': state.storyEvents.map((e) => e.toJson()).toList(),
      });
    }
    final galleryCollectionPayload = <Map<String, dynamic>>[
      ...state.galleryCollections.map((e) => e.toJson()),
      for (final e in SyncDedupHelper.pruneTombstones(
        state.deletedGalleryCollectionIds,
      ).entries)
        if (!activeCollectionIds.contains(e.key))
          {'id': e.key, 'deleted': true, 'updatedAt': e.value},
    ];

    final normalizedGalleryMap = <String, List<String>>{};
    final normalizedGalleryTs = <String, int>{};
    for (final entry in state.galleryImageCollections.entries) {
      final normKey = SyncDedupHelper.normalizeGalleryImageKey(entry.key);
      if (normKey.isEmpty) continue;
      final ts = state.galleryImageCollectionsUpdatedAt[entry.key] ?? 0;
      if (entry.value.isEmpty && ts == 0) continue;
      normalizedGalleryMap[normKey] = entry.value.toSet().toList()..sort();
      if (ts > 0 && ts > (normalizedGalleryTs[normKey] ?? 0)) {
        normalizedGalleryTs[normKey] = ts;
      }
    }
    for (final entry in state.galleryImageCollectionsUpdatedAt.entries) {
      final normKey = SyncDedupHelper.normalizeGalleryImageKey(entry.key);
      if (normKey.isEmpty || entry.value <= 0) continue;
      if (entry.value > (normalizedGalleryTs[normKey] ?? 0)) {
        normalizedGalleryTs[normKey] = entry.value;
      }
      normalizedGalleryMap.putIfAbsent(normKey, () => const []);
    }

    final activeCatNames = state.categories.map((c) => c.name.trim()).toSet();
    final exportedDeletedCats = <String, int>{
      for (final e in SyncDedupHelper.pruneTombstones(
        state.deletedCategoryTimestamps,
      ).entries)
        if (!activeCatNames.contains(e.key)) e.key: e.value,
    };
    final exportedCatUpdatedAt = <String, int>{
      for (final e in state.categoryUpdatedAt.entries)
        if (activeCatNames.contains(e.key) && e.value > 0) e.key: e.value,
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'kind': 'novelai-assistant',
      'source': 'novelai-desktop',
      'version': 1,
      'exportedAt': now,
      'updatedAt': now,
      'presets': presetPayload,
      'snippets': snippetPayload,
      'prefs': {
        if (state.workflow.updatedAt > 0) 'workflow': state.workflow.toJson(),
        if (state.generationDefaults.updatedAt > 0)
          'generationDefaults': state.generationDefaults.toJson(),
        'archive': {
          'dir': state.archive.dirTemplate,
          'file': state.archive.fileTemplate,
        },
        'snippetCategories': state.categories.map((e) => e.toJson()).toList(),
        if (exportedDeletedCats.isNotEmpty)
          'deletedSnippetCategories': exportedDeletedCats,
        if (exportedCatUpdatedAt.isNotEmpty)
          'snippetCategoryUpdatedAt': exportedCatUpdatedAt,
        if (galleryCollectionPayload.isNotEmpty)
          'galleryCollections': galleryCollectionPayload,
        if (normalizedGalleryMap.isNotEmpty)
          'galleryImageCollections': normalizedGalleryMap,
        if (normalizedGalleryTs.isNotEmpty)
          'galleryImageCollectionsUpdatedAt': normalizedGalleryTs,
      },
      'events': state.usageEvents.map((e) => e.toJson()).toList(),
      if (storyPayload.isNotEmpty) 'stories': storyPayload,
      if (state.storyEvents.isNotEmpty)
        'storyEvents': state.storyEvents.map((e) => e.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static GenerationDefaults _readDefaults(Object? data) {
    if (data is Map<String, dynamic> &&
        NaiModel.values.any((model) => model.id == data['model'])) {
      return GenerationDefaults.fromJson(data);
    }
    return const GenerationDefaults();
  }

  /// Preserve the disabled section of this device's portable snapshot,
  /// including deletion markers and legacy Chrome field names. Only portable
  /// fields may cross this boundary, never the full local settings object.
  static String buildPartialDriveSnapshot({
    required String localPayloadJson,
    required String? previousPayloadJson,
    required bool syncConfig,
  }) {
    const metadata = ['kind', 'source', 'version', 'exportedAt', 'updatedAt'];
    const statistics = ['events', 'usageEvents', 'storyEvents'];
    const collections = [
      'deletedSnippetCategories',
      'snippetCategoryUpdatedAt',
      'galleryCollections',
      'galleryImageCollections',
      'galleryImageCollectionsUpdatedAt',
    ];
    const configuration = [
      'presets',
      'items',
      'snippets',
      'stories',
      'categories',
      ...collections,
    ];
    const sections = {...configuration, ...statistics, 'prefs', 'settings'};

    Map<String, dynamic> decode(String json) {
      final value = jsonDecode(json);
      if (value is! Map<String, dynamic> ||
          !value.keys.any(sections.contains)) {
        throw const FormatException('无法识别同步快照');
      }
      return value;
    }

    final local = decode(localPayloadJson);
    final previous = previousPayloadJson == null
        ? const <String, dynamic>{}
        : decode(previousPayloadJson);
    final config = syncConfig ? local : previous;
    final stats = syncConfig ? previous : local;
    final payload = <String, dynamic>{
      for (final key in metadata) key: ?local[key],
      for (final key in configuration) key: ?config[key],
      for (final key in statistics) key: ?stats[key],
    };
    for (final key in const ['prefs', 'settings']) {
      final prefs = config[key];
      if (prefs == null) continue;
      if (prefs is! Map) throw const FormatException('同步设置格式错误');
      final archive = prefs['archive'];
      final defaults = _readDefaults(prefs['generationDefaults']);
      final workflow = WorkflowPreferences.read(prefs['workflow']);
      payload[key] = {
        if (workflow.updatedAt > 0) 'workflow': workflow.toJson(),
        if (defaults.updatedAt > 0) 'generationDefaults': defaults.toJson(),
        if (archive is Map)
          'archive': {'dir': ?archive['dir'], 'file': ?archive['file']},
        'snippetCategories': ?prefs['snippetCategories'],
        for (final field in collections) field: ?prefs[field],
      };
    }
    return jsonEncode(payload);
  }

  static int? _stamp(Object? value) =>
      value is num ? value.toInt() : int.tryParse(value.toString());

  static Map<String, int> _parseTimestampMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, int>{};
    for (final entry in raw.entries) {
      final k = entry.key.toString().trim();
      final v = _stamp(entry.value);
      if (k.isEmpty || v == null || v <= 0) continue;
      out[k] = v;
    }
    return out;
  }

  static Map<String, List<String>> _parseImageCollectionMap(
    dynamic raw, {
    bool keepEmpty = false,
  }) {
    if (raw is! Map) return const {};
    final out = <String, List<String>>{};
    for (final entry in raw.entries) {
      final k = SyncDedupHelper.normalizeGalleryImageKey(entry.key.toString());
      if (k.isEmpty) continue;
      final list =
          (entry.value as List<dynamic>? ?? const [])
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      if (list.isNotEmpty) {
        final merged = <String>{...(out[k] ?? const []), ...list}.toList()
          ..sort();
        out[k] = merged;
      } else if (keepEmpty) {
        out.putIfAbsent(k, () => const []);
      }
    }
    return out;
  }

  static Map<String, int> _extractTombstones(
    Iterable<Map<String, dynamic>> rawItems, {
    int fallbackTs = 1,
  }) {
    final out = <String, int>{};
    for (final m in rawItems) {
      if (m['deleted'] != true) continue;
      final id = (m['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      final ts =
          _stamp(m['deletedAt']) ??
          _stamp(m['updatedAt']) ??
          _stamp(m['updatedAtMs']) ??
          fallbackTs;
      final resolved = ts > 0 ? ts : fallbackTs;
      if ((out[id] ?? 0) < resolved) {
        out[id] = resolved;
      }
    }
    return out;
  }

  /// Imports JSON backup from either NovelAI Desktop or `novelai-chrome-assistant`.
  /// Uses deterministic fallback IDs whenever an item lacks `id` and extracts
  /// `{ id, deleted: true, updatedAt }` tombstones cleanly.
  ({
    List<Preset> presets,
    List<Snippet> snippets,
    List<SnippetCategory> categories,
    List<UsageEvent> events,
    List<StoryDocument> stories,
    List<StoryUsageEvent> storyEvents,
    List<GalleryCollection> galleryCollections,
    Map<String, List<String>> galleryImageCollections,
    Map<String, int> galleryImageCollectionsUpdatedAt,
    Map<String, int> deletedPresetIds,
    Map<String, int> deletedSnippetIds,
    Map<String, int> deletedStoryIds,
    Map<String, int> deletedGalleryCollectionIds,
    Map<String, int> deletedCategoryTimestamps,
    Map<String, int> categoryUpdatedAt,
    GenerationDefaults generationDefaults,
    WorkflowPreferences workflow,
    BackupImportSummary summary,
  })
  parseBackupJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份文件格式无效：根节点必须是 JSON 对象');
    }

    final exportedAt =
        _stamp(decoded['updatedAt']) ?? _stamp(decoded['exportedAt']) ?? 1;
    final kind =
        (decoded['kind'] ??
                (decoded['schema'] == 1
                    ? 'novelai-drive-sync'
                    : 'novelai-desktop'))
            .toString();

    if (decoded.containsKey(StoreCodec.shelf) ||
        decoded.containsKey(StoreCodec.usage)) {
      throw const FormatException('请选择从设置导出的 JSON 备份。本机存档清单不包含作品正文。');
    }
    if (kind == 'novelai-stories') {
      final rows = decoded['stories'];
      if (decoded['version'] != 1 ||
          rows is! List ||
          rows.any(
            (row) => row is! JsonObject || (row['id'] ?? '').toString().isEmpty,
          )) {
        throw const FormatException('故事备份损坏或版本不受支持');
      }
    }
    final rawPresetMaps =
        ((decoded['presets'] as List<dynamic>?) ??
                (decoded['items'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final deletedPresetIds = _extractTombstones(
      rawPresetMaps,
      fallbackTs: exportedAt,
    );
    final rawPresets = rawPresetMaps
        .where((m) => m['deleted'] != true)
        .map(Preset.fromJson)
        .map(
          (e) => e.id.isEmpty
              ? e.copyWith(id: SyncDedupHelper.stableFallbackPresetId(e))
              : e,
        )
        .toList();

    final rawSnippetMaps = (decoded['snippets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final deletedSnippetIds = _extractTombstones(
      rawSnippetMaps,
      fallbackTs: exportedAt,
    );
    final rawSnippets = rawSnippetMaps
        .where((m) => m['deleted'] != true)
        .map(Snippet.fromJson)
        .map(
          (e) => e.id.isEmpty
              ? e.copyWith(id: SyncDedupHelper.stableFallbackSnippetId(e))
              : e,
        )
        .toList();

    final prefsMap =
        (decoded['prefs'] as Map<String, dynamic>?) ??
        (decoded['settings'] as Map<String, dynamic>?);
    final categoryRows =
        ((prefsMap?['snippetCategories'] as List<dynamic>?) ??
                (decoded['categories'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>();
    final rawCategories = categoryRows
        .where((m) => m['deleted'] != true)
        .map(SnippetCategory.fromJson)
        .where((c) => c.name.isNotEmpty)
        .toList();
    final deletedCategoryTimestamps = Map.of(
      _parseTimestampMap(
        prefsMap?['deletedSnippetCategories'] ??
            decoded['deletedSnippetCategories'],
      ),
    );
    for (final entry in _extractTombstones(
      categoryRows.map((m) => {...m, 'id': m['name'] ?? m['id']}),
      fallbackTs: exportedAt,
    ).entries) {
      if ((deletedCategoryTimestamps[entry.key] ?? 0) < entry.value) {
        deletedCategoryTimestamps[entry.key] = entry.value;
      }
    }
    final categoryUpdatedAt = _parseTimestampMap(
      prefsMap?['snippetCategoryUpdatedAt'] ??
          decoded['snippetCategoryUpdatedAt'],
    );

    final rawEvents =
        ((decoded['events'] as List<dynamic>?) ??
                (decoded['usageEvents'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .map(UsageEvent.fromJson)
            .where((e) => e.id.isNotEmpty)
            .toList();

    final rawStoryMaps = (decoded['stories'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final deletedStoryIds = _extractTombstones(
      rawStoryMaps,
      fallbackTs: exportedAt,
    );
    final rawStories = rawStoryMaps
        .where((m) => m['deleted'] != true)
        .map((json) => StoryDocument.fromJson(json, portable: true))
        .map(
          (s) => s.id.isEmpty
              ? s.copyWith(id: SyncDedupHelper.stableFallbackStoryId(s))
              : s,
        )
        .toList();

    final rawStoryEvents =
        (decoded['storyEvents'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StoryUsageEvent.fromJson)
            .where((e) => e.id.isNotEmpty)
            .toList();

    final rawGalleryColMaps =
        ((prefsMap?['galleryCollections'] as List<dynamic>?) ??
                (decoded['galleryCollections'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final deletedGalleryCollectionIds = _extractTombstones(
      rawGalleryColMaps,
      fallbackTs: exportedAt,
    );
    final rawGalleryCollections = rawGalleryColMaps
        .where((m) => m['deleted'] != true)
        .map(GalleryCollection.fromJson)
        .where((c) => c.name.isNotEmpty)
        .map(
          (c) => c.id.isEmpty
              ? c.copyWith(id: SyncDedupHelper.stableFallbackCollectionId(c))
              : c,
        )
        .toList();

    final rawGalleryMapTs = <String, int>{};
    for (final entry in _parseTimestampMap(
      prefsMap?['galleryImageCollectionsUpdatedAt'] ??
          decoded['galleryImageCollectionsUpdatedAt'],
    ).entries) {
      final norm = SyncDedupHelper.normalizeGalleryImageKey(entry.key);
      if (norm.isNotEmpty && entry.value > (rawGalleryMapTs[norm] ?? 0)) {
        rawGalleryMapTs[norm] = entry.value;
      }
    }
    final rawGalleryMap = _parseImageCollectionMap(
      prefsMap?['galleryImageCollections'] ??
          decoded['galleryImageCollections'],
      keepEmpty: rawGalleryMapTs.isNotEmpty,
    );

    return (
      generationDefaults: _readDefaults(prefsMap?['generationDefaults']),
      workflow: WorkflowPreferences.read(prefsMap?['workflow']),
      presets: rawPresets,
      snippets: rawSnippets,
      categories: rawCategories,
      events: rawEvents,
      stories: rawStories,
      storyEvents: rawStoryEvents,
      galleryCollections: rawGalleryCollections,
      galleryImageCollections: rawGalleryMap,
      galleryImageCollectionsUpdatedAt: rawGalleryMapTs,
      deletedPresetIds: deletedPresetIds,
      deletedSnippetIds: deletedSnippetIds,
      deletedStoryIds: deletedStoryIds,
      deletedGalleryCollectionIds: deletedGalleryCollectionIds,
      deletedCategoryTimestamps: deletedCategoryTimestamps,
      categoryUpdatedAt: categoryUpdatedAt,
      summary: BackupImportSummary(
        importedPresets: rawPresets.length,
        importedSnippets: rawSnippets.length,
        importedEvents: rawEvents.length,
        importedStories: rawStories.length,
        importedGalleryCollections: rawGalleryCollections.length,
        sourceKind: kind,
      ),
    );
  }

  static List<StoryDocument> defaultStarterStories() {
    final tpl = kStoryStarterTemplates.first;
    return [
      StoryDocument(
        id: 'starter-story-tavern',
        title: tpl.title,
        content: tpl.opening,
        memory: tpl.memory,
        authorsNote: tpl.authorsNote,
        lorebook: tpl.lorebook,
        adventureMode: tpl.adventureMode,
        createdAtMs: 1,
        updatedAtMs: 1,
      ),
    ];
  }

  AppPersistedState _defaultInitialState() {
    const masterCharId = 'starter-snippet-char-silver';
    final starterStories = defaultStarterStories();
    return AppPersistedState(
      categories: SnippetTreeHelper.defaultCategories,
      stories: starterStories,
      activeStoryId: starterStories.first.id,
      snippets: const [
        Snippet(
          id: 'starter-snippet-style',
          name: '清透二次元画风',
          category: '画风',
          target: SnippetTarget.positive,
          content:
              'anime style, vibrant colors, crisp linework, luminous lighting',
          pinned: true,
          createdAt: 1,
          updatedAt: 1,
        ),
        Snippet(
          id: 'starter-snippet-quality',
          name: 'V4.5 高质起手式',
          category: '质量词',
          target: SnippetTarget.positive,
          content: 'masterpiece, best quality, very aesthetic, absurdres',
          pinned: true,
          createdAt: 1,
          updatedAt: 1,
        ),
        Snippet(
          id: masterCharId,
          name: '示例角色·银发少女',
          category: '角色词',
          target: SnippetTarget.character,
          content: '1girl, long silver hair, clear blue eyes, gentle smile',
          pinned: true,
          branchModes: {'服装': BranchMode.single, '配饰': BranchMode.multi},
          createdAt: 1,
          updatedAt: 1,
        ),
        Snippet(
          id: 'starter-snippet-branch-uniform',
          name: '学院风制服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'navy blazer, white shirt, red ribbon, pleated skirt',
          parentId: masterCharId,
          branchGroup: '服装',
          branchDefault: true,
          createdAt: 1,
          updatedAt: 1,
        ),
        Snippet(
          id: 'starter-snippet-branch-dress',
          name: '星空礼服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'midnight blue evening dress, starry lace, satin gloves',
          parentId: masterCharId,
          branchGroup: '服装',
          createdAt: 1,
          updatedAt: 1,
        ),
        Snippet(
          id: 'starter-snippet-branch-hairpin',
          name: '银月发饰',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'crescent moon hairpin, delicate earrings',
          parentId: masterCharId,
          branchGroup: '配饰',
          branchDefault: true,
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
      presets: [
        Preset(
          id: 'starter-preset-v45-default',
          name: 'V4.5 日系插画默认',
          group: '常用',
          pinned: true,
          style: 'anime style, cinematic lighting, soft shading',
          prompt: '1girl, solo, looking at viewer, outdoor, cherry blossoms',
          quality: 'masterpiece, best quality, very aesthetic, absurdres',
          negative: 'lowres, bad anatomy, bad hands, text, error, missing fingers, worst quality, low quality, jpeg artifacts, signature, watermark, blurry',
          model: NaiModel.v45Full.id,
          width: 832,
          height: 1216,
          steps: 28,
          guidance: 5.0,
          sampler: NaiSampler.eulerAncestral.id,
          qualityToggle: true,
          ucPreset: 0,
          createdAt: 1,
          updatedAt: 1,
        ),
      ],
    );
  }
}
