import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../l10n/app_strings.dart';
import '../models/account_models.dart';
import '../models/ai_models.dart';
import '../models/drive_models.dart';
import '../models/gallery_models.dart';
import '../models/generation_models.dart';
import '../models/prompt_models.dart';
import '../models/story_models.dart';
import '../theme/app_theme.dart';
import 'network_proxy.dart';
import 'snippet_tree.dart';

class AppPersistedState {
  const AppPersistedState({
    this.themePreset = AppThemePreset.obsidian,
    this.language = AppLanguage.zh,
    this.sidebarExpanded = true,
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
    this.presets = const [],
    this.aiProfiles = const [],
    this.activeAiProfileId,
    this.usageEvents = const [],
    this.favoriteImagePaths = const {},
    this.galleryCollections = const [],
    this.galleryImageCollections = const {},
    this.customEstimateCost = 17,
    this.stories = const [],
    this.activeStoryId,
    this.storyConfig = const StoryGenerationConfig(),
    this.storyEvents = const [],
  });

  final AppThemePreset themePreset;
  final AppLanguage language;
  final bool sidebarExpanded;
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
  // Device-local only. Never instruct another device to delete its categories.
  final Set<String> deletedCategoryNames;
  final List<Preset> presets;
  final List<AiProfile> aiProfiles;
  final String? activeAiProfileId;
  final List<UsageEvent> usageEvents;
  final Set<String> favoriteImagePaths;
  final List<GalleryCollection> galleryCollections;
  final Map<String, List<String>> galleryImageCollections;
  final int customEstimateCost;
  final List<StoryDocument> stories;
  final String? activeStoryId;
  final StoryGenerationConfig storyConfig;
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
  StorageService({this.customFilePath});

  final String? customFilePath;
  static const Uuid _uuid = Uuid();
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

  Future<AppPersistedState> load() async {
    try {
      final file = await _stateFile();
      if (!await file.exists()) {
        return _defaultInitialState();
      }
      final raw = await file.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;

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
      final favorites =
          (json['favoriteImagePaths'] as List<dynamic>? ?? const [])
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
        deletedCategoryNames:
            (json['deletedCategoryNames'] as List? ?? const [])
                .whereType<String>()
                .toSet(),
        presets: presets,
        aiProfiles: aiProfiles,
        activeAiProfileId: json['activeAiProfileId']?.toString(),
        usageEvents: usageEvents,
        favoriteImagePaths: favorites,
        galleryCollections: galleryCollections,
        galleryImageCollections: galleryImageCollections,
        customEstimateCost: (json['customEstimateCost'] as num?)?.toInt() ?? 17,
        stories: stories.isEmpty ? defaultStarterStories() : stories,
        activeStoryId: json['activeStoryId']?.toString(),
        storyConfig: json['storyConfig'] is Map<String, dynamic>
            ? StoryGenerationConfig.fromJson(
                json['storyConfig'] as Map<String, dynamic>,
              )
            : const StoryGenerationConfig(),
        storyEvents: storyEvents,
      );
    } catch (_) {
      return _defaultInitialState();
    }
  }

  Future<void> save(AppPersistedState state) {
    final payload = <String, dynamic>{
      'version': 1,
      'themePreset': state.themePreset.name,
      'language': state.language.name,
      'sidebarExpanded': state.sidebarExpanded,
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
      'presets': state.presets.map((e) => e.toJson()).toList(),
      'aiProfiles': state.aiProfiles
          .map((e) => e.toJson(includeKey: true))
          .toList(),
      'activeAiProfileId': state.activeAiProfileId,
      'usageEvents': state.usageEvents.map((e) => e.toJson()).toList(),
      'favoriteImagePaths': state.favoriteImagePaths.toList(),
      if (state.galleryCollections.isNotEmpty)
        'galleryCollections': state.galleryCollections
            .map((e) => e.toJson())
            .toList(),
      if (state.galleryImageCollections.isNotEmpty)
        'galleryImageCollections': state.galleryImageCollections,
      'customEstimateCost': state.customEstimateCost,
      'stories': state.stories.map((e) => e.toJson()).toList(),
      'activeStoryId': state.activeStoryId,
      'storyConfig': state.storyConfig.toJson(),
      if (state.storyEvents.isNotEmpty)
        'storyEvents': state.storyEvents.map((e) => e.toJson()).toList(),
    };
    final encoded = jsonEncode(payload);
    _saveQueue = _saveQueue.catchError((_) {}).then((_) async {
      final file = await _stateFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(encoded);
      try {
        await tmp.rename(file.path);
      } catch (_) {
        await file.writeAsString(encoded);
        if (await tmp.exists()) {
          await tmp.delete();
        }
      }
    });
    return _saveQueue;
  }

  /// Exports a portable JSON backup strictly excluding NovelAI tokens and AI API keys.
  /// Compatible with `novelai-chrome-assistant` backup schema (`kind: novelai-assistant`).
  String buildPortableBackupJson(AppPersistedState state) {
    final payload = <String, dynamic>{
      'kind': 'novelai-assistant',
      'source': 'novelai-desktop',
      'version': 1,
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
      'presets': state.presets.map((e) => e.toJson()).toList(),
      'snippets': state.snippets.map((e) => e.toJson()).toList(),
      'prefs': {
        'archive': {
          'dir': state.archive.dirTemplate,
          'file': state.archive.fileTemplate,
        },
        'snippetCategories': state.categories.map((e) => e.toJson()).toList(),
        if (state.galleryCollections.isNotEmpty)
          'galleryCollections': state.galleryCollections
              .map((e) => e.toJson())
              .toList(),
        if (state.galleryImageCollections.isNotEmpty)
          'galleryImageCollections': state.galleryImageCollections,
      },
      'events': state.usageEvents.map((e) => e.toJson()).toList(),
      if (state.stories.isNotEmpty)
        'stories': state.stories.map((e) => e.toJson()).toList(),
      if (state.storyEvents.isNotEmpty)
        'storyEvents': state.storyEvents.map((e) => e.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static Map<String, List<String>> _parseImageCollectionMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, List<String>>{};
    for (final entry in raw.entries) {
      final k = entry.key.toString().trim();
      if (k.isEmpty) continue;
      final list = (entry.value as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
      if (list.isNotEmpty) {
        out[k] = list;
      }
    }
    return out;
  }

  /// Imports JSON backup from either NovelAI Desktop or `novelai-chrome-assistant`.
  ({
    List<Preset> presets,
    List<Snippet> snippets,
    List<SnippetCategory> categories,
    List<UsageEvent> events,
    List<StoryDocument> stories,
    List<StoryUsageEvent> storyEvents,
    List<GalleryCollection> galleryCollections,
    Map<String, List<String>> galleryImageCollections,
    BackupImportSummary summary,
  })
  parseBackupJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份文件格式无效：根节点必须是 JSON 对象');
    }

    final kind =
        (decoded['kind'] ??
                (decoded['schema'] == 1
                    ? 'novelai-drive-sync'
                    : 'novelai-desktop'))
            .toString();
    final rawPresets =
        ((decoded['presets'] as List<dynamic>?) ??
                (decoded['items'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .where((m) => m['deleted'] != true)
            .map(Preset.fromJson)
            .map((e) => e.id.isEmpty ? e.copyWith(id: _uuid.v4()) : e)
            .toList();

    final rawSnippets = (decoded['snippets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((m) => m['deleted'] != true)
        .map(Snippet.fromJson)
        .map((e) => e.id.isEmpty ? e.copyWith(id: _uuid.v4()) : e)
        .toList();

    final prefsMap =
        (decoded['prefs'] as Map<String, dynamic>?) ??
        (decoded['settings'] as Map<String, dynamic>?);
    final rawCategories =
        ((prefsMap?['snippetCategories'] as List<dynamic>?) ??
                (decoded['categories'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .map(SnippetCategory.fromJson)
            .where((c) => c.name.isNotEmpty)
            .toList();

    final rawEvents =
        ((decoded['events'] as List<dynamic>?) ??
                (decoded['usageEvents'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .map(UsageEvent.fromJson)
            .where((e) => e.id.isNotEmpty)
            .toList();

    final rawStories = (decoded['stories'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(StoryDocument.fromJson)
        .where((s) => s.id.isNotEmpty)
        .toList();

    final rawStoryEvents =
        (decoded['storyEvents'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StoryUsageEvent.fromJson)
            .where((e) => e.id.isNotEmpty)
            .toList();

    final rawGalleryCollections =
        ((prefsMap?['galleryCollections'] as List<dynamic>?) ??
                (decoded['galleryCollections'] as List<dynamic>?) ??
                const [])
            .whereType<Map<String, dynamic>>()
            .map(GalleryCollection.fromJson)
            .where((c) => c.id.isNotEmpty && c.name.isNotEmpty)
            .toList();

    final rawGalleryMap = _parseImageCollectionMap(
      prefsMap?['galleryImageCollections'] ??
          decoded['galleryImageCollections'],
    );

    return (
      presets: rawPresets,
      snippets: rawSnippets,
      categories: rawCategories,
      events: rawEvents,
      stories: rawStories,
      storyEvents: rawStoryEvents,
      galleryCollections: rawGalleryCollections,
      galleryImageCollections: rawGalleryMap,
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
    final now = DateTime.now().millisecondsSinceEpoch;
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
        createdAtMs: now,
        updatedAtMs: now,
      ),
    ];
  }

  AppPersistedState _defaultInitialState() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final masterCharId = _uuid.v4();
    final starterStories = defaultStarterStories();
    return AppPersistedState(
      categories: SnippetTreeHelper.defaultCategories,
      stories: starterStories,
      activeStoryId: starterStories.first.id,
      snippets: [
        Snippet(
          id: _uuid.v4(),
          name: '清透二次元画风',
          category: '画风',
          target: SnippetTarget.positive,
          content:
              'anime style, vibrant colors, crisp linework, luminous lighting',
          pinned: true,
          createdAt: now,
          updatedAt: now,
        ),
        Snippet(
          id: _uuid.v4(),
          name: 'V4.5 高质起手式',
          category: '质量词',
          target: SnippetTarget.positive,
          content: 'masterpiece, best quality, very aesthetic, absurdres',
          pinned: true,
          createdAt: now,
          updatedAt: now,
        ),
        Snippet(
          id: masterCharId,
          name: '示例角色·银发少女',
          category: '角色词',
          target: SnippetTarget.character,
          content: '1girl, long silver hair, clear blue eyes, gentle smile',
          pinned: true,
          branchModes: const {'服装': BranchMode.single, '配饰': BranchMode.multi},
          createdAt: now,
          updatedAt: now,
        ),
        Snippet(
          id: _uuid.v4(),
          name: '学院风制服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'navy blazer, white shirt, red ribbon, pleated skirt',
          parentId: masterCharId,
          branchGroup: '服装',
          branchDefault: true,
          createdAt: now,
          updatedAt: now,
        ),
        Snippet(
          id: _uuid.v4(),
          name: '星空礼服',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'midnight blue evening dress, starry lace, satin gloves',
          parentId: masterCharId,
          branchGroup: '服装',
          createdAt: now,
          updatedAt: now,
        ),
        Snippet(
          id: _uuid.v4(),
          name: '银月发饰',
          category: '角色词',
          target: SnippetTarget.character,
          content: 'crescent moon hairpin, delicate earrings',
          parentId: masterCharId,
          branchGroup: '配饰',
          branchDefault: true,
          createdAt: now,
          updatedAt: now,
        ),
      ],
      presets: [
        Preset(
          id: _uuid.v4(),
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
          createdAt: now,
          updatedAt: now,
        ),
      ],
    );
  }
}
