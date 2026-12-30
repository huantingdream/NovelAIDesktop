import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, compute, listEquals, setEquals;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/l10n/app_strings.dart';
import '../core/models/account_models.dart';
import '../core/models/ai_models.dart';
import '../core/models/drive_models.dart';
import '../core/models/gallery_models.dart';
import '../core/models/generation_defaults.dart';
import '../core/models/workflow_preferences.dart';
import '../core/services/cache_budget.dart';
import '../core/services/window_chrome.dart';
import '../core/models/generation_models.dart';
import '../core/models/prompt_models.dart';
import '../core/models/story_models.dart';
import '../core/models/story_script.dart';
import '../core/models/studio_draft.dart';
import '../core/models/studio_images.dart';
import '../core/services/ai_prompt_service.dart';
import '../core/services/drive_history.dart';
import '../core/services/drive_image_archive.dart';
import '../core/services/drive_restore.dart';
import '../core/services/drive_sync.dart';
import '../core/services/file_ops.dart';
import '../core/services/google_drive_service.dart';
import '../core/services/image_archive.dart';
import '../core/services/network_proxy.dart';
import '../core/services/novelai_api.dart';
import '../core/services/novelai_auth.dart';
import '../core/services/novelai_text_service.dart';
import '../core/services/png_metadata.dart';
import '../core/services/prompt_tools.dart';
import '../core/services/snippet_dedup.dart';
import '../core/services/snippet_tree.dart';
import '../core/services/storage_service.dart';
import '../core/services/state_journal.dart';
import '../core/services/storage_space.dart';
import '../core/services/credential_vault.dart';
import '../core/services/story_assets.dart';
import '../core/services/story_book_files.dart';
import '../core/services/story_context_compression.dart';
import '../core/services/story_script_runner.dart';
import '../core/services/tag_suggestions.dart';
import '../core/services/vibe_cache.dart';
import '../core/theme/app_theme.dart';
import '../shared/widgets/character_stage_2d.dart';
import 'app_destinations.dart';

part 'studio_draft_recovery.dart';
part 'studio_character_snippets.dart';
part 'credential_transfer.dart';
part 'story_workspace.dart';
part 'story_request.dart';
part 'story_media.dart';
part 'drive_task_progress.dart';

typedef CloudThumbState = ({Uint8List? bytes, bool loading});

enum StudioInspectorTab { prompts, parameters }

typedef _UploadOwner = ({
  String root,
  String client,
  String email,
  Object? grant,
});

// Session-only receipts. A renamed Drive file still has the same ID. Two
// identical PNGs or two files with the same name need not be the same upload.
class _GeneratedCopies {
  _GeneratedCopies(this.batch, this.index, this.preset);

  final String batch;
  final int index;
  final Preset? preset;
  String get presetName =>
      (preset?.name.isNotEmpty ?? false) ? preset!.name : '默认';
  String? path;
  String? localKey;
  _UploadOwner? owner;
  Future<void>? upload;
  DriveCloudImage? receipt;
  bool uploadUnconfirmed = false;
  Future<String>? saving;
  Future<void>? deleting;
}

class StudioSnapshot {
  const StudioSnapshot({
    required this.config,
    required this.blocks,
    this.characterBlocks = const [],
    this.activeCharacterIndex = 0,
    this.preset,
    required this.label,
  });

  final GenerationConfig config;
  final List<PromptBlock> blocks;
  final List<List<PromptBlock>> characterBlocks;
  final int activeCharacterIndex;
  final Preset? preset;
  final String label;
}

/// Shares one HTTP connection pool across default services and cleanly swaps
/// the underlying client whenever proxy settings change.
class _ManagedHttpClient extends http.BaseClient {
  http.Client _inner = http.Client();
  bool _closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (_closed) {
      throw http.ClientException('HTTP client is closed', request.url);
    }
    return _inner.send(request);
  }

  void recycle() {
    if (_closed) return;
    final previous = _inner;
    _inner = http.Client();
    previous.close();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _inner.close();
    super.close();
  }
}

class AppController extends ChangeNotifier {
  AppController({
    this.decodedImages,
    StorageService? storage,
    ImageArchiveService? archiveService,
    AiPromptService? aiService,
    GoogleDriveService? driveService,
    DriveHistory? driveHistory,
    NovelAiAuthService? authService,
    NovelAiImageService? imageService,
    TagSuggestionService? tagService,
    NovelAiTextService? textService,
    this._driveUploadDebounce = const Duration(seconds: 3),
  }) : _storage = storage ?? StorageService(),
       _archiveService = archiveService ?? ImageArchiveService(),
       _customAuthService = authService,
       _customImageService = imageService,
       _customTextService = textService {
    _tagService = tagService ?? TagSuggestionService(client: _sharedHttpClient);
    _aiService = aiService ?? AiPromptService(client: _sharedHttpClient);
    _driveService =
        driveService ?? GoogleDriveService(client: _sharedHttpClient);
    _driveHistory = driveHistory ?? DriveHistory(_storage);
  }

  static const Uuid _uuid = Uuid();

  final _ManagedHttpClient _sharedHttpClient = _ManagedHttpClient();
  http.Client? _activeStoryHttpClient;
  final StorageService _storage;
  late final _storyAssets = StoryAssets(_storage);
  final _deletingGalleryPaths = <String>{};
  final ImageArchiveService _archiveService;
  late final AiPromptService _aiService;
  late final GoogleDriveService _driveService;
  late final DriveHistory _driveHistory;
  final NovelAiAuthService? _customAuthService;
  final NovelAiImageService? _customImageService;
  late final TagSuggestionService _tagService;
  final NovelAiTextService? _customTextService;
  final Duration _driveUploadDebounce;
  Timer? _driveUploadDebounceTimer;
  bool _driveConfigDirty = false;
  String _lastKnownLocalContentHash = '';
  int _localConfigUpdatedAtMs = 0;
  Future<DriveSyncResult>? _inFlightDriveSync;
  bool _pendingDebouncedUploadAfterSync = false;
  bool _disposed = false;
  bool _appBackgrounded = false;
  bool get isAppBackgrounded => _appBackgrounded;
  void setAppBackgrounded(bool value) {
    _appBackgrounded = value;
  }

  final ValueNotifier<(AppLanguage, AppThemePreset)> _appAppearance =
      ValueNotifier((AppLanguage.zh, AppThemePreset.obsidian));
  ValueListenable<(AppLanguage, AppThemePreset)> get appAppearance =>
      _appAppearance;

  @override
  void notifyListeners() {
    if (_disposed) return;
    _appAppearance.value = (_language, _themePreset);
    super.notifyListeners();
  }

  static String _sanitizeErrorMessage(Object error) {
    if (error is http.ClientException) {
      final rawUri = error.uri;
      if (rawUri != null && rawUri.hasQuery) {
        final safeUri = rawUri.replace(query: '');
        return error.message.isEmpty
            ? '网络请求失败 ($safeUri)'
            : '${error.message} ($safeUri)';
      }
    }
    return error.toString();
  }

  bool get isDriveConfigDirty => _driveConfigDirty;

  // Navigation & UI preferences
  AppDestination _destination = AppDestination.studio;
  AppThemePreset _themePreset = AppThemePreset.obsidian;
  AppLanguage _language = AppLanguage.zh;
  bool _sidebarExpanded = true;
  bool _closeToTray = true;
  bool _alwaysShowTrayIcon = true;
  bool _rememberWindow = true;
  bool _startMinimized = false;
  bool _tagSuggestionsEnabled = true;
  late final _draft = _DraftRecovery(this);
  StudioDraft? get pendingStudioDraft => _draft.pending;
  bool get draftRecoveryEnabled => _draft.enabled;
  bool get draftRecoveryFailed => _draft.failed;

  Future<void> setDraftRecoveryEnabled(bool enabled) async {
    await _draft.setEnabled(enabled);
    await _persist();
  }

  Future<void> resolveStudioDraft({required bool restore}) =>
      _draft.resolve(restore);

  Future<void> flushStudioDraft() => _draft.flush();
  Future<void> finishStudioSession() => _draft.finish();

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  bool _initialized = false;

  // Studio chrome layout toggles
  StudioWorkspaceMode _studioMode = StudioWorkspaceMode.image;
  bool _showLibraryPane = true;
  bool _showParamsPane = true;
  StudioInspectorTab _studioInspectorTab = StudioInspectorTab.prompts;
  bool _showStoryShelfPane = true;
  bool _showStoryInspectorPane = true;
  int _libraryTabIndex = 0; // 0: Snippets, 1: AI, 2: Presets
  String? _studioPresetCategory;
  String? _studioPresetSubgroup;
  int _managerTabIndex = 0; // 0: Snippets Manager, 1: Presets Manager
  int _settingsTabIndex = 0; // 0: Appearance, 1: Save & Drive, 2: AI, 3: Network & Backup, 4: Workflow

  // Account & endpoints
  String _novelAiToken = '';
  String _apiBaseUrl = NovelAiAuthService.defaultApiBaseUrl;
  String _imageBaseUrl = NovelAiImageService.defaultImageBaseUrl;
  String _textBaseUrl = NovelAiTextService.defaultTextBaseUrl;
  AccountSubscription? _subscription;
  AccountPriority? _accountPriority;
  AccountInformation? _accountInformation;
  DateTime? _priorityCheckedAt;
  DateTime? _informationCheckedAt;
  Object? _accountDetailsRequest;
  bool _accountDetailsRefreshFailed = false;
  bool _isAuthenticating = false;
  int _authRequest = 0;
  static const _subscriptionInterval = Duration(minutes: 5);
  Timer? _subscriptionTimer;
  DateTime? _nextSubscriptionCheck;
  Completer<void>? _subscriptionRefresh;
  bool _subscriptionRefreshFailed = false;
  bool _subscriptionPaused = false;
  bool _refreshOnBillingReturn = false;
  bool _usageRefreshPending = false;
  Object _accountSession = Object();
  String? _authError;

  // Generation studio state
  GenerationDefaults _generationDefaults = const GenerationDefaults();
  WorkflowPreferences _workflow = const WorkflowPreferences();
  WorkflowPreferences get workflow => _workflow;
  LocalPreferences _localPreferences = const LocalPreferences();
  LocalPreferences get localPreferences => _localPreferences;
  final ImageCache? decodedImages;
  final _cacheBudget = CacheBudget();
  Timer? _cacheTimer;
  GenerationConfig _config = const GenerationConfig();
  StudioImages _studioImages = const StudioImages();
  final _vibeCache = VibeCache();
  VibeCache get vibeCache => _customImageService?.vibeCache ?? _vibeCache;
  StudioImages get studioImages => _studioImages;
  int get pendingVibeEncodings =>
      vibeCache.pendingCount(_studioImages, _config.model, _imageBaseUrl);

  void updateStudioImages(StudioImages images) {
    _studioImages = images;
    notifyListeners();
  }

  bool _useBlocksMode = true;
  List<PromptBlock> _promptBlocks = [];
  List<List<PromptBlock>> _characterPromptBlocks = [];
  int _activeCharacterIndex = 0;
  StudioSnapshot? _undoSnapshot;
  Preset? _activePreset;
  bool _isGenerating = false;
  String? _generationError;
  final List<GeneratedImageResult> _sessionResults = [];
  final _generatedCopies = Expando<_GeneratedCopies>();
  int _selectedResultIndex = 0;

  // Workshop: snippets, categories, presets, AI
  List<Snippet> _snippets = [];
  List<SnippetCategory> _categories = List.of(
    SnippetTreeHelper.defaultCategories,
  );
  final _deletedCategoryNames = <String>{};
  Map<String, int> _deletedCategoryTimestamps = {};
  Map<String, int> _categoryUpdatedAt = {};
  Map<String, int> _deletedSnippetIds = {};
  Map<String, int> _deletedPresetIds = {};
  Map<String, int> _deletedStoryIds = {};
  Map<String, int> _deletedGalleryCollectionIds = {};
  List<Preset> _presets = [];
  List<AiProfile> _aiProfiles = [];
  String? _activeAiProfileId;
  final List<AiConvertResult> _aiHistory = [];
  bool _isConvertingAi = false;
  String? _pendingAiSourceText;

  // Storyteller (Text Generation) state
  List<StoryDocument> _stories = StorageService.defaultStarterStories();
  String? _activeStoryId;
  StoryGenerationConfig _storyConfig = const StoryGenerationConfig();
  List<StoryScript> _storyScripts = [];
  List<StoryScript> get storyScripts => List.unmodifiable(_storyScripts);

  void saveStoryScript(StoryScript script) {
    final index = _storyScripts.indexWhere((s) => s.id == script.id);
    if (script.source.trim().isEmpty ||
        utf8.encode(script.source).length > StoryScript.maxBytes) {
      throw const FormatException();
    }
    if (index < 0) {
      if (_storyScripts.length >= StoryScript.maxScripts) {
        throw const FormatException();
      }
      _storyScripts.add(script.copyWith(enabled: false));
    } else {
      final original = _storyScripts[index];
      _storyScripts[index] =
          original.source != script.source || original.storyId != script.storyId
          ? script.copyWith(enabled: false)
          : script;
    }
    notifyListeners();
    unawaited(_persist());
  }

  void removeStoryScript(String id) {
    _storyScripts.removeWhere((s) => s.id == id);
    notifyListeners();
    unawaited(_persist());
  }

  bool _isGeneratingStory = false;
  bool _cancelStoryRequested = false;
  String? _storyError;
  final _storyCompressor = StoryContextCompressor();
  bool _compressingStory = false;
  Completer<void>? _stopPreparing;
  bool _resumingStory = false;
  ({String story, String chapter})? _recapFailed;
  bool _storyNeedsSubscriptionHint = false;
  ({String storyId, String chapterId, String text})? _stoppedStory;
  final Map<String, StoryProgress> _storyProgress = {};
  final List<_StoryEdit> _storyUndoStack = [];
  final List<_StoryEdit> _storyRedoStack = [];
  StoryBook? _lastStoryContinuationPrevContent;
  String _lastStoryContinuationChapterId = '';
  String _lastStoryGuidance = '';
  int _storyContentVersion = 0;
  ActiveStoryIllustrationTask? _pendingStoryIllustration;
  List<StoryUsageEvent> _storyEvents = [];

  // Archive, Google Drive, proxy, gallery & usage
  ArchiveConfig _archive = const ArchiveConfig();
  GoogleDriveConfig _drive = const GoogleDriveConfig();
  NetworkProxyConfig _proxy = const NetworkProxyConfig();
  bool _isConnectingDrive = false;
  String? _pendingDriveAuthUrl;
  bool _isSyncingDrive = false;
  int _driveSyncEpoch = 0;
  DriveSyncIssue? _driveConfigIssue, _driveStatsIssue;
  final _driveTaskProgress = ValueNotifier(const DriveTaskProgress());
  int _pendingDriveUploads = 0;
  Object _anonymousGrant = Object();
  DriveImageArchive _driveImageArchive = DriveImageArchive();
  final _removedCloudIds = <String>{};
  final _cloudDeletes = <String, Future<void>>{};
  int _cloudDeleteVersion = 0;
  int _galleryScanVersion = 0;
  String? _driveStatusMessage;
  List<DriveCloudImage> _cloudImages = [];
  bool _isLoadingCloudImages = false;
  bool _isCheckingCloudUpdates = false;
  bool _isSyncingCloudImages = false;
  String? _cloudChangesPageToken;
  DateTime? _lastCloudCheckAt;
  List<DriveLegacyFolder> _legacyDriveFolders = [];
  bool _isScanningLegacyDrive = false;
  bool _isMigratingDrive = false;
  final Map<String, Uint8List> _cloudImageCache = {};
  final Map<String, Future<Uint8List?>> _cloudDownloads = {};
  final Map<String, Uint8List> _cloudThumbCache = {};
  final Map<String, ValueNotifier<CloudThumbState>> _cloudThumbNotifiers = {};
  final Set<String> _loadingCloudThumbKeys = {};
  final List<DriveCloudImage> _pendingDiskThumbQueue = [];
  int _activeDiskThumbReads = 0;
  final List<DriveCloudImage> _pendingThumbQueue = [];
  int _activeThumbFetches = 0;
  Directory? _thumbCacheDir;
  bool _thumbCacheDirResolved = false;

  // O(1) precomputed gallery lookup indexes (rebuilt lazily only when
  // gallery items, cloud images, root dir, or collection maps change).
  String _indexedRootDir = '';
  List<GalleryItem>? _indexedLocalItems;
  List<DriveCloudImage>? _indexedCloudImages;
  List<GalleryCollection>? _indexedCollections;
  Map<String, List<String>>? _indexedImageMap;
  Map<String, int>? _indexedImageTsMap;
  Map<String, String> _localKeyByPath = const {};
  Map<String, String> _cloudKeyById = const {};
  Map<String, DriveCloudImage> _cloudById = const {};
  Map<String, DriveCloudImage> _cloudByKey = const {};
  Map<String, GalleryItem> _localByKey = const {};
  Map<String, DriveCloudImage> _cloudByNameSize = const {};
  Map<String, GalleryItem> _localByNameSize = const {};
  Map<String, List<String>> _effectiveCollectionsByKey = const {};
  String _resolvedSaveRootDir = '';
  bool _archivePermissionLost = false;
  bool get archivePermissionLost => _archivePermissionLost;
  Future<bool> chooseArchiveRoot(String path) async {
    final resolved = await WindowChrome.archiveFolder(path, selected: true);
    if (_disposed || resolved == null) return false;
    _archivePermissionLost = false;
    updateArchiveConfig(_archive.copyWith(saveRootDir: resolved));
    return true;
  }

  List<GalleryItem> _galleryItems = [];
  bool _isScanningGallery = false;
  Set<String> _favoriteImagePaths = {};
  List<GalleryCollection> _galleryCollections = [];
  Map<String, List<String>> _galleryImageCollections = {};
  Map<String, int> _galleryImageCollectionsUpdatedAt = {};
  List<UsageEvent> _usageEvents = [];
  int _customEstimateCost = 17;

  // Getters
  bool get initialized => _initialized;
  AppDestination get destination => _destination;
  AppThemePreset get themePreset => _themePreset;
  AppLanguage get language => _language;
  S get strings => S(_language);
  bool get sidebarExpanded => _sidebarExpanded;
  bool get closeToTray => _closeToTray;
  bool get alwaysShowTrayIcon => _alwaysShowTrayIcon;
  bool get rememberWindow => _rememberWindow;
  bool get startMinimized => _startMinimized;
  bool get tagSuggestionsEnabled => _tagSuggestionsEnabled;
  int get tagSuggestionRevision => _tagService.revision;
  StudioWorkspaceMode get studioMode => _studioMode;
  bool get showLibraryPane => _showLibraryPane;
  bool get showParamsPane => _showParamsPane;
  StudioInspectorTab get studioInspectorTab => _studioInspectorTab;
  bool get showStoryShelfPane => _showStoryShelfPane;
  bool get showStoryInspectorPane => _showStoryInspectorPane;
  int get libraryTabIndex => _libraryTabIndex;
  int get managerTabIndex => _managerTabIndex;
  int get settingsTabIndex => _settingsTabIndex;

  String get novelAiToken => _novelAiToken;
  bool get isLoggedIn => _novelAiToken.trim().isNotEmpty;
  String get apiBaseUrl => _apiBaseUrl;
  String get imageBaseUrl => _imageBaseUrl;
  String get textBaseUrl => _textBaseUrl;
  AccountSubscription? get subscription => _subscription;
  AccountPriority? get accountPriority => _accountPriority;
  AccountInformation? get accountInformation => _accountInformation;
  bool get accountDetailsLoading => _accountDetailsRequest != null;
  bool get accountDetailsRefreshFailed => _accountDetailsRefreshFailed;
  bool get isAuthenticating => _isAuthenticating;
  bool get subscriptionRefreshFailed => _subscriptionRefreshFailed;
  bool get subscriptionStale {
    final checked = _subscription?.checkedAt;
    if (checked == null || _subscriptionRefreshFailed) return true;
    final age = DateTime.now().difference(checked);
    return age > _subscriptionInterval * 2 || age < const Duration(minutes: -1);
  }

  String? get authError => _authError;

  GenerationDefaults get generationDefaults => _generationDefaults;

  void updateWorkflow(WorkflowPreferences next) {
    _workflow = next.copyWith(updatedAt: _nextEdit(_workflow.updatedAt));
    notifyListeners();
    unawaited(_persist());
  }

  void updateLocalPreferences(LocalPreferences next) {
    final cacheChanged =
        next.imageCacheMiB != _localPreferences.imageCacheMiB ||
        next.diskCacheMiB != _localPreferences.diskCacheMiB;
    _localPreferences = next;
    if (cacheChanged) _applyCacheBudget();
    notifyListeners();
    unawaited(_persist());
  }

  void _applyCacheBudget() {
    decodedImages?.maximumSizeBytes =
        _localPreferences.imageCacheMiB * 1024 * 1024;
    vibeCache.diskEnabled = _localPreferences.diskCacheMiB != 0;
    vibeCache.onWrite = _scheduleCacheTrim;
    _scheduleCacheTrim();
  }

  void _scheduleCacheTrim() {
    if (_disposed || _cacheTimer?.isActive == true) return;
    _cacheTimer = Timer(const Duration(seconds: 2), () {
      unawaited(
        _cacheBudget.scan(
          limitBytes: _localPreferences.diskCacheMiB * 1024 * 1024,
        ),
      );
    });
  }

  Future<StorageSpace> inspectStorage() =>
      _storage.inspectStorage(_cacheBudget);

  Future<StorageSpace> cleanStorage(
    StorageSpace preview, {
    bool clearCache = false,
  }) async {
    final result = await _storage.cleanStorage(
      preview,
      _cacheBudget,
      clearCache: clearCache,
    );
    if (clearCache) {
      _clearInMemoryCaches();
      notifyListeners();
    }
    return result;
  }

  void _clearInMemoryCaches() {
    decodedImages?.clear();
    _archiveService.clearMetadataCache();
    _cloudImageCache.clear();
    _cloudThumbCache.clear();
    for (final entry in _cloudThumbNotifiers.entries.toList()) {
      if (!entry.value.hasListeners) {
        _cloudThumbNotifiers.remove(entry.key)?.dispose();
      }
    }
    _tagService.clear();
    vibeCache.clearMemory();
  }

  Future<({int bytes, int failures})> inspectCache({
    bool clear = false,
    bool trim = false,
  }) async {
    if (clear) {
      _clearInMemoryCaches();
      notifyListeners();
    }
    return _cacheBudget.scan(
      limitBytes: clear
          ? 0
          : trim
          ? _localPreferences.diskCacheMiB * 1024 * 1024
          : null,
    );
  }

  int? estimateRequestCost([ImageEditRequest? edit]) {
    final isOpus =
        _subscription?.active == true &&
        _subscription?.tier == SubscriptionTier.opus;
    final usage = subscriptionStale ? null : _subscription?.usage;
    if (edit != null) {
      return edit.estimate(
        isOpus: isOpus,
        usage: usage,
        newEncodings: vibeCache.pendingCount(
          edit.inputs,
          edit.effective.model,
          imageBaseUrl,
        ),
      );
    }
    return NovelAiImageService.estimateAnlasCost(
      _config,
      isOpus: isOpus,
      usage: usage,
      images: _studioImages,
      newEncodings: pendingVibeEncodings,
    );
  }

  GenerationConfig get config => _config;
  bool get useBlocksMode => _useBlocksMode;
  List<PromptBlock> get promptBlocks => List.unmodifiable(_promptBlocks);
  List<PromptBlock> characterPromptBlocks(int index) {
    if (index < 0 || index >= _characterPromptBlocks.length) {
      return const [];
    }
    return List.unmodifiable(_characterPromptBlocks[index]);
  }

  int get activeCharacterIndex {
    if (_config.characters.isEmpty) return 0;
    return _activeCharacterIndex.clamp(0, _config.characters.length - 1);
  }

  void selectActiveCharacter(int index) {
    if (_config.characters.isEmpty) {
      if (_activeCharacterIndex != 0) {
        _activeCharacterIndex = 0;
        notifyListeners();
      }
      return;
    }
    final next = index.clamp(0, _config.characters.length - 1);
    if (_activeCharacterIndex == next) return;
    _activeCharacterIndex = next;
    notifyListeners();
  }

  bool get canUndoStudio => _undoSnapshot != null;
  String? get undoLabel => _undoSnapshot?.label;
  String get activePresetName => _activePreset?.name ?? '';
  bool get isGenerating => _isGenerating;
  String? get generationError => _generationError;
  List<GeneratedImageResult> get sessionResults =>
      List.unmodifiable(_sessionResults);
  int get selectedResultIndex => _selectedResultIndex;
  GeneratedImageResult? get selectedResult =>
      _sessionResults.isNotEmpty &&
          _selectedResultIndex >= 0 &&
          _selectedResultIndex < _sessionResults.length
      ? _sessionResults[_selectedResultIndex]
      : null;

  List<Snippet> get snippets => List.unmodifiable(_snippets);

  List<Snippet>? _cachedCatsSnippets;
  List<SnippetCategory>? _cachedCatsRaw;
  List<SnippetCategory> _cachedAllCategories = const [];
  String? _fixedCharacterCategoryName = SnippetCategory.fixedCharacterName;

  bool isFixedCharacterCategory(String name) =>
      name.trim() == _fixedCharacterCategoryName;

  /// Pinning the role picker must not change the target of a new snippet.
  String get defaultSnippetCategoryName =>
      categories
          .where((c) => !isFixedCharacterCategory(c.name))
          .firstOrNull
          ?.name ??
      '';

  // Keep the existing name, subgroups and selection setting when loading a
  // library. A legacy backup may only declare a category on its snippets.
  void _pinCharacterCategory() {
    final available = categories;
    final fixed = SnippetCategory.fixedNameFor(available);
    if (fixed == null &&
        available.any((c) => c.name == SnippetCategory.fixedCharacterName)) {
      // An unrelated category already uses this name. Don't repurpose it.
      _fixedCharacterCategoryName = null;
      return;
    }
    final name = fixed ?? SnippetCategory.fixedCharacterName;
    _fixedCharacterCategoryName = name;
    _deletedCategoryNames.remove(name);
    _deletedCategoryTimestamps.remove(name);
    final index = _categories.indexWhere((c) => c.name == name);
    if (index == 0) return;
    final category = index >= 0
        ? _categories[index]
        : available.where((c) => c.name == name).firstOrNull ??
              SnippetTreeHelper.defaultCharacterCategory;
    _categories = [
      category,
      for (final c in _categories)
        if (c.name != name) c,
    ];
  }

  List<SnippetCategory> get categories {
    if (identical(_cachedCatsSnippets, _snippets) &&
        identical(_cachedCatsRaw, _categories)) {
      return _cachedAllCategories;
    }
    _cachedCatsSnippets = _snippets;
    _cachedCatsRaw = _categories;
    _cachedAllCategories = SnippetTreeHelper.allCategories(
      _snippets,
      _categories,
    );
    return _cachedAllCategories;
  }

  List<Snippet>? _cachedTreeSnippets;
  SnippetBranchTree? _cachedSnippetTree;
  SnippetBranchTree get snippetTree {
    if (_cachedSnippetTree != null &&
        identical(_cachedTreeSnippets, _snippets)) {
      return _cachedSnippetTree!;
    }
    _cachedTreeSnippets = _snippets;
    _cachedSnippetTree = SnippetTreeHelper.buildTree(_snippets);
    return _cachedSnippetTree!;
  }

  List<Preset> get presets => List.unmodifiable(_presets);
  List<AiProfile> get aiProfiles => List.unmodifiable(_aiProfiles);
  String? get activeAiProfileId => _activeAiProfileId;
  AiProfile? get activeAiProfile {
    if (_aiProfiles.isEmpty) return null;
    for (final p in _aiProfiles) {
      if (p.id == _activeAiProfileId) return p;
    }
    return _aiProfiles.first;
  }

  List<AiConvertResult> get aiHistory => List.unmodifiable(_aiHistory);
  bool get isConvertingAi => _isConvertingAi;
  bool get hasPendingAiSourceText => _pendingAiSourceText?.isNotEmpty ?? false;
  String? consumePendingAiSourceText() {
    final text = _pendingAiSourceText;
    _pendingAiSourceText = null;
    return text;
  }

  List<StoryDocument> get stories => List.unmodifiable(_stories);
  StoryDocument get activeStory {
    if (_stories.isEmpty) {
      _stories = StorageService.defaultStarterStories();
    }
    for (final s in _stories) {
      if (s.id == _activeStoryId) return s;
    }
    return _stories.first;
  }

  StoryGenerationConfig get storyConfig => _storyConfig;
  bool get isGeneratingStory => _isGeneratingStory;
  String? get storyError => _storyError;
  void _setCompressingStory(bool active) {
    if (_compressingStory == active || _disposed) return;
    _compressingStory = active;
    notifyListeners();
  }

  String? get storyGenerationNote {
    if (_compressingStory) {
      return strings.t(
        '正在用外置 AI 精简前文…',
        'Summarizing earlier passages with custom AI…',
      );
    }
    if (_resumingStory) {
      return strings.t(
        'Xialong 未输出正文，正在从上一场景自动接续…',
        'Xialong stopped early. Resuming from the last scene…',
      );
    }
    if (_recapFailed == (story: activeStory.id, chapter: activeChapterId)) {
      return strings.t(
        '外置 AI 未能精简前文，本次仅使用本地可放入的上下文。',
        'The recap failed. This turn uses the context that fits locally.',
      );
    }
    return null;
  }

  bool get storyNeedsSubscriptionHint => _storyNeedsSubscriptionHint;
  bool get canResumeXialong =>
      _stoppedStory != null &&
      _storyError != null &&
      _storyConfig.backend == StoryEngineBackend.novelAi &&
      _storyConfig.model == NaiTextModel.xialong &&
      _stoppedStory ==
          (
            storyId: activeStory.id,
            chapterId: activeChapterId,
            text: activeStoryText,
          );
  bool get canUndoStory => _storyUndoStack.isNotEmpty;
  bool get canRedoStory => _storyRedoStack.isNotEmpty;
  bool get canRetryStory => _lastStoryContinuationPrevContent != null;
  int get storyContentVersion => _storyContentVersion;
  ActiveStoryIllustrationTask? get pendingStoryIllustration =>
      _pendingStoryIllustration;
  List<StoryUsageEvent> get storyEvents => List.unmodifiable(_storyEvents);
  List<GalleryCollection> get galleryCollections =>
      List.unmodifiable(_galleryCollections);
  Map<String, List<String>> get galleryImageCollections =>
      Map.unmodifiable(_galleryImageCollections);

  ArchiveConfig get archive => _archive;
  GoogleDriveConfig get drive => _drive;
  NetworkProxyConfig get proxy => _proxy;
  SystemProxySnapshot get systemProxy => NetworkProxyManager.systemSnapshot;
  bool get isConnectingDrive => _isConnectingDrive;
  String? get pendingDriveAuthUrl => _pendingDriveAuthUrl;
  bool get isSyncingDrive => _isSyncingDrive;
  DriveSyncIssue? get driveSyncIssue => _driveConfigIssue ?? _driveStatsIssue;
  ValueListenable<DriveTaskProgress> get driveTaskProgress =>
      _driveTaskProgress;
  int get pendingDriveUploads => _pendingDriveUploads;
  String? get driveStatusMessage => _driveStatusMessage;
  List<DriveCloudImage> get cloudImages => List.unmodifiable(_cloudImages);
  bool get isLoadingCloudImages => _isLoadingCloudImages;
  bool get isSyncingCloudImages => _isSyncingCloudImages;
  List<DriveLegacyFolder> get legacyDriveFolders =>
      List.unmodifiable(_legacyDriveFolders);
  bool get isScanningLegacyDrive => _isScanningLegacyDrive;
  bool get isMigratingDrive => _isMigratingDrive;
  Uint8List? cachedCloudImageBytes(String fileId) => _cloudImageCache[fileId];
  bool isLoadingCloudImage(String fileId) =>
      _cloudDownloads.containsKey(fileId);
  String get effectiveSaveRootDir {
    final custom = _archive.saveRootDir.trim();
    if (custom.isNotEmpty && !custom.toLowerCase().startsWith('content://')) {
      return custom;
    }
    return _resolvedSaveRootDir;
  }

  List<GalleryItem> get galleryItems => List.unmodifiable(_galleryItems);
  bool get isScanningGallery => _isScanningGallery;
  List<UsageEvent> get usageEvents => List.unmodifiable(_usageEvents);
  int get customEstimateCost => _customEstimateCost;

  NovelAiAuthService get _authService =>
      _customAuthService ??
      NovelAiAuthService(client: _sharedHttpClient, apiBaseUrl: _apiBaseUrl);

  NovelAiImageService get _imageService =>
      _customImageService ??
      NovelAiImageService(
        client: _sharedHttpClient,
        imageBaseUrl: _imageBaseUrl,
        vibeCache: _vibeCache,
        zh: strings.zh,
      );

  NovelAiTextService get _textService =>
      _customTextService ??
      NovelAiTextService(
        client: _sharedHttpClient,
        textBaseUrl: _textBaseUrl,
        zh: strings.zh,
      );

  Future<void> initialize() async {
    final state = await _storage.load();
    _themePreset = state.themePreset;
    _language = state.language;
    _sidebarExpanded = state.sidebarExpanded;
    _closeToTray = state.closeToTray;
    _alwaysShowTrayIcon = state.alwaysShowTrayIcon;
    _rememberWindow = state.rememberWindow;
    _startMinimized = state.startMinimized;
    _tagSuggestionsEnabled = state.tagSuggestionsEnabled;
    _tagService.clear();
    _novelAiToken = state.novelAiToken;
    _apiBaseUrl = state.apiBaseUrl;
    _imageBaseUrl = state.imageBaseUrl;
    _textBaseUrl = state.textBaseUrl;
    _subscription = state.subscription;
    _archive = state.archive;
    if (Platform.isMacOS &&
        _archive.saveRootDir.isNotEmpty &&
        _storage.customFilePath == null) {
      final restored = await WindowChrome.archiveFolder(_archive.saveRootDir);
      _archivePermissionLost = restored == null;
      if (restored != null) _archive = _archive.copyWith(saveRootDir: restored);
    }
    _invalidateDriveSyncStatus();
    _drive = state.drive;
    _proxy = state.proxy;
    NetworkProxyManager.applyConfig(_proxy);
    unawaited(refreshSystemProxy());
    _snippets = List<Snippet>.from(state.snippets);
    _categories = List<SnippetCategory>.from(state.categories);
    _deletedCategoryNames
      ..clear()
      ..addAll(state.deletedCategoryNames);
    _deletedCategoryTimestamps = Map<String, int>.from(
      state.deletedCategoryTimestamps,
    );
    _categoryUpdatedAt = Map<String, int>.from(state.categoryUpdatedAt);
    _pinCharacterCategory();
    _deletedSnippetIds = Map<String, int>.from(state.deletedSnippetIds);
    _deletedPresetIds = Map<String, int>.from(state.deletedPresetIds);
    _deletedStoryIds = Map<String, int>.from(state.deletedStoryIds);
    _deletedGalleryCollectionIds = Map<String, int>.from(
      state.deletedGalleryCollectionIds,
    );
    _presets = List<Preset>.from(state.presets);
    _aiProfiles = List<AiProfile>.from(state.aiProfiles);
    _activeAiProfileId = state.activeAiProfileId;
    _usageEvents = List<UsageEvent>.from(state.usageEvents);
    _favoriteImagePaths = state.favoriteImagePaths
        .map(ImageArchiveService.favoriteKey)
        .toSet();
    _galleryCollections = List<GalleryCollection>.from(
      state.galleryCollections,
    );
    _galleryImageCollections = {
      for (final e in state.galleryImageCollections.entries)
        e.key: List<String>.from(e.value),
    };
    _galleryImageCollectionsUpdatedAt = Map<String, int>.from(
      state.galleryImageCollectionsUpdatedAt,
    );
    final startupCleaned = _deduplicateLocalState(persistIfChanged: false);
    _customEstimateCost = state.customEstimateCost;
    _generationDefaults = state.generationDefaults;
    _workflow = state.workflow;
    _localPreferences = state.localPreferences;
    _applyCacheBudget();
    if (!_initialized && identical(_config, const GenerationConfig())) {
      _config = _generationDefaults.config;
    }
    _stories = state.stories.isEmpty
        ? _fallbackStories()
        : List<StoryDocument>.from(state.stories);
    _activeStoryId = state.activeStoryId ?? _stories.first.id;
    _storyConfig = state.storyConfig;
    _storyProgress.addAll(state.storyProgress);
    _storyScripts = List.of(state.storyScripts);
    _storyEvents = List<StoryUsageEvent>.from(state.storyEvents);
    _storyContentVersion++;

    try {
      _resolvedSaveRootDir = await _archiveService.resolveDefaultRootDir();
    } catch (_) {
      _resolvedSaveRootDir = '';
    }
    final loadedStories = _stories;
    final restored = await _storyAssets.restoreImagePaths(
      loadedStories,
      _resolvedSaveRootDir,
    );
    if (_disposed) return;
    final movedImages =
        identical(loadedStories, _stories) && !identical(restored, _stories);
    if (movedImages) _stories = restored;

    if (!_initialized) {
      await _draft.initialize(state.draftRecoveryEnabled);
      if (_disposed) return;
    }
    _initialized = true;
    final shouldHashOnBoot =
        _drive.isConnected && (_drive.syncConfig || _drive.syncStats);
    if (shouldHashOnBoot) {
      _lastKnownLocalContentHash = _computeSyncContentHash();
    }
    notifyListeners();
    if (startupCleaned > 0 ||
        movedImages ||
        state.archive.saveRootDir != _archive.saveRootDir ||
        !state.favoriteImagePaths.containsAll(_favoriteImagePaths)) {
      await _persist(trackDirty: false);
      if (_disposed) return;
      if (shouldHashOnBoot) {
        _lastKnownLocalContentHash = _computeSyncContentHash();
      }
    }

    if (effectiveSaveRootDir.isNotEmpty) {
      unawaited(refreshGallery());
    }
    if (isLoggedIn) {
      unawaited(refreshSubscription(silent: true));
    }
    if (_drive.hasGrant && (!_drive.isConnected || _drive.owner.isNotEmpty)) {
      unawaited(_rebindRootFolder());
    } else if (_drive.isConnected) {
      unawaited(refreshCloudImages(silent: true));
      unawaited(scanLegacyDriveFolders(silent: true));
      if (_drive.autoSync && (_drive.syncConfig || _drive.syncStats)) {
        unawaited(
          syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: true),
        );
      }
    }
    _restartDriveSyncTimer();
  }

  Timer? _persistDebounceTimer;

  @override
  void dispose() {
    _disposed = true;
    _activeStoryHttpClient?.close();
    _activeStoryHttpClient = null;
    _sharedHttpClient.close();
    _aiService.close();
    _driveService.close();
    _storyCompressor.clear();
    _driveTaskProgress.dispose();
    _appAppearance.dispose();
    _draft.dispose();
    _tagService.dispose();
    _cacheTimer?.cancel();
    vibeCache.onWrite = null;
    _subscriptionTimer?.cancel();
    _driveUploadDebounceTimer?.cancel();
    final hadPendingDirty = _persistDebounceTimer?.isActive == true;
    final hadPendingPos = _positionPersistTimer?.isActive == true;
    _positionPersistTimer?.cancel();
    for (final n in _cloudThumbNotifiers.values) {
      n.dispose();
    }
    _cloudThumbNotifiers.clear();
    if (hadPendingDirty || hadPendingPos) {
      _persistDebounceTimer?.cancel();
      _persistDebounceTimer = null;
      _positionPersistTimer = null;
      unawaited(_persist(trackDirty: false));
    }
    super.dispose();
  }

  void _schedulePersist({Duration delay = const Duration(milliseconds: 650)}) {
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = Timer(delay, () {
      _persistDebounceTimer = null;
      unawaited(_persist());
    });
  }

  bool _saveFailed = false;
  bool _stateConflict = false;
  bool get saveFailed => _saveFailed;
  bool get stateConflict => _stateConflict;

  /// An exit cannot rely on the lifecycle notification arriving before the
  /// process disappears. Save a fresh snapshot behind every pending write.
  Future<bool> saveNow() async {
    try {
      flushStoryEdits?.call();
      _persistDebounceTimer?.cancel();
      _persistDebounceTimer = null;
      _positionPersistTimer?.cancel();
      _positionPersistTimer = null;
      await _persist(reportFailure: true, trackDirty: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  void flushPendingPersist() {
    flushStoryEdits?.call();
    unawaited(flushStudioDraft());
    final hadPendingDirty = _persistDebounceTimer?.isActive == true;
    final hadPendingPos = _positionPersistTimer?.isActive == true;
    if (hadPendingDirty || hadPendingPos) {
      _persistDebounceTimer?.cancel();
      _persistDebounceTimer = null;
      _positionPersistTimer?.cancel();
      _positionPersistTimer = null;
      unawaited(_persist(trackDirty: hadPendingDirty));
    }
  }

  Completer<void>? _credentialCommit;
  Future<void> _persist({
    bool reportFailure = false,
    bool trackDirty = true,
    ({String? token, List<AiProfile> profiles, String? active})? credentials,
  }) async {
    if (credentials == null && _credentialCommit != null) {
      await _credentialCommit!.future;
    }
    // Preserve dirty tracking when a non-dirty save (e.g. reading position or
    // UI toggle) supersedes an already-armed syncable debounced persist.
    final shouldTrackDirty =
        trackDirty || (_persistDebounceTimer?.isActive == true);
    // This snapshot includes all previously debounced changes.
    _persistDebounceTimer?.cancel();
    _persistDebounceTimer = null;
    _positionPersistTimer?.cancel();
    _positionPersistTimer = null;
    try {
      await _storage.save(
        AppPersistedState(
          themePreset: _themePreset,
          language: _language,
          sidebarExpanded: _sidebarExpanded,
          closeToTray: _closeToTray,
          alwaysShowTrayIcon: _alwaysShowTrayIcon,
          rememberWindow: _rememberWindow,
          startMinimized: _startMinimized,
          tagSuggestionsEnabled: _tagSuggestionsEnabled,
          draftRecoveryEnabled: draftRecoveryEnabled,
          novelAiToken: credentials?.token ?? _novelAiToken,
          apiBaseUrl: _apiBaseUrl,
          imageBaseUrl: _imageBaseUrl,
          textBaseUrl: _textBaseUrl,
          subscription: credentials?.token == null ? _subscription : null,
          archive: _archive,
          drive: _drive,
          proxy: _proxy,
          snippets: _snippets,
          categories: _categories,
          deletedCategoryNames: Set.of(_deletedCategoryNames),
          deletedCategoryTimestamps: Map<String, int>.from(
            _deletedCategoryTimestamps,
          ),
          categoryUpdatedAt: Map<String, int>.from(_categoryUpdatedAt),
          deletedSnippetIds: Map<String, int>.from(_deletedSnippetIds),
          deletedPresetIds: Map<String, int>.from(_deletedPresetIds),
          deletedStoryIds: Map<String, int>.from(_deletedStoryIds),
          deletedGalleryCollectionIds: Map<String, int>.from(
            _deletedGalleryCollectionIds,
          ),
          presets: _presets,
          aiProfiles: credentials?.profiles ?? _aiProfiles,
          activeAiProfileId: credentials?.active ?? _activeAiProfileId,
          usageEvents: _usageEvents,
          favoriteImagePaths: _favoriteImagePaths,
          galleryCollections: _galleryCollections,
          galleryImageCollections: _galleryImageCollections,
          galleryImageCollectionsUpdatedAt: _galleryImageCollectionsUpdatedAt,
          customEstimateCost: _customEstimateCost,
          generationDefaults: _generationDefaults,
          workflow: _workflow,
          localPreferences: _localPreferences,
          stories: _stories,
          storyProgress: {
            for (final s in _stories)
              if (_storyProgress.containsKey(s.id)) s.id: _storyProgress[s.id]!,
          },
          activeStoryId: _activeStoryId,
          storyConfig: _storyConfig,
          storyScripts: List.of(_storyScripts),
          storyEvents: _storyEvents,
        ),
      );
      if (_saveFailed) {
        _stateConflict = _saveFailed = false;
        _notifyIfAlive();
      }
      if (shouldTrackDirty && !_disposed) {
        _checkLocalSyncDirty();
      }
    } catch (e) {
      final conflict = e is StateConflict;
      if (!_saveFailed || _stateConflict != conflict) {
        _saveFailed = true;
        _stateConflict = conflict;
        if (!_disposed) notifyListeners();
      }
      if (reportFailure) {
        throw GoogleDriveException(
          strings.zh ? '无法保存本地数据，请检查磁盘空间和写入权限。' : 'Cannot save local changes. Check disk space and write permissions.',
        );
      }
    }
  }

  // ---- Navigation & Appearance ----

  void selectDestination(AppDestination dest) {
    if (_destination == dest) return;
    _destination = dest;
    if (dest == AppDestination.account) {
      unawaited(_loadAccountDetailsIfNeeded());
    }
    notifyListeners();
    if (dest == AppDestination.gallery) {
      unawaited(refreshGallery());
      if (_drive.isConnected) {
        if (_cloudImages.isEmpty) {
          unawaited(refreshCloudImages(silent: true));
        } else {
          unawaited(checkCloudImagesForUpdates(silent: true));
        }
      }
    }
  }

  void setThemePreset(AppThemePreset preset) {
    if (_themePreset == preset) return;
    _themePreset = preset;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void cycleThemePreset() {
    final values = AppThemePreset.values;
    final next = values[(_themePreset.index + 1) % values.length];
    setThemePreset(next);
  }

  void setLanguage(AppLanguage lang) {
    if (_language == lang) return;
    _language = lang;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setCloseToTray(bool enabled) {
    if (_closeToTray == enabled) return;
    _closeToTray = enabled;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setAlwaysShowTrayIcon(bool enabled) {
    if (_alwaysShowTrayIcon == enabled) return;
    _alwaysShowTrayIcon = enabled;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setRememberWindow(bool enabled) {
    if (_rememberWindow == enabled) return;
    _rememberWindow = enabled;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setStartMinimized(bool enabled) {
    if (_startMinimized == enabled) return;
    _startMinimized = enabled;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setTagSuggestionsEnabled(bool enabled) {
    if (_tagSuggestionsEnabled == enabled) return;
    _tagSuggestionsEnabled = enabled;
    _tagService.clear();
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  Future<List<TagSuggestion>> suggestTags(
    TagFragment fragment,
    NaiModel model,
  ) async {
    if (_disposed || !_tagSuggestionsEnabled || !isLoggedIn) return const [];
    return _tagService.suggest(
      imageBaseUrl: _imageBaseUrl,
      token: _novelAiToken,
      model: model,
      fragment: fragment,
    );
  }

  void toggleLanguage() {
    setLanguage(_language == AppLanguage.zh ? AppLanguage.en : AppLanguage.zh);
  }

  void toggleSidebar() {
    _sidebarExpanded = !_sidebarExpanded;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setSidebarExpanded(bool value) {
    if (_sidebarExpanded == value) return;
    _sidebarExpanded = value;
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  void setStudioMode(StudioWorkspaceMode mode) {
    if (_studioMode == mode) return;
    _studioMode = mode;
    notifyListeners();
  }

  void toggleLibraryPane() {
    if (_studioMode == StudioWorkspaceMode.story) {
      _showStoryShelfPane = !_showStoryShelfPane;
    } else {
      _showLibraryPane = !_showLibraryPane;
    }
    notifyListeners();
  }

  void toggleStoryShelfPane() {
    _showStoryShelfPane = !_showStoryShelfPane;
    notifyListeners();
  }

  void toggleStoryInspectorPane() {
    _showStoryInspectorPane = !_showStoryInspectorPane;
    notifyListeners();
  }

  void setShowLibraryPane(bool value) {
    if (_showLibraryPane == value) return;
    _showLibraryPane = value;
    notifyListeners();
  }

  void toggleParamsPane() {
    _showParamsPane = !_showParamsPane;
    notifyListeners();
  }

  void openStudioInspector(StudioInspectorTab tab) {
    if (_showParamsPane && _studioInspectorTab == tab) return;
    _showParamsPane = true;
    _studioInspectorTab = tab;
    notifyListeners();
  }

  void setLibraryTabIndex(int idx) {
    final next = idx.clamp(0, 2);
    if (_libraryTabIndex == next && _showLibraryPane) return;
    _libraryTabIndex = next;
    _showLibraryPane = true;
    notifyListeners();
  }

  void setManagerTabIndex(int idx) {
    final next = idx.clamp(0, 1);
    if (_managerTabIndex == next) return;
    _managerTabIndex = next;
    notifyListeners();
  }

  void openLibraryManager({int tab = 0}) {
    _managerTabIndex = tab.clamp(0, 1);
    _destination = AppDestination.library;
    notifyListeners();
  }

  void setSettingsTabIndex(int idx) {
    final next = idx.clamp(0, 4);
    if (_settingsTabIndex == next) return;
    _settingsTabIndex = next;
    notifyListeners();
  }

  void openSettingsTab(int tab) {
    _settingsTabIndex = tab.clamp(0, 4);
    _destination = AppDestination.settings;
    notifyListeners();
  }

  // ---- Account & Authentication ----

  void _clearAccountDetails() {
    _refreshOnBillingReturn = false;
    _accountDetailsRequest = null;
    _priorityCheckedAt = null;
    _informationCheckedAt = null;
    _accountDetailsRefreshFailed = false;
    _accountPriority = null;
    _accountInformation = null;
  }

  void _acceptSubscription(AccountSubscription next) {
    _subscription = next;
    // A /user/data fallback can supply either or both sets of details.
    final now = DateTime.now();
    _priorityCheckedAt = next.priority == null ? null : now;
    _informationCheckedAt = next.information == null ? null : now;
    if (next.priority != null || next.information != null) {
      _accountDetailsRequest = null;
      _accountPriority = next.priority ?? _accountPriority;
      _accountInformation = next.information ?? _accountInformation;
      _accountDetailsRefreshFailed = false;
    }
  }

  // The account page stays mounted offstage. Only fetch these optional fields
  // when it is visible, independently of login, quota polling and persistence.
  Future<void> _loadAccountDetailsIfNeeded() async {
    if (_disposed ||
        _subscriptionPaused ||
        _destination != AppDestination.account ||
        _novelAiToken.trim().isEmpty ||
        _isAuthenticating ||
        _subscriptionRefresh != null ||
        accountDetailsLoading) {
      return;
    }
    final now = DateTime.now();
    bool due(DateTime? last) {
      if (last == null) return true;
      final age = now.difference(last);
      return age.isNegative || age >= _subscriptionInterval;
    }

    final priority = due(_priorityCheckedAt);
    final information = due(_informationCheckedAt);
    if (!priority && !information) return;
    final request = _accountDetailsRequest = Object();
    final service = _authService;
    final token = _novelAiToken;
    bool current() => !_disposed && identical(request, _accountDetailsRequest);
    var failed = false;
    Future<void> load<T>(
      Future<T> Function() read,
      void Function(T) apply,
    ) async {
      final T value;
      try {
        value = await read();
      } catch (_) {
        // Retain the last reading for this section. Never surface raw responses.
        failed = true;
        return;
      }
      if (current()) {
        apply(value);
        notifyListeners();
      }
    }

    await Future.wait([
      if (priority)
        load(() => service.fetchPriority(token), (v) => _accountPriority = v),
      if (information)
        load(
          () => service.fetchAccountInformation(token),
          (v) => _accountInformation = v,
        ),
    ]);
    if (!current()) return;
    _accountDetailsRequest = null;
    _accountDetailsRefreshFailed = failed;
    final completedAt = DateTime.now();
    if (priority) _priorityCheckedAt = completedAt;
    if (information) _informationCheckedAt = completedAt;
    notifyListeners();
  }

  void _resetSubscriptionRefresh() {
    _clearAccountDetails();
    _subscriptionTimer?.cancel();
    _nextSubscriptionCheck = null;
    _subscriptionRefresh = null;
    _usageRefreshPending = false;
    _subscriptionRefreshFailed = false;
  }

  void _scheduleSubscriptionRefresh() {
    _subscriptionTimer?.cancel();
    _nextSubscriptionCheck = null;
    if (!_subscriptionRefreshFailed) unawaited(_loadAccountDetailsIfNeeded());
    final sub = _subscription;
    if (_disposed ||
        !isLoggedIn ||
        (sub != null && (!sub.active || sub.tier != SubscriptionTier.opus))) {
      return;
    }
    final delay = _subscriptionRefreshFailed
        ? _subscriptionInterval * 2
        : _subscriptionInterval;
    _nextSubscriptionCheck = DateTime.now().add(delay);
    if (!_subscriptionPaused) _armSubscriptionTimer(delay);
  }

  void _armSubscriptionTimer(Duration delay) {
    _subscriptionTimer = Timer(delay, () {
      unawaited(refreshSubscription(silent: true));
    });
  }

  void setBillingVisitPending(bool pending) {
    _refreshOnBillingReturn = pending && !_disposed && isLoggedIn;
  }

  void setSubscriptionPollingPaused(bool paused) {
    if (_disposed) return;
    // On desktop a browser can take focus without hiding the app. In that
    // case we still get resumed, but the regular polling timer was never paused.
    if (!paused && _refreshOnBillingReturn) {
      _refreshOnBillingReturn = false;
      _subscriptionPaused = false;
      refreshAccountUsage();
      return;
    }
    if (_subscriptionPaused == paused) return;
    _subscriptionPaused = paused;
    _subscriptionTimer?.cancel();
    final due = _nextSubscriptionCheck;
    if (paused) return;
    final remaining = due?.difference(DateTime.now());
    if (remaining != null &&
        (remaining <= Duration.zero ||
            subscriptionStale && !_subscriptionRefreshFailed)) {
      unawaited(refreshSubscription(silent: true));
    } else {
      if (remaining != null) _armSubscriptionTimer(remaining);
      unawaited(_loadAccountDetailsIfNeeded());
      if (accountDetailsLoading) notifyListeners();
    }
  }

  Future<void> loginWithToken(String token) async {
    _resetSubscriptionRefresh();
    final request = ++_authRequest;
    _isAuthenticating = true;
    _authError = null;
    notifyListeners();
    try {
      final sub = await _authService.fetchSubscription(token.trim());
      if (_disposed || request != _authRequest) return;
      _prepareLogin(token.trim());
      _acceptSubscription(sub);
      await _persist();
    } catch (e) {
      if (_disposed || request != _authRequest) return;
      _authError = e.toString();
      rethrow;
    } finally {
      if (!_disposed && request == _authRequest) {
        _isAuthenticating = false;
        _scheduleSubscriptionRefresh();
        notifyListeners();
      }
    }
  }

  Future<void> loginWithEmailPassword({
    required String email,
    required String password,
  }) async {
    _resetSubscriptionRefresh();
    final request = ++_authRequest;
    _isAuthenticating = true;
    _authError = null;
    notifyListeners();
    try {
      final accessToken = await _authService.loginWithCredentials(
        email: email,
        password: password,
      );
      if (_disposed || request != _authRequest) return;
      final sub = await _authService.fetchSubscription(
        accessToken,
        accountHint: email.trim(),
      );
      if (_disposed || request != _authRequest) return;
      _prepareLogin(accessToken);
      _acceptSubscription(sub);
      await _persist();
    } catch (e) {
      if (_disposed || request != _authRequest) return;
      _authError = e.toString();
      rethrow;
    } finally {
      if (!_disposed && request == _authRequest) {
        _isAuthenticating = false;
        _scheduleSubscriptionRefresh();
        notifyListeners();
      }
    }
  }

  // A native continuation or speech request can outlive its dialog, login
  // or endpoint. Capture only the session identity, never the token.
  VoidCallback captureTextUsageRefresh() {
    final session = _accountSession;
    final endpoint = _textBaseUrl;
    return () {
      if (session == _accountSession && endpoint == _textBaseUrl) {
        refreshAccountUsage();
      }
    };
  }

  // A request started before a charge can return an old balance or details.
  // Keep the last confirmed values until a new reading arrives. Completions
  // during the same in-flight request need only one follow-up.
  void refreshAccountUsage() {
    if (_disposed || !isLoggedIn) return;
    _accountDetailsRequest = null;
    _priorityCheckedAt = null;
    _informationCheckedAt = null;
    if (_subscriptionRefresh != null) {
      _usageRefreshPending = true;
    } else {
      unawaited(refreshSubscription(silent: true));
    }
  }

  Future<void> refreshSubscription({bool silent = false}) async {
    if (_disposed || !isLoggedIn) return;
    final inFlight = _subscriptionRefresh;
    if (inFlight != null) {
      if (!silent && !_isAuthenticating) {
        _isAuthenticating = true;
        _authError = null;
        notifyListeners();
      }
      return inFlight.future;
    }
    if (_isAuthenticating) return;
    _subscriptionTimer?.cancel();
    _nextSubscriptionCheck = null;
    final pending = _subscriptionRefresh = Completer<void>();
    final request = ++_authRequest;
    if (!silent) {
      _isAuthenticating = true;
      _authError = null;
      notifyListeners();
    }
    try {
      final subscription = await _authService.fetchSubscription(
        _novelAiToken,
        accountHint: _subscription?.accountHint,
      );
      if (_disposed || request != _authRequest || _usageRefreshPending) return;
      // A poll with no balance or quota change should not rewrite the library.
      final changed =
          jsonEncode(_subscription?.toJson()?..remove('checkedAt')) !=
          jsonEncode(subscription.toJson()..remove('checkedAt'));
      _acceptSubscription(subscription);
      _subscriptionRefreshFailed = false;
      if (changed) await _persist();
    } catch (e) {
      if (!_disposed && request == _authRequest && !_usageRefreshPending) {
        _subscriptionRefreshFailed = true;
        if (_isAuthenticating) _authError = e.toString();
      }
    } finally {
      pending.complete();
      if (!_disposed && request == _authRequest) {
        _subscriptionRefresh = null;
        _isAuthenticating = false;
        if (_usageRefreshPending) {
          _usageRefreshPending = false;
          unawaited(refreshSubscription(silent: true));
        } else {
          _scheduleSubscriptionRefresh();
        }
        notifyListeners();
      }
    }
  }

  void _prepareLogin(String token) {
    _tagService.clear();
    _accountSession = Object();
    _storyCompressor.clear();
    _novelAiToken = token;
  }

  Future<void> logout() async {
    _studioImages = const StudioImages();
    _accountSession = Object();
    _storyCompressor.clear();
    _authRequest++;
    _resetSubscriptionRefresh();
    _isAuthenticating = false;
    _tagService.clear();
    _novelAiToken = '';
    _subscription = null;
    _authError = null;
    notifyListeners();
    await _persist();
  }

  void updateEndpoints({
    required String apiUrl,
    required String imageUrl,
    String? textUrl,
  }) {
    final previousApi = _apiBaseUrl;
    _apiBaseUrl = apiUrl.trim().isEmpty
        ? NovelAiAuthService.defaultApiBaseUrl
        : apiUrl.trim();
    if (_apiBaseUrl != previousApi) {
      _accountSession = Object();
      if (_subscriptionRefresh != null || _isAuthenticating) {
        // A pending quota check or login belongs to the previous endpoint.
        _authRequest++;
        _resetSubscriptionRefresh();
        _isAuthenticating = false;
        _scheduleSubscriptionRefresh();
      } else {
        _clearAccountDetails();
      }
    }
    final previousImagesUrl = _imageBaseUrl;
    _imageBaseUrl = imageUrl.trim().isEmpty
        ? NovelAiImageService.defaultImageBaseUrl
        : imageUrl.trim();
    if (_imageBaseUrl != previousImagesUrl) {
      _tagService.clear();
      _studioImages = const StudioImages();
    }
    if (textUrl != null) {
      _textBaseUrl = textUrl.trim().isEmpty
          ? NovelAiTextService.defaultTextBaseUrl
          : textUrl.trim();
    }
    notifyListeners();
    unawaited(_persist());
  }

  // ---- Storyteller (Text Generation) ----

  void _clearStoryUndoHistory() {
    _storyUndoStack.clear();
    _storyRedoStack.clear();
    _lastStoryContinuationPrevContent = null;
    _lastStoryGuidance = '';
    _stoppedStory = null;
  }

  void _pushStoryUndo(
    StoryBook previousContent, {
    Set<String> appended = const {},
    String layoutId = '',
    bool artOnly = false,
  }) {
    _lastStoryContinuationPrevContent = null;
    if (!artOnly &&
        appended.isEmpty &&
        _storyUndoStack.isNotEmpty &&
        !_storyUndoStack.last.artOnly &&
        _storyUndoStack.last.book == previousContent) {
      return;
    }
    _storyUndoStack.add(
      _bookEdit(previousContent, appended, layoutId, artOnly),
    );
    if (_storyUndoStack.length > 20) {
      _storyUndoStack.removeAt(0);
    }
    _storyRedoStack.clear();
  }

  VoidCallback? flushStoryEdits;

  void selectChapter(String id) {
    if (_isGeneratingStory ||
        id == activeChapterId ||
        (id.isNotEmpty && activeStory.book.chapter(id) == null)) {
      return;
    }
    flushStoryEdits?.call();
    _storyProgress[activeStory.id] = storyProgress.select(id);
    _storyContentVersion++;
    _lastStoryContinuationPrevContent = null;
    _storyError = null;
    notifyListeners();
    _schedulePersist();
  }

  void selectStory(String id) {
    if (_activeStoryId == id) return;
    flushStoryEdits?.call();
    _activeStoryId = id;
    _clearStoryUndoHistory();
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
  }

  StoryDocument createBlankStory({String? title, String category = ''}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final doc = StoryDocument(
      id: _uuid.v4(),
      title: title ?? (strings.zh ? '未命名故事' : 'Untitled Story'),
      category: category.trim(),
      createdAtMs: now,
      updatedAtMs: now,
    );
    _stories = [doc, ..._stories];
    _activeStoryId = doc.id;
    _clearStoryUndoHistory();
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
    return doc;
  }

  StoryDocument createStoryFromTemplate(StoryStarterTemplate tpl) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final doc = StoryDocument(
      id: _uuid.v4(),
      title: tpl.title,
      content: tpl.opening,
      memory: tpl.memory,
      authorsNote: tpl.authorsNote,
      lorebook: tpl.lorebook
          .map((e) => e.copyWith(id: _uuid.v4()))
          .toList(growable: false),
      adventureMode: tpl.adventureMode,
      category: tpl.zhTag.split('/').first.trim(),
      createdAtMs: now,
      updatedAtMs: now,
    );
    _stories = [doc, ..._stories];
    _activeStoryId = doc.id;
    _clearStoryUndoHistory();
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
    return doc;
  }

  void duplicateStory(String id) {
    final idx = _stories.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final src = _stories[idx];
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = src.copyWith(
      id: _uuid.v4(),
      title: '${src.title} (${strings.zh ? "副本" : "Copy"})',
      pinned: false,
      createdAtMs: now,
      updatedAtMs: now,
    );
    _stories = [copy, ..._stories];
    _activeStoryId = copy.id;
    _clearStoryUndoHistory();
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
  }

  void toggleStoryPin(String id) {
    final idx = _stories.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final list = List<StoryDocument>.from(_stories);
    list[idx] = list[idx].copyWith(
      pinned: !list[idx].pinned,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _stories = list;
    notifyListeners();
    unawaited(_persist());
  }

  void updateStoryCategory(String id, String category) {
    final idx = _stories.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final list = List<StoryDocument>.from(_stories);
    list[idx] = list[idx].copyWith(
      category: category.trim(),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _stories = list;
    notifyListeners();
    unawaited(_persist());
  }

  StorySnapshot createStorySnapshot({String? label}) {
    final cur = activeStory;
    final now = DateTime.now();
    String pad(int n) => n.toString().padLeft(2, '0');
    final defaultLabel =
        '${pad(now.month)}-${pad(now.day)} ${pad(now.hour)}:${pad(now.minute)}';
    final snap = StorySnapshot(
      id: _uuid.v4(),
      label: (label?.trim().isNotEmpty ?? false) ? label!.trim() : defaultLabel,
      content: cur.content,
      book: cur.book,
      createdAtMs: now.millisecondsSinceEpoch,
    );
    final nextSnapshots = [snap, ...cur.snapshots].take(15).toList();
    updateActiveStory(
      cur.copyWith(snapshots: nextSnapshots),
      immediatePersist: true,
    );
    return snap;
  }

  void restoreStorySnapshot(String snapshotId) {
    final cur = activeStory;
    final target = cur.snapshots.where((s) => s.id == snapshotId).firstOrNull;
    if (target == null) return;
    _pushStoryUndo(cur.book);
    updateActiveStory(
      cur.copyWith(
        book: _restoreBook(target.book ?? StoryBook.fromText(target.content)),
      ),
      bumpContentVersion: true,
      immediatePersist: true,
    );
  }

  void deleteStorySnapshot(String snapshotId) {
    final cur = activeStory;
    updateActiveStory(
      cur.copyWith(
        snapshots: cur.snapshots.where((s) => s.id != snapshotId).toList(),
      ),
      immediatePersist: true,
    );
  }

  StoryDocument? deleteStory(String id) {
    final idx = _stories.indexWhere((s) => s.id == id);
    if (idx < 0) return null;
    final removed = _stories[idx];
    _deletedStoryIds[id] = _nextEdit(removed.updatedAtMs);
    _stories = _stories.where((s) => s.id != id).toList();
    if (_stories.isEmpty) {
      _stories = _fallbackStories();
    }
    if (_activeStoryId == id) {
      _activeStoryId = _stories.first.id;
      _clearStoryUndoHistory();
      _storyContentVersion++;
    }
    if (_pendingStoryIllustration?.storyId == id) {
      _pendingStoryIllustration = null;
    }
    notifyListeners();
    unawaited(_persist());
    return removed;
  }

  void restoreStory(StoryDocument doc) {
    if (_stories.any((s) => s.id == doc.id)) return;
    final removed = _deletedStoryIds.remove(doc.id);
    _stories = [
      doc.copyWith(
        updatedAtMs: _nextEdit(max(removed ?? 0, doc.updatedAtMs)),
        priorDeletionMs: max(removed ?? 0, doc.priorDeletionMs),
      ),
      ..._stories,
    ];
    _activeStoryId = doc.id;
    _clearStoryUndoHistory();
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
  }

  StoryDocument importStoryText({
    required String title,
    required String content,
    StoryBook? book,
    List<StoryIllustration> illustrations = const [],
    StoryIllustration? cover,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cleanTitle = title.trim().isEmpty
        ? (strings.zh ? '导入的故事' : 'Imported Story')
        : title.trim();
    final doc = StoryDocument(
      id: _uuid.v4(),
      title: cleanTitle,
      illustrations: illustrations,
      coverImagePath: cover?.imagePath ?? '',
      coverIllustrationId: cover?.id ?? '',
      coverUpdatedAtMs: cover == null ? 0 : now,
      book:
          book ??
          StoryBook.fromText(
            content.replaceAll('\r\n', '\n'),
            updatedAtMs: now,
          ),
      createdAtMs: now,
      updatedAtMs: now,
    );
    _stories = [doc, ..._stories];
    _activeStoryId = doc.id;
    _clearStoryUndoHistory();
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    _storyContentVersion++;
    notifyListeners();
    unawaited(_persist());
    return doc;
  }

  void updateActiveStory(
    StoryDocument next, {
    bool bumpContentVersion = false,
    bool rememberPreviousText = false,
    bool notify = true,
    bool immediatePersist = false,
  }) {
    if (activeStory.id != next.id) {
      _clearStoryUndoHistory();
    } else if (activeStory.book != next.book) {
      if (rememberPreviousText) _pushStoryUndo(activeStory.book);
      _lastStoryContinuationPrevContent = null;
    }
    final now = _nextEdit(next.updatedAtMs);
    final idx = _stories.indexWhere((s) => s.id == next.id);
    final old = idx < 0 ? null : _stories[idx];
    final stamped = next.copyWith(
      updatedAtMs: now,
      illustrations:
          old != null && identical(old.illustrations, next.illustrations)
          ? reanchorStoryImages(old.book, next.book, next.illustrations, now)
          : null,
    );
    if (idx >= 0) {
      final list = List<StoryDocument>.from(_stories);
      list[idx] = stamped;
      _stories = list;
    } else {
      _stories = [stamped, ..._stories];
    }
    _activeStoryId = stamped.id;
    if (bumpContentVersion) {
      _storyContentVersion++;
    }
    if (notify) {
      notifyListeners();
    }
    if (immediatePersist) {
      _persistDebounceTimer?.cancel();
      _persistDebounceTimer = null;
      unawaited(_persist());
    } else {
      _schedulePersist();
    }
  }

  void upsertLorebookEntry(LorebookEntry entry) {
    final cur = activeStory;
    final resolved = entry.id.isEmpty ? entry.copyWith(id: _uuid.v4()) : entry;
    final list = List<LorebookEntry>.from(cur.lorebook);
    final idx = list.indexWhere((e) => e.id == resolved.id);
    if (idx >= 0) {
      list[idx] = resolved;
    } else {
      list.add(resolved);
    }
    final oldName = idx < 0 ? null : cur.lorebook[idx].name;
    final stamp = _nextEdit(cur.updatedAtMs);
    updateActiveStory(
      cur.copyWith(
        lorebook: list,
        updatedAtMs: stamp,
        illustrations: oldName == null || oldName == resolved.name
            ? null
            : [
                for (final i in cur.illustrations)
                  if (i.loreEntryId == resolved.id && i.caption == oldName)
                    i.copyWith(
                      caption: resolved.name,
                      updatedAtMs: max(stamp, i.updatedAtMs + 1),
                    )
                  else
                    i,
              ],
      ),
    );
  }

  void deleteLorebookEntry(String entryId) {
    final cur = activeStory;
    final removed = cur.portraitsFor(entryId).toList();
    final now = _nextEdit(cur.updatedAtMs);
    if (_pendingStoryIllustration?.storyId == cur.id &&
        _pendingStoryIllustration?.loreEntryId == entryId) {
      _pendingStoryIllustration = null;
    }
    updateActiveStory(
      cur.copyWith(
        lorebook: cur.lorebook.where((e) => e.id != entryId).toList(),
        illustrations: removed.isEmpty
            ? null
            : cur.illustrations.where((i) => i.loreEntryId != entryId).toList(),
        deletedIllustrations: {
          ...cur.deletedIllustrations,
          for (final image in removed)
            image.id: max(now, image.updatedAtMs + 1),
        },
        updatedAtMs: now,
      ),
      immediatePersist: true,
    );
  }

  void updateStoryConfig(StoryGenerationConfig next) {
    if (!next.compressContext) _storyCompressor.clear();
    _recapFailed = null;
    _storyConfig = next;
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    notifyListeners();
    unawaited(_persist());
  }

  Future<List<int>> encodeStoryText(NaiTextModel model, String text) =>
      _textService.encodeText(token: _novelAiToken, model: model, text: text);

  void stopStoryGeneration() {
    if (_isGeneratingStory) {
      _cancelStoryRequested = true;
      final stop = _stopPreparing;
      if (stop != null && !stop.isCompleted) stop.complete();
      if (_compressingStory) _storyCompressor.cancelPending();
      final client = _activeStoryHttpClient;
      _activeStoryHttpClient = null;
      client?.close();
      _notifyIfAlive();
    }
  }

  void undoLastStoryContinuation() {
    if (_storyUndoStack.isEmpty || _isGeneratingStory) return;
    _lastStoryContinuationPrevContent = null;
    final currentContent = activeStory.book;
    final prev = _storyUndoStack.removeLast();
    _storyRedoStack.add(
      _bookEdit(currentContent, prev.appended, prev.layoutId, prev.artOnly),
    );
    if (_storyRedoStack.length > 20) {
      _storyRedoStack.removeAt(0);
    }
    updateActiveStory(
      _restoreEdit(prev),
      bumpContentVersion: true,
      immediatePersist: true,
    );
  }

  void redoLastStoryChange() {
    if (_storyRedoStack.isEmpty || _isGeneratingStory) return;
    _lastStoryContinuationPrevContent = null;
    final currentContent = activeStory.book;
    final next = _storyRedoStack.removeLast();
    _storyUndoStack.add(
      _bookEdit(currentContent, next.appended, next.layoutId, next.artOnly),
    );
    updateActiveStory(
      _restoreEdit(next),
      bumpContentVersion: true,
      immediatePersist: true,
    );
  }

  void applyRewrittenStoryContent(String nextContent) {
    final cur = activeStory;
    if (activeStoryText == nextContent) return;
    _pushStoryUndo(cur.book);
    updateActiveStory(
      editStoryText(cur, activeChapterId, nextContent),
      bumpContentVersion: true,
      immediatePersist: true,
    );
  }

  Future<String> rewriteStoryExcerpt({
    required String excerpt,
    required String instruction,
  }) async {
    final profile = activeAiProfile;
    if (profile == null) {
      throw const NovelAiTextException(
        '段落润色/改写需要配置自定义 AI 接口，请先在「设置 → AI 接口」中添加（支持 DeepSeek / OpenAI / Gemini / Claude）。',
      );
    }
    return _textService.rewriteExcerptWithCustomAi(
      profile: profile,
      doc: storyForModel(activeStory),
      excerpt: excerpt,
      instruction: instruction,
      config: _storyConfig,
    );
  }

  Future<List<LorebookEntry>> extractStoryLorebook() async {
    final profile = activeAiProfile;
    if (profile == null) {
      throw const NovelAiTextException(
        'AI 自动提取设定集需要配置自定义 AI 接口，请先在「设置 → AI 接口」中添加。',
      );
    }
    return _textService.extractLorebookWithCustomAi(
      profile: profile,
      doc: storyForModel(activeStory),
    );
  }

  Future<void> retryLastStoryContinuation() async {
    if (_isGeneratingStory) return;
    flushStoryEdits?.call();
    final prev = _lastStoryContinuationPrevContent;
    if (prev == null) return;
    await _continueStory(guidance: _lastStoryGuidance, retry: prev);
  }

  String continuationGuidance(String guidance) {
    final clean = guidance.trim();
    return canResumeXialong && clean.isEmpty && !activeStory.adventureMode
        ? _lastStoryGuidance
        : clean;
  }

  Future<void> continueStory({String guidance = ''}) =>
      _continueStory(guidance: guidance);

  Future<void> _continueStory({
    required String guidance,
    StoryBook? retry,
  }) async {
    if (_isGeneratingStory) return;
    final resumeXialong = retry == null && canResumeXialong;
    var cleanGuidance = retry == null
        ? continuationGuidance(guidance)
        : guidance;
    _stoppedStory = null;
    final chapterId = retry == null
        ? activeChapterId
        : _lastStoryContinuationChapterId;
    final before = retry ?? activeStory.book;
    final original = before.chapter(chapterId);
    final current = storyForModel(
      retry == null ? activeStory : activeStory.copyWith(book: retry),
      chapterId: chapterId,
    );
    if (current.content.trim().isEmpty &&
        cleanGuidance.isEmpty &&
        !(current.continuity?.previous.any(
              (c) => c.text.trim().isNotEmpty || c.summary.trim().isNotEmpty,
            ) ??
            false)) {
      _storyError = strings.zh
          ? '请先写几句故事开头，或在左侧点击一个开篇模板试试。'
          : 'Write an opening paragraph or pick a starter template first.';
      notifyListeners();
      return;
    }

    _recapFailed = null;
    _isGeneratingStory = true;
    _cancelStoryRequested = false;
    _storyError = null;
    _storyNeedsSubscriptionHint = false;
    final undoBefore = _storyUndoStack.lastOrNull;
    if (retry == null) _pushStoryUndo(before);
    _lastStoryGuidance = cleanGuidance;

    final config = storyRequestConfig(current);
    final custom = config.backend == StoryEngineBackend.customAi;
    final profile = activeAiProfile;
    final session = _accountSession;
    final endpoint = _textBaseUrl;
    final ownedStoryClient = _customTextService == null ? http.Client() : null;
    if (ownedStoryClient != null) _activeStoryHttpClient = ownedStoryClient;
    final service =
        _customTextService ??
        NovelAiTextService(
          client: ownedStoryClient,
          textBaseUrl: _textBaseUrl,
          zh: strings.zh,
        );
    var workingDoc = current;
    var appliedContent = current.content;
    bool stale() =>
        _disposed ||
        _cancelStoryRequested ||
        session != _accountSession ||
        endpoint != _textBaseUrl ||
        _storyConfig.backend != config.backend ||
        _storyConfig.model != config.model ||
        (custom && profile != activeAiProfile) ||
        activeStory.id != workingDoc.id ||
        (retry != null
            ? !identical(_lastStoryContinuationPrevContent, retry)
            : activeChapterId != chapterId ||
                  activeStoryText != appliedContent);
    notifyListeners();

    final scripts = _storyScripts
        .where((s) => s.appliesTo(workingDoc.id))
        .toList();
    final runner = scripts.isEmpty ? null : StoryScriptRunner(strings.zh);
    VoidCallback? refreshUsage;
    var sawResponse = false;
    try {
      if (runner != null) {
        await runner.start(
          scripts,
          workingDoc,
          model: custom ? activeAiProfile?.model : config.model.id,
          action: workingDoc.adventureMode && cleanGuidance.isNotEmpty
              ? guidance
              : null,
        );
        if (stale()) return;
        cleanGuidance = runner.adventureInput?.trim() ?? cleanGuidance;
      }
      if (workingDoc.adventureMode && cleanGuidance.isNotEmpty) {
        final sep =
            workingDoc.content.isEmpty || workingDoc.content.endsWith('\n')
            ? ''
            : '\n\n';
        final action = switch (runner?.adventureMode) {
          'story' => cleanGuidance,
          'dialogue' => '“$cleanGuidance”',
          _ => '> $cleanGuidance',
        };
        workingDoc = workingDoc.copyWith(
          content: '${workingDoc.content}$sep$action\n\n',
        );
        appliedContent = workingDoc.content;
        if (retry == null) {
          updateActiveStory(
            editStoryText(activeStory, chapterId, workingDoc.content),
            bumpContentVersion: true,
          );
        }
      }
      final customAdventure =
          workingDoc.adventureMode && cleanGuidance.isNotEmpty;
      final nonActionAdventure =
          customAdventure &&
          (runner?.adventureMode == 'story' ||
              runner?.adventureMode == 'dialogue');
      final source = (custom || nonActionAdventure) ? workingDoc : current;
      final direction =
          ((custom && workingDoc.adventureMode) || nonActionAdventure)
          ? ''
          : cleanGuidance;
      final assembled = await _prepareStoryRequest(
        service: service,
        source: source,
        config: config,
        profile: profile,
        runner: runner,
        guidance: direction,
        resume: resumeXialong,
        stale: stale,
      );
      if (assembled == null || stale()) return;
      if (!custom && assembled.promptText.trim().isEmpty) {
        throw NovelAiTextException(
          strings.t(
            '没有可发送的上下文。请检查账号与模型上限，或调低续写篇幅。',
            'No input fits. Check the account and model context limits or reduce output length.',
          ),
        );
      }
      final Stream<String> stream;
      if (custom) {
        if (profile == null) {
          throw const NovelAiTextException(
            '尚未配置自定义 AI 接口，请先在「设置 → AI 接口」中添加（支持 DeepSeek / OpenAI / Gemini / Claude）。',
          );
        }
        stream = service.generateWithCustomAiStream(
          profile: profile,
          doc: workingDoc,
          context: assembled,
          config: config,
          guidance: workingDoc.adventureMode ? '' : cleanGuidance,
        );
      } else {
        final before = service.generationRequests;
        final refresh = captureTextUsageRefresh();
        stream = service.continueNativeStory(
          token: _novelAiToken,
          doc: source,
          context: assembled,
          config: config,
          alreadyResuming: resumeXialong,
          beginResume: () {
            sawResponse = true;
            if (stale()) return false;
            _resumingStory = true;
            notifyListeners();
            return !stale();
          },
        );
        // A stopped or interrupted stream can consume quota without prose.
        refreshUsage = () {
          if (sawResponse || service.generationRequests > before) refresh();
        };
      }

      var buffer = workingDoc.content;
      final baseLen = workingDoc.content.length;
      var receivedAny = false;
      var leading = '';
      String prose(String chunk) {
        if (receivedAny) return chunk;
        leading += chunk;
        if (leading.trim().isEmpty) return '';
        final value = leading;
        leading = '';
        return value;
      }

      var lastEmitMs = 0;
      final sanitizer = StoryStreamSanitizer(existingStory: workingDoc.content);

      await for (final rawChunk in runner?.filter(stream) ?? stream) {
        sawResponse = true;
        if (_cancelStoryRequested) break;
        if (rawChunk.isEmpty) continue;
        if (_resumingStory && rawChunk.trim().isNotEmpty) {
          _resumingStory = false;
        }
        final clean = prose(sanitizer.addChunk(rawChunk));
        if (clean.isEmpty) continue;
        receivedAny = true;
        buffer = _appendStoryChunk(buffer, clean);
        // Keep the last successful draft visible and persisted until a
        // replacement has finished, including any automatically split chapters.
        if (retry != null) {
          if (stale()) return;
          continue;
        }
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 45) {
          lastEmitMs = nowMs;
          if (!_applyStreamingStoryBuffer(
            workingDoc.id,
            chapterId,
            appliedContent,
            buffer,
          )) {
            return;
          }
          appliedContent = buffer;
        }
      }
      if (!_cancelStoryRequested) {
        final tail = prose(sanitizer.finish());
        if (tail.isNotEmpty) {
          receivedAny = true;
          buffer = _appendStoryChunk(buffer, tail);
        }
      }
      if (receivedAny) {
        if (retry != null) {
          if (stale()) return;
          final replacement = editStoryText(
            activeStory.copyWith(book: _restoreBook(retry)),
            chapterId,
            buffer,
          );
          _storyProgress[current.id] = storyProgress.select(chapterId);
          updateActiveStory(replacement, bumpContentVersion: true);
        } else if (!_applyStreamingStoryBuffer(
          workingDoc.id,
          chapterId,
          appliedContent,
          buffer,
        )) {
          return;
        }
        if (original != null &&
            config.splitGeneratedHeadings &&
            !_cancelStoryRequested &&
            activeChapterId == chapterId &&
            activeStory.id == workingDoc.id &&
            activeStoryText == buffer) {
          final doc = activeStory;
          final split = doc.book.splitContinuation(
            original,
            baseLen,
            _nextEdit(doc.updatedAtMs),
          );
          if (!identical(split, doc.book)) {
            final i = doc.book.chapters.indexWhere((c) => c.id == chapterId);
            final added = split.chapters.length - doc.book.chapters.length;
            _storyProgress[doc.id] = storyProgress.select(
              split.chapters[i + added].id,
            );
            // All existing anchors belong to the pre-generation chapters.
            // In particular an end-of-chapter image stays with its chapter.
            updateActiveStory(
              doc.copyWith(
                book: split,
                illustrations: List.of(doc.illustrations),
              ),
              bumpContentVersion: true,
            );
          }
        }
        final addedChars = (buffer.length - baseLen).clamp(0, 100000);
        if (addedChars > 0) {
          if (activeStory.id == workingDoc.id &&
              identical(_storyUndoStack.lastOrNull?.book, before)) {
            _lastStoryContinuationPrevContent = before;
            _lastStoryContinuationChapterId = chapterId;
          }
          final modelLabel = custom
              ? (profile?.model ?? 'custom-ai')
              : config.model.id;
          _storyEvents = [
            StoryUsageEvent(
              id: _uuid.v4(),
              timestampMs: DateTime.now().millisecondsSinceEpoch,
              storyId: workingDoc.id,
              charsAdded: addedChars,
              modelId: modelLabel,
            ),
            ..._storyEvents,
          ];
        }
      } else if (!stale()) {
        final label = custom ? 'AI' : config.model.enLabel;
        if (retry == null &&
            !custom &&
            config.model == NaiTextModel.xialong &&
            runner == null &&
            !stale()) {
          _stoppedStory = (
            storyId: current.id,
            chapterId: chapterId,
            text: workingDoc.content,
          );
        }
        _storyError = sanitizer.removedEcho
            ? strings.t(
                '$label 只重复了上文末句。请补一句剧情引导后重试。',
                '$label only repeated the ending. Add plot guidance and try again.',
              )
            : sanitizer.sawThinking
            ? strings.t(
                '$label 只返回了构思，未生成正文。请补充剧情引导或增加续写篇幅。',
                '$label only returned planning text. Add guidance or increase continuation length.',
              )
            : runner != null
            ? strings.t(
                '写作脚本处理后没有新正文，请检查响应脚本。',
                'No prose remained after running your scripts. Check the response hooks.',
              )
            : strings.t(
                '$label 没有返回可追加的正文，请补充剧情引导后重试。',
                '$label returned no new prose. Add guidance and try again.',
              );
      }
      await runner?.finish(_cancelStoryRequested);
    } on NovelAiTextException catch (e) {
      if (e.stoppedBeforeText || e.statusCode != null) sawResponse = true;
      if (stale()) return;
      _storyError = e.message;
      _storyNeedsSubscriptionHint = e.needsSubscription;
      if (retry != null && e.stoppedBeforeText) {
        _storyError = strings.t(
          '重写没有返回新正文，已保留原文。可以再点「重写上段」。',
          'No replacement was returned. Your previous text is intact. You can try Retry again.',
        );
      } else if (e.stoppedBeforeText &&
          !custom &&
          config.model == NaiTextModel.xialong) {
        _stoppedStory = (
          storyId: current.id,
          chapterId: chapterId,
          text: workingDoc.content,
        );
        _storyError = _resumingStory
            ? strings.t(
                'Xialong 自动接续一次后仍未输出正文。可以补充剧情引导再点「接着写」。',
                'Xialong still returned no prose after one automatic retry. Add guidance and tap Resume.',
              )
            : strings.t(
                'Xialong 未输出正文。可以补充剧情引导再点「接着写」。',
                'Xialong returned no prose. Add guidance and tap Resume.',
              );
      }
    } catch (e) {
      if (stale()) return;
      _storyError = _sanitizeErrorMessage(e);
    } finally {
      if (ownedStoryClient != null) {
        if (identical(_activeStoryHttpClient, ownedStoryClient)) {
          _activeStoryHttpClient = null;
        }
        ownedStoryClient.close();
      }
      refreshUsage?.call();
      await runner?.dispose();
      _isGeneratingStory = false;
      _stopPreparing = null;
      _compressingStory = false;
      _resumingStory = false;
      _cancelStoryRequested = false;
      // An empty response must not consume the next Undo action.
      if (!_disposed &&
          activeStory.id == current.id &&
          _storyUndoStack.isNotEmpty &&
          !identical(_storyUndoStack.last, undoBefore) &&
          identical(_storyUndoStack.last.book, activeStory.book)) {
        _storyUndoStack.removeLast();
      }
      _notifyIfAlive();
      _persistDebounceTimer?.cancel();
      _persistDebounceTimer = null;
      unawaited(_persist());
    }
  }

  bool _applyStreamingStoryBuffer(
    String id,
    String chapterId,
    String previous,
    String content,
  ) {
    final idx = _stories.indexWhere((s) => s.id == id);
    // A late chunk must not recreate a deleted story or overwrite a newer edit.
    if (_disposed || idx < 0) return false;
    final current = _stories[idx];
    if ((chapterId.isEmpty
            ? current.content
            : current.book.editorText(chapterId)) !=
        previous) {
      if (activeStory.id == id) {
        _storyError = strings.zh
            ? '正文已修改，已停止本次续写。'
            : 'The text changed. Generation stopped to preserve your edits.';
      }
      return false;
    }
    if (content == previous) return true;
    _stories = List<StoryDocument>.of(_stories)
      ..[idx] = editStoryText(
        current,
        chapterId,
        content,
      ).copyWith(updatedAtMs: _nextEdit(current.updatedAtMs));
    if (activeStory.id == id) _storyContentVersion++;
    notifyListeners();
    return true;
  }

  static String _appendStoryChunk(String existing, String addition) {
    if (existing.isEmpty) return addition.trimLeft();
    if (existing.endsWith('\n') || addition.startsWith('\n')) {
      return '$existing$addition';
    }
    return '$existing$addition';
  }

  /// Sends a story excerpt to Image Studio's AI Prompt Converter so the user
  /// can illustrate any scene from their story in one click, while keeping a
  /// live link back to the story so generated images can attach directly.
  void sendStoryExcerptToImageStudio(
    String excerpt, {
    LorebookEntry? portrait,
    String? chapterId,
    int? offset,
    bool setAsCover = false,
  }) {
    final trimmed = excerpt.trim();
    if (trimmed.isEmpty) return;
    final cur = activeStory;
    _pendingStoryIllustration = ActiveStoryIllustrationTask(
      storyId: cur.id,
      storyTitle: cur.title,
      excerpt: trimmed,
      loreEntryId: portrait?.id ?? '',
      loreName: portrait?.name ?? '',
      chapterId: chapterId ?? activeChapterId,
      offset: offset,
      setAsCover: setAsCover,
    );
    _pendingAiSourceText = trimmed;
    _destination = AppDestination.studio;
    _studioMode = StudioWorkspaceMode.image;
    _showLibraryPane = true;
    _libraryTabIndex = 1; // AI Converter tab
    notifyListeners();
  }

  void sendLorebookEntryToImageStudio(LorebookEntry entry) {
    final current = activeStory.lorebook
        .where((e) => e.id == entry.id && e.id.isNotEmpty)
        .firstOrNull;
    if (current == null) return;
    final desc = '${current.name}：${current.content}'.trim();
    sendStoryExcerptToImageStudio(
      strings.t(
        '角色设定立绘，单人全身，简洁背景。保留设定中的外貌与服饰特征。\n$desc',
        'Full-body solo character portrait, simple background. Follow the appearance and costume in this character brief.\n$desc',
      ),
      portrait: current,
    );
  }

  void clearPendingStoryIllustration() {
    if (_pendingStoryIllustration == null) return;
    _pendingStoryIllustration = null;
    notifyListeners();
  }

  void returnToStoryStudio({String? storyId}) {
    if (storyId != null && _stories.any((s) => s.id == storyId)) {
      selectStory(storyId);
    }
    _destination = AppDestination.studio;
    _studioMode = StudioWorkspaceMode.story;
    notifyListeners();
  }

  /// Images from the picker, OS drag and clipboard follow one import path.
  /// The book keeps a private original and never depends on the picker path.
  Future<bool> insertStoryImages({
    required StoryDocument target,
    required String chapterId,
    required int offset,
    required List<Uint8List> images,
  }) async {
    if (images.isEmpty || images.length > 16) throw const FormatException();
    final chapter = target.book.chapter(chapterId);
    final selected = activeChapterId;
    bool current() =>
        !_disposed &&
        !_isGeneratingStory &&
        activeChapterId == selected &&
        activeStory.id == target.id &&
        identical(activeStory.book.chapters, target.book.chapters);
    if (chapter == null || !current()) return false;
    var total = 0;
    for (final bytes in images) {
      total += bytes.length;
      if (total > StoryBookFiles.maxEpubBytes) throw const FormatException();
      BookPicture.validate(bytes);
    }
    final assets = <StoryAsset>[];
    for (final bytes in images) {
      assets.add(await _storyAssets.save(bytes));
    }
    if (!current()) return false;
    flushStoryEdits?.call();
    if (!current()) return false;
    final story = activeStory;
    final stamp = _nextEdit(story.updatedAtMs);
    final inserted = [
      for (final (index, asset) in assets.indexed)
        StoryIllustration(
          id: _uuid.v4(),
          chapterId: chapterId,
          offset: offset.clamp(-1, chapter.text.length),
          imagePath: asset.path,
          assetHash: asset.hash,
          createdAtMs: stamp - index,
          updatedAtMs: stamp,
        ),
    ];
    _pushStoryUndo(
      story.book,
      appended: inserted.map((e) => e.id).toSet(),
      artOnly: true,
    );
    updateActiveStory(
      story.copyWith(
        illustrations: [...inserted, ...story.illustrations],
        updatedAtMs: stamp,
      ),
      immediatePersist: true,
    );
    return true;
  }

  /// Attaches a local or cloud image to a Story as a scene illustration (and
  /// optionally as its cover), and optionally tags it under the "故事插图"
  /// gallery collection so Story & Gallery stay seamlessly connected.
  StoryIllustration? attachImageToStory({
    required String storyId,
    String imagePath = '',
    String cloudFileId = '',
    String caption = '',
    String excerpt = '',
    String? chapterId,
    int? offset,
    bool setAsCover = false,
    bool alsoAddToStoryCollection = true,
  }) {
    final idx = _stories.indexWhere((s) => s.id == storyId);
    if (idx < 0) return null;
    if (imagePath.trim().isEmpty && cloudFileId.trim().isEmpty) return null;
    if (imagePath.trim().isNotEmpty &&
        _deletingGalleryPaths.contains(p.canonicalize(imagePath.trim()))) {
      return null;
    }

    final story = _stories[idx];
    final now = _nextEdit(max(story.updatedAtMs, story.coverUpdatedAtMs));
    final chapter =
        story.book.chapter(
          chapterId ?? _storyProgress[storyId]?.chapterId ?? '',
        ) ??
        story.book.chapters.last;
    final ill = StoryIllustration(
      chapterId: chapter.id,
      offset: (offset ?? -1).clamp(-1, chapter.text.length),
      updatedAtMs: now,
      id: _uuid.v4(),
      imagePath: imagePath.trim(),
      cloudFileId: cloudFileId.trim(),
      caption: caption.trim().isNotEmpty ? caption.trim() : story.title,
      excerpt: excerpt.trim(),
      createdAtMs: now,
    );
    final nextList = [ill, ...story.illustrations];
    final replaceCover = setAsCover || story.coverIllustration == null;
    final list = List<StoryDocument>.from(_stories);
    list[idx] = story.copyWith(
      illustrations: nextList,
      coverImagePath: replaceCover ? ill.imagePath : null,
      coverIllustrationId: replaceCover ? ill.id : null,
      updatedAtMs: now,
    );
    _stories = list;

    if (alsoAddToStoryCollection) {
      final colName = strings.zh ? '故事插图' : 'Story Illustrations';
      var existingCol = _galleryCollections
          .where((c) => c.name == colName || c.name == '故事插图')
          .firstOrNull;
      existingCol ??= upsertGalleryCollection(
        GalleryCollection(
          id: '',
          name: colName,
          colorIndex: 5,
          iconKey: 'book',
        ),
      );
      final key = imagePath.trim().isNotEmpty
          ? galleryKeyForLocalPath(imagePath.trim())
          : galleryKeyForCloudId(cloudFileId.trim());
      assignImagesToCollection([key], existingCol.id);
    }

    notifyListeners();
    unawaited(_persist());
    return ill;
  }

  void removeStoryIllustration(String storyId, String illustrationId) {
    final idx = _stories.indexWhere((s) => s.id == storyId);
    if (idx < 0) return;
    final story = _stories[idx];
    final removed = story.illustrations
        .where((i) => i.id == illustrationId)
        .firstOrNull;
    final remaining = story.illustrations
        .where((i) => i.id != illustrationId)
        .toList();
    if (removed == null) return;
    final now = _nextEdit(
      max(story.updatedAtMs, max(removed.updatedAtMs, story.coverUpdatedAtMs)),
    );
    final cover = story.isCover(removed)
        ? remaining.where((i) => !i.isPortrait).firstOrNull
        : story.coverIllustration;
    _replaceStoryArt(
      idx,
      story.copyWith(
        illustrations: remaining,
        deletedIllustrations: {
          ...story.deletedIllustrations,
          illustrationId: now,
        },
        coverImagePath: cover?.imagePath ?? '',
        coverIllustrationId: cover?.id ?? '',
        updatedAtMs: now,
      ),
    );
  }

  void _replaceStoryArt(int index, StoryDocument doc) {
    _stories = List.of(_stories)..[index] = doc;
    notifyListeners();
    unawaited(_persist());
  }

  void setStoryCoverIllustration(String storyId, String illustrationId) {
    final idx = _stories.indexWhere((s) => s.id == storyId);
    if (idx < 0) return;
    final story = _stories[idx];
    final image = story.illustrations
        .where((i) => i.id == illustrationId)
        .firstOrNull;
    if (image?.isPortrait == true ||
        image == null && illustrationId.isNotEmpty ||
        story.coverIllustrationId == illustrationId) {
      return;
    }
    _replaceStoryArt(
      idx,
      story.copyWith(
        coverImagePath: image?.imagePath ?? '',
        coverIllustrationId: illustrationId,
        updatedAtMs: _nextEdit(max(story.updatedAtMs, story.coverUpdatedAtMs)),
      ),
    );
  }

  void setStoryCoverImage(String storyId, String imagePath) {
    final path = imagePath.trim();
    final story = _stories.where((s) => s.id == storyId).firstOrNull;
    if (story == null) return;
    final image = story.illustrations
        .where((i) => !i.isPortrait && i.imagePath == path)
        .firstOrNull;
    if (path.isEmpty || image != null) {
      setStoryCoverIllustration(storyId, path.isEmpty ? '' : image!.id);
    } else {
      attachImageToStory(
        storyId: storyId,
        imagePath: path,
        setAsCover: true,
        alsoAddToStoryCollection: false,
      );
    }
  }

  /// Imports a Snippet (including any default outfit/accessory branches) from
  /// the Snippet Library directly into the active story's Lorebook.
  LorebookEntry importSnippetToStoryLorebook(Snippet snippet) {
    final tree = snippetTree;
    final groups = tree.groupsByParent[snippet.id] ?? const [];
    final children = tree.childrenByParent[snippet.id] ?? const [];
    final byId = {for (final ch in children) ch.id: ch};
    final defaults = groups.isNotEmpty
        ? SnippetTreeHelper.defaultBranchSelection(snippet, groups)
        : const <String>[];
    final parts = <String>[
      snippet.content.trim(),
      for (final id in defaults)
        if ((byId[id]?.content.trim() ?? '').isNotEmpty)
          '${byId[id]!.name}: ${byId[id]!.content.trim()}',
    ].where((e) => e.isNotEmpty).toList();
    final keyCandidates = <String>{
      snippet.name.trim(),
      ...snippet.name
          .split(RegExp(r'[·・\s/()（）-]+'))
          .map((e) => e.trim())
          .where((e) => e.length >= 2),
    }.toList();
    final entry = LorebookEntry(
      id: _uuid.v4(),
      name: snippet.name.trim(),
      keys: keyCandidates,
      content:
          '${snippet.name.trim()}（来自词库·${snippet.category}）：${parts.join('; ')}',
    );
    upsertLorebookEntry(entry);
    return entry;
  }

  /// Saves a Story Lorebook entry into the Snippet Library so character/world
  /// definitions can be reused during Image Studio generation.
  Snippet saveLorebookEntryToSnippets(
    LorebookEntry entry, {
    SnippetTarget target = SnippetTarget.character,
  }) {
    final catName =
        _fixedCharacterCategoryName ??
        (strings.zh ? SnippetCategory.fixedCharacterName : 'Characters');
    if (!categories.any((c) => c.name == catName)) {
      addCategory(SnippetCategory(name: catName, target: target));
    }
    final snippet = Snippet(
      id: _uuid.v4(),
      name: entry.name.trim().isEmpty ? 'Lore' : entry.name.trim(),
      category: catName,
      subgroup: activeStory.title.trim().isEmpty
          ? null
          : activeStory.title.trim(),
      target: target,
      content: entry.content.trim(),
    );
    upsertSnippet(snippet);
    return snippet;
  }

  void updateProxyConfig(NetworkProxyConfig next) {
    _proxy = next;
    NetworkProxyManager.applyConfig(next);
    _sharedHttpClient.recycle();
    if (next.mode == ProxyMode.system) {
      unawaited(refreshSystemProxy());
    }
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  Future<void> refreshSystemProxy() async {
    await NetworkProxyManager.refreshSystemProxy();
    _notifyIfAlive();
  }

  void setCustomEstimateCost(int cost) {
    _customEstimateCost = cost.clamp(1, 500);
    notifyListeners();
    unawaited(_persist());
  }

  // ---- Studio & Prompt Blocks ----

  void _captureUndo(String label) {
    _undoSnapshot = StudioSnapshot(
      preset: _activePreset,
      config: _config,
      blocks: List<PromptBlock>.from(_promptBlocks),
      activeCharacterIndex: activeCharacterIndex,
      characterBlocks: _characterPromptBlocks
          .map((list) => List<PromptBlock>.from(list))
          .toList(),
      label: label,
    );
  }

  void undoStudioChange() {
    final snap = _undoSnapshot;
    if (snap == null) return;
    _activePreset = snap.preset;
    _config = snap.config;
    _activeCharacterIndex = snap.activeCharacterIndex;
    _promptBlocks = List<PromptBlock>.from(snap.blocks);
    _characterPromptBlocks = snap.characterBlocks
        .map((list) => List<PromptBlock>.from(list))
        .toList();
    _ensureCharacterBlocksAligned();
    _undoSnapshot = null;
    notifyListeners();
  }

  bool hasClearablePrompt(PromptClearTarget target) => switch (target) {
    PromptClearTarget.positive =>
      _config.prompt.isNotEmpty || _promptBlocks.isNotEmpty,
    PromptClearTarget.negative =>
      !_config.isV5Medium && _config.negativePrompt.isNotEmpty,
    PromptClearTarget.characters => _config.characters.isNotEmpty,
  };

  void clearStudioPrompts(Set<PromptClearTarget> targets) {
    if (!targets.any(hasClearablePrompt)) return;
    _captureUndo(strings.t('清空提示词', 'Clear prompts'));
    final positive = targets.contains(PromptClearTarget.positive);
    final characters = targets.contains(PromptClearTarget.characters);
    // Muted and empty blocks have no compiled text, but still belong to the draft.
    if (positive) _promptBlocks = [];
    if (characters) _activeCharacterIndex = 0;
    if (!setEquals(_localPreferences.promptClearTargets, targets)) {
      _localPreferences = _localPreferences.copyWith(
        promptClearTargets: targets,
      );
      unawaited(_persist());
    }
    updateConfig(
      _config.copyWith(
        prompt: positive ? '' : null,
        negativePrompt: targets.contains(PromptClearTarget.negative)
            ? ''
            : null,
        characters: characters ? const [] : null,
      ),
    );
  }

  void setGenerationDefaults(GenerationConfig config, {bool debounce = false}) {
    _generationDefaults = GenerationDefaults.fromConfig(
      config,
      updatedAt: _nextEdit(_generationDefaults.updatedAt),
    );
    notifyListeners();
    if (debounce) {
      _schedulePersist();
    } else {
      unawaited(_persist());
    }
  }

  void resetGenerationDefaults() =>
      setGenerationDefaults(const GenerationConfig());

  void applyGenerationDefaults() {
    _captureUndo(strings.zh ? '应用生图启动默认项' : 'Apply generation defaults');
    updateConfig(_generationDefaults.applyTo(_config));
  }

  void updateConfig(GenerationConfig next, {bool syncBlocksFromRaw = false}) {
    // Keep the complete draft when switching models. A lower model limit
    // must not cut off roles, and Medium only suspends negative prompting.
    if (_config.isV5Medium &&
        next.isV5Medium &&
        (next.negativePrompt != _config.negativePrompt ||
            next.ucPreset != _config.ucPreset)) {
      next = next.copyWith(
        negativePrompt: _config.negativePrompt,
        ucPreset: _config.ucPreset,
      );
    }
    final rolesChanged = !identical(next.characters, _config.characters);
    _config = next;
    if (rolesChanged) _rebuildCharacterBlocksFromConfig();
    if (syncBlocksFromRaw) {
      _syncRawToSingleBlockIfNeeded(next.prompt);
    }
    notifyListeners();
  }

  void setUseBlocksMode(bool useBlocks) {
    if (_useBlocksMode == useBlocks) return;
    if (useBlocks) {
      _syncRawToSingleBlockIfNeeded(_config.prompt);
      _ensureCharacterBlocksAligned();
      for (var i = 0; i < _config.characters.length; i++) {
        _syncRawToSingleCharacterBlockIfNeeded(i, _config.characters[i].prompt);
      }
    } else {
      final compiled = PromptTools.compileBlocks(_promptBlocks);
      if (compiled.isNotEmpty) {
        _config = _config.copyWith(prompt: compiled);
      }
      _ensureCharacterBlocksAligned();
      final nextRoles = List<CharacterPrompt>.from(_config.characters);
      for (var i = 0; i < nextRoles.length; i++) {
        final cCompiled = PromptTools.compileBlocks(_characterPromptBlocks[i]);
        if (cCompiled.isNotEmpty) {
          nextRoles[i] = nextRoles[i].copyWith(prompt: cCompiled);
        }
      }
      _config = _config.copyWith(characters: nextRoles);
    }
    _useBlocksMode = useBlocks;
    notifyListeners();
  }

  void _ensureCharacterBlocksAligned() {
    final targetLen = _config.characters.length;
    while (_characterPromptBlocks.length < targetLen) {
      final idx = _characterPromptBlocks.length;
      final raw = PromptTools.normalizePromptLines(
        _config.characters[idx].prompt,
      );
      _characterPromptBlocks.add(
        raw.isEmpty
            ? []
            : [
                PromptBlock(
                  id: _uuid.v4(),
                  title: '角色描述',
                  content: raw,
                  colorIndex: idx % 6,
                ),
              ],
      );
    }
    if (_characterPromptBlocks.length > targetLen) {
      _characterPromptBlocks = _characterPromptBlocks.sublist(0, targetLen);
    }
  }

  void _rebuildCharacterBlocksFromConfig() {
    _characterPromptBlocks = _config.characters.asMap().entries.map((e) {
      final raw = PromptTools.normalizePromptLines(e.value.prompt);
      if (raw.isEmpty) return <PromptBlock>[];
      return [
        PromptBlock(
          id: _uuid.v4(),
          title: e.value.name.trim().isNotEmpty ? e.value.name.trim() : '角色描述',
          content: raw,
          colorIndex: e.key % 6,
        ),
      ];
    }).toList();
  }

  void _syncRawToSingleCharacterBlockIfNeeded(int index, String rawPrompt) {
    _ensureCharacterBlocksAligned();
    if (index < 0 || index >= _characterPromptBlocks.length) return;
    final blocks = _characterPromptBlocks[index];
    final compiled = PromptTools.compileBlocks(blocks);
    final clean = PromptTools.normalizePromptLines(rawPrompt);
    if (PromptTools.normalizePromptLines(compiled) == clean) return;
    _characterPromptBlocks[index] = _editedCharacterBlocks(
      index,
      blocks,
      clean,
    );
  }

  void _syncCharacterBlocksToConfig(int index) {
    _ensureCharacterBlocksAligned();
    if (index < 0 || index >= _config.characters.length) return;
    final list = List<CharacterPrompt>.from(_config.characters);
    list[index] = list[index].copyWith(
      prompt: PromptTools.compileBlocks(_characterPromptBlocks[index]),
    );
    _config = _config.copyWith(characters: list);
  }

  void addCharacterPromptBlock(
    int charIndex, {
    String title = '新词块',
    String content = '',
    double weight = 1.0,
    String? sourceSnippetId,
  }) {
    _ensureCharacterBlocksAligned();
    if (charIndex < 0 || charIndex >= _characterPromptBlocks.length) return;
    final current = _characterPromptBlocks[charIndex];
    _characterPromptBlocks[charIndex] = [
      ...current,
      PromptBlock(
        id: _uuid.v4(),
        title: title,
        content: content,
        weight: weight,
        colorIndex: (charIndex + current.length) % 6,
        sourceSnippetId: sourceSnippetId,
      ),
    ];
    _syncCharacterBlocksToConfig(charIndex);
    notifyListeners();
  }

  void updateCharacterPromptBlock(
    int charIndex,
    String blockId,
    PromptBlock updated,
  ) {
    _ensureCharacterBlocksAligned();
    if (charIndex < 0 || charIndex >= _characterPromptBlocks.length) return;
    _characterPromptBlocks[charIndex] = _characterPromptBlocks[charIndex]
        .map((b) => b.id == blockId ? updated : b)
        .toList();
    _syncCharacterBlocksToConfig(charIndex);
    notifyListeners();
  }

  void removeCharacterPromptBlock(int charIndex, String blockId) {
    _ensureCharacterBlocksAligned();
    if (charIndex < 0 || charIndex >= _characterPromptBlocks.length) return;
    if (!_characterPromptBlocks[charIndex].any((b) => b.id == blockId)) return;
    _captureUndo(strings.t('移除角色积木块', 'Remove character block'));
    _characterPromptBlocks[charIndex] = _characterPromptBlocks[charIndex]
        .where((b) => b.id != blockId)
        .toList();
    _syncCharacterBlocksToConfig(charIndex);
    notifyListeners();
  }

  void reorderCharacterPromptBlock(int charIndex, int oldIndex, int newIndex) {
    _ensureCharacterBlocksAligned();
    if (charIndex < 0 || charIndex >= _characterPromptBlocks.length) return;
    final list = List<PromptBlock>.from(_characterPromptBlocks[charIndex]);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex < 0 || newIndex >= list.length) return;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _characterPromptBlocks[charIndex] = list;
    _syncCharacterBlocksToConfig(charIndex);
    notifyListeners();
  }

  void _syncRawToSingleBlockIfNeeded(String rawPrompt) {
    final compiled = PromptTools.compileBlocks(_promptBlocks);
    if (PromptTools.normalizePromptLines(compiled) ==
        PromptTools.normalizePromptLines(rawPrompt)) {
      return;
    }
    final clean = PromptTools.normalizePromptLines(rawPrompt);
    if (clean.isEmpty) {
      _promptBlocks = [];
      return;
    }
    _promptBlocks = [
      PromptBlock(id: _uuid.v4(), title: '自定义', content: clean, colorIndex: 0),
    ];
  }

  void _syncBlocksToConfig() {
    _config = _config.copyWith(
      prompt: PromptTools.compileBlocks(_promptBlocks),
    );
  }

  void addPromptBlock({
    String title = '新词块',
    String content = '',
    double weight = 1.0,
    String? sourceSnippetId,
  }) {
    _promptBlocks = [
      ..._promptBlocks,
      PromptBlock(
        id: _uuid.v4(),
        title: title,
        content: content,
        weight: weight,
        colorIndex: _promptBlocks.length % 6,
        sourceSnippetId: sourceSnippetId,
      ),
    ];
    _syncBlocksToConfig();
    notifyListeners();
  }

  void updatePromptBlock(String id, PromptBlock updated) {
    _promptBlocks = _promptBlocks.map((b) => b.id == id ? updated : b).toList();
    _syncBlocksToConfig();
    notifyListeners();
  }

  void removePromptBlock(String id) {
    if (!_promptBlocks.any((b) => b.id == id)) return;
    _captureUndo(strings.t('移除积木块', 'Remove block'));
    _promptBlocks = _promptBlocks.where((b) => b.id != id).toList();
    _syncBlocksToConfig();
    notifyListeners();
  }

  void reorderPromptBlock(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _promptBlocks.length) return;
    if (newIndex < 0 || newIndex >= _promptBlocks.length) return;
    final list = List<PromptBlock>.from(_promptBlocks);
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    _promptBlocks = list;
    _syncBlocksToConfig();
    notifyListeners();
  }

  String get mediumNegativeNotice => strings.t(
    'V5 Medium 已停用负面词和负面预设。切回 High 可恢复使用。',
    'V5 Medium pauses negative prompts and presets. Switch to High to use them again.',
  );

  String get characterLimitNotice {
    final model = _config.model;
    if (!model.isV4Family) {
      return strings.t(
        '独立角色需要 V4 或更高版本。请切换模型或移除角色。',
        'Character prompts require V4 or later. Switch models or remove the roles.',
      );
    }
    return strings.t(
      '${model.shortLabel} 最多支持 ${model.maxCharacters} 个角色。请减少角色或切换模型。',
      '${model.shortLabel} supports up to ${model.maxCharacters} characters. Remove roles or switch models.',
    );
  }

  void _appendCharacter(
    List<CharacterPrompt> existing, {
    AiRoleResult? aiRole,
  }) {
    final nextIndex = existing.length;
    // If adding Role #2 while Role #1 is still at center (50, 50), gently shift
    // Role #1 to (30, 50) so Role #1 and Role #2 sit cleanly side by side.
    if (nextIndex == 1 &&
        existing.first.x == 50.0 &&
        existing.first.y == 50.0) {
      existing[0] = existing[0].copyWith(x: 30.0, y: 50.0);
    }
    final pos = CharacterStage2D.defaultPositionFor(
      nextIndex,
      existing: existing,
    );
    existing.add(
      CharacterPrompt(
        name:
            aiRole?.name ??
            strings.t('角色 #${nextIndex + 1}', 'Role #${nextIndex + 1}'),
        prompt: aiRole?.prompt ?? '',
        negative: aiRole?.negative ?? '',
        x: pos.x,
        y: pos.y,
      ),
    );
  }

  void addCharacter() {
    if (_config.characters.length >= _config.model.maxCharacters) return;
    final existing = List<CharacterPrompt>.from(_config.characters);
    _appendCharacter(existing);
    _config = _config.copyWith(characters: existing);
    _characterPromptBlocks = [..._characterPromptBlocks, []];
    _activeCharacterIndex = _config.characters.length - 1;
    notifyListeners();
  }

  void updateCharacter(
    int index,
    CharacterPrompt updated, {
    bool syncBlocksFromRaw = false,
  }) {
    if (index < 0 || index >= _config.characters.length) return;
    final list = List<CharacterPrompt>.from(_config.characters);
    list[index] = _config.isV5Medium
        ? updated.copyWith(negative: list[index].negative)
        : updated;
    _config = _config.copyWith(characters: list);
    if (syncBlocksFromRaw) {
      _syncRawToSingleCharacterBlockIfNeeded(index, updated.prompt);
    }
    notifyListeners();
  }

  void removeCharacter(int index) {
    if (index < 0 || index >= _config.characters.length) return;
    final list = List<CharacterPrompt>.from(_config.characters)
      ..removeAt(index);
    _config = _config.copyWith(characters: list);
    if (index < _characterPromptBlocks.length) {
      _characterPromptBlocks = List<List<PromptBlock>>.from(
        _characterPromptBlocks,
      )..removeAt(index);
    }
    _ensureCharacterBlocksAligned();
    if (_config.characters.isEmpty) {
      _activeCharacterIndex = 0;
    } else if (_activeCharacterIndex >= _config.characters.length) {
      _activeCharacterIndex = _config.characters.length - 1;
    }
    notifyListeners();
  }

  void selectSessionResult(int index) {
    if (index < 0 || index >= _sessionResults.length) return;
    _selectedResultIndex = index;
    notifyListeners();
  }

  int _batchProgressCurrent = 0;
  int _batchProgressTotal = 0;
  bool _cancelBatchRequested = false;

  int get batchProgressCurrent => _batchProgressCurrent;
  int get batchProgressTotal => _batchProgressTotal;
  bool get isClientQueueBatchRunning =>
      _isGenerating && _batchProgressTotal > 1;

  void cancelBatchGeneration() {
    if (_isGenerating && _batchProgressTotal > 1) {
      _cancelBatchRequested = true;
      notifyListeners();
    }
  }

  // ---- Image Generation & Auto-Save ----

  Future<List<GeneratedImageResult>> generateImages() => _runImageBatch();

  Future<List<GeneratedImageResult>> runImageTool(ImageEditRequest request) =>
      _runImageBatch(edit: request);

  Future<List<GeneratedImageResult>> _runImageBatch({
    ImageEditRequest? edit,
  }) async {
    if (_isGenerating) return const [];
    if (edit == null && _useBlocksMode) {
      _syncBlocksToConfig();
    }

    final snapshotConfig = edit?.effective ?? _config;
    final batchPreset = _activePreset;
    final uploadTarget = _drive.isConnected && _drive.uploadImages
        ? _uploadOwner
        : null;
    final images = edit?.inputs ?? _studioImages;
    final service = _imageService;
    final token = _novelAiToken;
    final beforeRequests = service.generationRequests;
    final session = _accountSession;
    final endpoint = _imageBaseUrl;
    bool currentSession() =>
        !_disposed && session == _accountSession && endpoint == _imageBaseUrl;
    final beforeEncodings = vibeCache.newEncodings;
    final usageAtStart = subscriptionStale ? null : _subscription?.usage;
    final isOpus =
        _subscription?.tier == SubscriptionTier.opus &&
        (_subscription?.active ?? false);
    final useClientQueue =
        edit == null &&
        images.active.isEmpty &&
        snapshotConfig.usesClientQueueBatch(isOpus: isOpus);

    _isGenerating = true;
    _generationError = null;
    _cancelBatchRequested = false;
    _batchProgressCurrent = 0;
    _batchProgressTotal = useClientQueue ? snapshotConfig.nSamples : 0;
    notifyListeners();

    final batchId = _uuid.v4();
    final finalResults = <GeneratedImageResult>[];

    Future<GeneratedImageResult> archiveAndStore(
      GeneratedImageResult rawItem,
      int index,
    ) async {
      final archive = _archive;
      final copies = _GeneratedCopies(batchId, index, batchPreset);
      if (archive.autoSave) {
        try {
          await _saveGeneratedPng(rawItem, copies, archive);
        } catch (e) {
          _generationError = strings.zh
              ? '自动存图失败（图片仍保留在当前会话）：${_sanitizeErrorMessage(e)}'
              : 'Auto-save failed (image kept in session): ${_sanitizeErrorMessage(e)}';
          _notifyIfAlive();
        }
      }
      final item = rawItem.copyWith(savedPath: copies.path);
      _generatedCopies[item] = copies;
      // Rendering and local disk writes can both outlive an account switch.
      if (currentSession() &&
          uploadTarget != null &&
          _drive.isConnected &&
          _drive.uploadImages &&
          uploadTarget == _uploadOwner) {
        final relPath = ImageArchiveService.buildRelativePath(
          dirTemplate: batchPreset?.customDirTemplate ?? archive.dirTemplate,
          fileTemplate: batchPreset?.customFileTemplate ?? archive.fileTemplate,
          when: item.createdAt,
          presetName: copies.presetName,
          batchId: batchId,
          index: index,
          seed: item.seed,
        );
        copies.owner = uploadTarget;
        copies.upload = _uploadPngToDriveInBackground(relPath, item, copies);
      }
      return item;
    }

    try {
      final problem = edit == null
          ? images.problem(snapshotConfig, strings.zh)
          : edit.problem(strings.zh);
      if (problem != null) throw NovelAiApiException(problem);
      if (edit == null &&
          snapshotConfig.characters.length >
              snapshotConfig.model.maxCharacters) {
        throw NovelAiApiException(characterLimitNotice);
      }
      if (useClientQueue) {
        // Sequential client-side single-image requests so every image stays
        // Opus unlimited free (0 Anlas), showing each result live as it finishes!
        for (var i = 0; i < snapshotConfig.nSamples; i++) {
          if (_cancelBatchRequested || !currentSession()) break;
          _batchProgressCurrent = i + 1;
          _notifyIfAlive();

          final singleCfg = snapshotConfig.copyWith(
            nSamples: 1,
            seed: snapshotConfig.seed != null ? snapshotConfig.seed! + i : null,
            clearSeed: snapshotConfig.seed == null,
          );
          final oneList = await service.generate(
            token: token,
            config: singleCfg,
          );
          if (oneList.isEmpty || _disposed || !currentSession()) continue;
          final savedItem = await archiveAndStore(oneList.first, i);
          if (_disposed || !currentSession()) break;
          finalResults.add(savedItem);
          _sessionResults.insert(0, savedItem);
          _selectedResultIndex = 0;
          _trimSessionResults();
          _notifyIfAlive();
        }
      } else {
        final results = edit != null
            ? await service.editImage(
                token: token,
                request: edit,
                zh: strings.zh,
              )
            : await service.generate(
                token: token,
                config: snapshotConfig,
                images: images,
              );
        for (var i = 0; i < results.length; i++) {
          finalResults.add(await archiveAndStore(results[i], i));
        }
        if (!_disposed && currentSession()) {
          _sessionResults.insertAll(0, finalResults);
          _selectedResultIndex = 0;
          _trimSessionResults();
        }
      }

      if (finalResults.isNotEmpty && !_disposed && currentSession()) {
        final estimatedCost = edit != null
            ? edit.estimate(
                isOpus: isOpus,
                usage: usageAtStart,
                newEncodings: vibeCache.newEncodings - beforeEncodings,
              )
            : useClientQueue
            ? 0
            : NovelAiImageService.estimateAnlasCost(
                snapshotConfig,
                isOpus: isOpus,
                usage: usageAtStart,
                images: images,
                newEncodings: vibeCache.newEncodings - beforeEncodings,
              );
        _usageEvents = [
          UsageEvent(
            id: batchId,
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            count: finalResults.length,
            cost: estimatedCost,
            modelId: edit != null
                ? finalResults.first.modelId
                : snapshotConfig.resolvedApiModelId,
          ),
          ..._usageEvents,
        ];
        await _persist();
        if (_archive.autoSave) {
          unawaited(refreshGallery());
        }
      }
      if (!_disposed &&
          token == _novelAiToken &&
          !_cancelBatchRequested &&
          finalResults.isNotEmpty &&
          (finalResults.length > 1 || snapshotConfig.nSamples > 1) &&
          (_localPreferences.notifications || _localPreferences.sound)) {
        unawaited(
          WindowChrome.notifyGenerationComplete(
            zh: strings.zh,
            count: finalResults.length,
            notify: _localPreferences.notifications,
            sound: _localPreferences.sound,
          ),
        );
      }
      return finalResults;
    } catch (e) {
      if (finalResults.isNotEmpty) {
        _usageEvents = [
          UsageEvent(
            id: batchId,
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            count: finalResults.length,
            cost: useClientQueue ? 0 : null,
            modelId: edit != null
                ? finalResults.first.modelId
                : snapshotConfig.resolvedApiModelId,
          ),
          ..._usageEvents,
        ];
        unawaited(_persist());
        if (_archive.autoSave) {
          unawaited(refreshGallery());
        }
      }
      _generationError = e.toString();
      rethrow;
    } finally {
      if (currentSession() &&
          (service.generationRequests > beforeRequests ||
              finalResults.isNotEmpty ||
              vibeCache.newEncodings > beforeEncodings)) {
        refreshAccountUsage();
      }
      _isGenerating = false;
      _batchProgressCurrent = 0;
      _batchProgressTotal = 0;
      _cancelBatchRequested = false;
      if (!_disposed) notifyListeners();
    }
  }

  _UploadOwner get _uploadOwner => (
    root: _drive.rootFolderId,
    client: _drive.clientId,
    email: _drive.accountEmail.trim().toLowerCase(),
    grant: _drive.accountEmail.trim().isEmpty ? _anonymousGrant : null,
  );

  bool hasGeneratedCloudCopy(GeneratedImageResult image) {
    final copies = _generatedCopies[image];
    return copies?.owner != null &&
        !_removedCloudIds.contains(copies?.receipt?.id);
  }

  bool isGeneratedUploadUnconfirmed(GeneratedImageResult image) =>
      _generatedCopies[image]?.uploadUnconfirmed ?? false;

  int _resultIndex(_GeneratedCopies copies) => _sessionResults.indexWhere(
    (image) => identical(_generatedCopies[image], copies),
  );

  /// Saving an image can replace its immutable result while a preview is open.
  GeneratedImageResult currentGeneratedImage(GeneratedImageResult image) {
    final copies = _generatedCopies[image];
    final index = copies == null ? -1 : _resultIndex(copies);
    return index < 0 ? image : _sessionResults[index];
  }

  Future<String> _saveGeneratedPng(
    GeneratedImageResult image,
    _GeneratedCopies copies,
    ArchiveConfig archive,
  ) async {
    final path = await _archiveService.savePng(
      bytes: image.bytes,
      config: archive,
      when: image.createdAt,
      presetName: copies.presetName,
      overrideDirTemplate: copies.preset?.customDirTemplate,
      overrideFileTemplate: copies.preset?.customFileTemplate,
      batchId: copies.batch,
      index: copies.index,
      seed: image.seed,
    );
    copies.path = path;
    copies.localKey = _computeLocalKey(
      path,
      archive.saveRootDir.trim().isEmpty
          ? _resolvedSaveRootDir
          : archive.saveRootDir.trim(),
    );
    return path;
  }

  Future<String> ensureGeneratedImageSaved(GeneratedImageResult image) async {
    final copies = _generatedCopies[image];
    if (copies == null || _resultIndex(copies) < 0 || copies.deleting != null) {
      throw GoogleDriveException(
        strings.zh
            ? '图片已移除或正在删除。'
            : 'The image was removed or is being deleted.',
      );
    }
    return copies.saving ??= _saveSessionImage(image, copies).whenComplete(() {
      copies.saving = null;
    });
  }

  Future<String> _saveSessionImage(
    GeneratedImageResult image,
    _GeneratedCopies copies,
  ) async {
    final path = copies.path;
    if (path != null && await _checkGeneratedFile(path, image.bytes)) {
      return path;
    }
    try {
      final saved = await _saveGeneratedPng(image, copies, _archive);
      final index = _resultIndex(copies);
      if (index >= 0 && !_disposed) {
        final updated = image.copyWith(savedPath: saved);
        _generatedCopies[updated] = copies;
        _sessionResults[index] = updated;
        notifyListeners();
        unawaited(refreshGallery());
      }
      return saved;
    } catch (_) {
      throw GoogleDriveException(
        strings.zh
            ? '保存图片失败，请检查保存目录和写入权限。'
            : 'Could not save image. Check the output folder and permissions.',
      );
    }
  }

  // Refuse to operate on a replacement, including a symlink. The same
  // preflight runs again after any network wait and immediately before unlink.
  Future<bool> _checkGeneratedFile(
    String path,
    Uint8List expected, {
    bool remove = false,
  }) async {
    try {
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return false;
      final file = File(path);
      final stat = await file.stat();
      if (type == FileSystemEntityType.file &&
          stat.size == expected.length &&
          listEquals(await file.readAsBytes(), expected) &&
          FileSystemEntity.typeSync(path, followLinks: false) ==
              FileSystemEntityType.file &&
          file.statSync().modified == stat.modified) {
        if (remove) file.deleteSync();
        return true;
      }
    } on FileSystemException {
      // Keep OS errors, paths and user names out of the UI.
    }
    throw GoogleDriveException(
      strings.zh ? '本地文件已被替换或无法访问，请检查文件后重试。' : 'The local file changed or is inaccessible. Check the file and retry.',
    );
  }

  void dismissGeneratedImage(GeneratedImageResult image) {
    final copies = _generatedCopies[image];
    if (copies != null && copies.saving == null && copies.deleting == null) {
      _removeSessionImage(copies);
    }
  }

  // A later archive write may reuse this name, even with identical PNG bytes.
  // Detach the old session result as soon as the gallery deletes its file.
  void _forgetGeneratedPath(String path) {
    _archiveService.forgetMetadata(path);
    for (var i = 0; i < _sessionResults.length; i++) {
      final current = _sessionResults[i];
      final copies = _generatedCopies[current];
      if (copies == null || copies.path != path) continue;
      copies.path = null;
      copies.localKey = null;
      final detached = current.copyWith(clearSavedPath: true);
      _generatedCopies[detached] = copies;
      _sessionResults[i] = detached;
    }
  }

  void _removeSessionImage(_GeneratedCopies copies) {
    final index = _resultIndex(copies);
    if (index < 0) return;
    _sessionResults.removeAt(index);
    if (index < _selectedResultIndex) _selectedResultIndex--;
    _selectedResultIndex = _selectedResultIndex.clamp(
      0,
      max(0, _sessionResults.length - 1),
    );
    if (!_disposed) notifyListeners();
  }

  Future<void> deleteGeneratedImage(GeneratedImageResult image) async {
    final copies = _generatedCopies[image];
    if (copies == null || _resultIndex(copies) < 0) return;
    return copies.deleting ??= _deleteSessionImage(image, copies).whenComplete(
      () {
        copies.deleting = null;
      },
    );
  }

  Future<void> _deleteSessionImage(
    GeneratedImageResult image,
    _GeneratedCopies copies,
  ) async {
    await copies.saving;
    await copies.upload;
    final path = copies.path;
    if (path != null) await _checkGeneratedFile(path, image.bytes);
    await _withStoryImagesPreserved({
      ?path,
    }, () => _deleteSessionCopies(image, copies, path));
  }

  Future<void> _deleteSessionCopies(
    GeneratedImageResult image,
    _GeneratedCopies copies,
    String? path,
  ) async {
    final receipt = copies.receipt;
    if (hasGeneratedCloudCopy(image)) {
      if (receipt == null) {
        throw GoogleDriveException(
          strings.zh ? '未收到 Drive 上传回执，已保留本地图片。请在画廊核实并手动处理。' : 'Drive did not confirm the upload. Local image kept. Check the gallery manually.',
        );
      }
      if (_disposed || !_drive.isConnected || _uploadOwner != copies.owner) {
        throw GoogleDriveException(
          strings.zh ? '请重新连接上传时的 Google Drive 账号和文件夹后重试。' : 'Reconnect the original Google Drive account and folder and retry.',
        );
      }
      final remote =
          _cloudImages.where((img) => img.id == receipt.id).firstOrNull ??
          receipt;
      try {
        await deleteCloudImage(remote);
      } catch (_) {
        throw GoogleDriveException(
          strings.zh ? '未能确认 Drive 已移入回收站，已保留本地图片，请重试。' : 'Drive trash operation not confirmed. Local image kept. Please retry.',
        );
      }
    }
    if (path != null && copies.path == path) {
      try {
        await _checkGeneratedFile(path, image.bytes, remove: true);
      } on GoogleDriveException {
        if (receipt == null) rethrow;
        throw GoogleDriveException(
          strings.zh ? 'Drive 副本已删除。本地文件已变更或无法删除，请检查后重试。' : 'Drive copy removed. Local file changed or could not be removed. Check it and retry.',
        );
      }
      _favoriteImagePaths.remove(ImageArchiveService.favoriteKey(path));
      copies.path = null;
      _archiveService.forgetMetadata(path);
      _galleryItems = _galleryItems.where((i) => i.path != path).toList();
      if (_isScanningGallery && !_disposed) unawaited(refreshGallery());
    }
    // Never use the gallery's name/size matching heuristics to erase tags.
    final keys = <String>{
      ?copies.localKey,
      if (receipt != null) ...{
        'cloud:${receipt.id}',
        _computeCloudKey(receipt),
      },
    };
    keys.removeAll(_cloudImages.map(_computeCloudKey));
    for (final other in _sessionResults) {
      final sibling = _generatedCopies[other];
      if (sibling != null && sibling != copies) keys.remove(sibling.localKey);
    }
    keys.removeAll(
      _galleryItems.map((i) => _computeLocalKey(i.path, effectiveSaveRootDir)),
    );
    final tags = Map<String, List<String>>.from(_galleryImageCollections);
    final stamps = Map<String, int>.from(_galleryImageCollectionsUpdatedAt);
    for (final key in keys) {
      if (!tags.containsKey(key)) continue;
      tags[key] = const [];
      stamps[key] = _nextEdit(stamps[key]);
    }
    _galleryImageCollections = tags;
    _galleryImageCollectionsUpdatedAt = stamps;
    await _persist(reportFailure: true);
    _removeSessionImage(copies);
  }

  // ---- Snippets & Parent-Branch Management ----

  Snippet upsertSnippet(Snippet snippet) {
    final idx = _snippets.indexWhere((s) => s.id == snippet.id);
    final now = _nextEdit(
      idx < 0 ? _deletedSnippetIds[snippet.id] : _snippets[idx].updatedAt,
    );
    final clean = snippet.copyWith(
      id: snippet.id.isEmpty ? _uuid.v4() : snippet.id,
      name: snippet.name.trim(),
      category: snippet.category.trim(),
      content: PromptTools.normalizePromptLines(snippet.content),
      createdAt: snippet.createdAt ?? now,
      updatedAt: now,
    );
    if (clean.category.isNotEmpty) {
      _deletedCategoryNames.remove(clean.category);
      _deletedCategoryTimestamps.remove(clean.category);
      // Editing a snippet is not a category recreation. In particular an
      // offline content edit must not supersede a rename from another device.
      if (!_categories.any((c) => c.name == clean.category)) {
        _categoryUpdatedAt[clean.category] = now;
      }
    }
    _deletedSnippetIds.remove(clean.id);
    if (idx >= 0) {
      final next = List<Snippet>.from(_snippets);
      next[idx] = clean;
      _snippets = next;
    } else {
      _snippets = [clean, ..._snippets];
    }
    if (clean.category == SnippetCategory.roleName &&
        clean.target == SnippetTarget.character &&
        !isFixedCharacterCategory(clean.category)) {
      _pinCharacterCategory();
    }
    notifyListeners();
    unawaited(_persist());
    return clean;
  }

  // The undo action holds the removed parent. Keep its detached branches
  // only for that action, and never overwrite a child edited since deletion.
  final _detachedBranches = Expando<Map<Snippet, Snippet>>();

  Snippet? deleteSnippet(String id) {
    final idx = _snippets.indexWhere((s) => s.id == id);
    if (idx < 0) return null;
    final nextSnippets = List<Snippet>.from(_snippets);
    final removed = nextSnippets.removeAt(idx);
    _deletedSnippetIds[id] = _nextEdit(removed.updatedAt);
    final branches = Map<Snippet, Snippet>.identity();
    _snippets = nextSnippets.map((s) {
      if (s.parentId != id) return s;
      final standalone = s.copyWith(
        clearParent: true,
        clearBranchGroup: true,
        branchDefault: false,
        updatedAt: _nextEdit(s.updatedAt),
      );
      branches[standalone] = s;
      return standalone;
    }).toList();
    if (branches.isNotEmpty) _detachedBranches[removed] = branches;
    notifyListeners();
    unawaited(_persist());
    return removed;
  }

  void restoreSnippet(Snippet snippet) {
    if (_snippets.any((s) => s.id == snippet.id)) return;
    final removedAt = _deletedSnippetIds.remove(snippet.id);
    final branches = _detachedBranches[snippet];
    _detachedBranches[snippet] = null;
    final name = snippet.category.trim();
    final detached =
        _deletedCategoryNames.contains(name) ||
        _deletedCategoryTimestamps.containsKey(name);
    _snippets = [
      snippet.copyWith(
        category: detached ? '' : snippet.category,
        clearSubgroup: detached,
        updatedAt: _nextEdit(removedAt),
      ),
      for (final current in _snippets)
        if (branches?[current] case final original?)
          original.copyWith(updatedAt: _nextEdit(current.updatedAt))
        else
          current,
    ];
    notifyListeners();
    unawaited(_persist());
  }

  void toggleSnippetPin(String id) {
    final idx = _snippets.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final nextPinned = !_snippets[idx].pinned;
    int? promotedOrder = _snippets[idx].sortOrder;
    if (nextPinned) {
      final existingOrders = _snippets
          .map((s) => s.sortOrder)
          .whereType<int>()
          .toList();
      if (existingOrders.isNotEmpty) {
        promotedOrder = existingOrders.reduce((a, b) => a < b ? a : b) - 1;
      }
    }
    _snippets = _snippets
        .map(
          (s) => s.id == id
              ? s.copyWith(
                  pinned: nextPinned,
                  sortOrder: promotedOrder,
                  updatedAt: _nextEdit(s.updatedAt),
                )
              : s,
        )
        .toList();
    notifyListeners();
    unawaited(_persist());
  }

  /// Persistently reorders root snippets according to drag-and-drop inside any
  /// filtered or full view (`newIndex` is the 0-based final index from
  /// `ReorderableListView.onReorderItem`).
  void reorderSnippets(List<String> visibleIds, int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= visibleIds.length ||
        newIndex < 0 ||
        newIndex >= visibleIds.length ||
        oldIndex == newIndex) {
      return;
    }

    final reorderedVisible = List<String>.from(visibleIds);
    final movedId = reorderedVisible.removeAt(oldIndex);
    reorderedVisible.insert(newIndex, movedId);

    // Build global ordered root list first, then swap only the slots occupied
    // by `visibleIds` so hidden categories preserve their exact positions.
    final tree = snippetTree;
    final allRoots = List<Snippet>.from(tree.roots)
      ..sort(Snippet.compareCustomOrder);
    final visibleSet = visibleIds.toSet();
    final globalOrderIds = allRoots.map((s) => s.id).toList();
    var cursor = 0;
    for (var i = 0; i < globalOrderIds.length; i++) {
      if (visibleSet.contains(globalOrderIds[i]) &&
          cursor < reorderedVisible.length) {
        globalOrderIds[i] = reorderedVisible[cursor++];
      }
    }

    final orderById = <String, int>{
      for (var i = 0; i < globalOrderIds.length; i++) globalOrderIds[i]: i,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    _snippets = _snippets.map((s) {
      final nextOrder = orderById[s.id];
      if (nextOrder == null || s.sortOrder == nextOrder) return s;
      return s.copyWith(sortOrder: nextOrder, updatedAt: now);
    }).toList();
    notifyListeners();
    _schedulePersist(delay: const Duration(milliseconds: 300));
  }

  void toggleBranchGroupMode(String parentId, String groupName) {
    final idx = _snippets.indexWhere((s) => s.id == parentId);
    if (idx < 0) return;
    final parent = _snippets[idx];
    final current = SnippetTreeHelper.defaultBranchMode(groupName, parent);
    final nextMode = current == BranchMode.single
        ? BranchMode.multi
        : BranchMode.single;
    final nextModes = Map<String, BranchMode>.from(parent.branchModes)
      ..[groupName] = nextMode;
    final nextSnippets = List<Snippet>.from(_snippets);
    nextSnippets[idx] = parent.copyWith(
      branchModes: nextModes,
      updatedAt: _nextEdit(parent.updatedAt),
    );
    _snippets = nextSnippets;
    notifyListeners();
    unawaited(_persist());
  }

  void addCategory(SnippetCategory category) {
    final name = category.name.trim();
    if (name.isEmpty) return;
    if (_categories.any((c) => c.name.trim() == name)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final prevDel = _deletedCategoryTimestamps[name] ?? 0;
    final stamp = now > prevDel ? now : prevDel + 1;
    _deletedCategoryNames.remove(name);
    _deletedCategoryTimestamps.remove(name);
    _categoryUpdatedAt[name] = stamp;
    _categories = [..._categories, category.copyWith(name: name)];
    _pinCharacterCategory();
    notifyListeners();
    unawaited(_persist());
  }

  void setCategorySingleCharacter(String name, bool enabled) {
    final category = categories.where((c) => c.name == name).firstOrNull;
    if (category == null || category.singleCharacter == enabled) return;
    final updated = category.copyWith(singleCharacter: enabled);
    // An imported category can be inferred from its snippets until first edited.
    final index = _categories.indexWhere((c) => c.name == name);
    final next = List.of(_categories);
    if (index < 0) {
      next.add(updated);
    } else {
      next[index] = updated;
    }
    _categories = next;
    _categoryUpdatedAt[name] = _nextEdit(_categoryUpdatedAt[name]);
    notifyListeners();
    unawaited(_persist());
  }

  void setCategorySelectionMode(String name, CategorySelectionMode mode) {
    final category = categories.where((c) => c.name == name).firstOrNull;
    if (category == null || category.selectionMode == mode) return;
    final updated = category.copyWith(
      singleCharacter: mode == CategorySelectionMode.single
          ? category.singleCharacter
          : false,
      selectionMode: mode,
    );
    final index = _categories.indexWhere((c) => c.name == name);
    final next = List.of(_categories);
    if (index < 0) {
      next.add(updated);
    } else {
      next[index] = updated;
    }
    _categories = next;
    _categoryUpdatedAt[name] = _nextEdit(_categoryUpdatedAt[name]);
    notifyListeners();
    unawaited(_persist());
  }

  void setCategoryDedicatedCharacterSlot(String name, bool enabled) {
    final category = categories.where((c) => c.name == name).firstOrNull;
    if (category == null || category.dedicatedCharacterSlot == enabled) return;
    final updated = category.copyWith(
      singleCharacter: enabled ? true : category.singleCharacter,
      dedicatedCharacterSlot: enabled,
    );
    final index = _categories.indexWhere((c) => c.name == name);
    final next = List.of(_categories);
    if (index < 0) {
      next.add(updated);
    } else {
      next[index] = updated;
    }
    _categories = next;
    _categoryUpdatedAt[name] = _nextEdit(_categoryUpdatedAt[name]);
    notifyListeners();
    unawaited(_persist());
  }

  /// Persistently reorders snippet categories (`newIndex` is the 0-based
  /// destination index from `ReorderableListView.onReorderItem`).
  void reorderCategories(int oldIndex, int newIndex) {
    final all = List<SnippetCategory>.from(categories);
    if (oldIndex < 0 ||
        oldIndex >= all.length ||
        newIndex < 0 ||
        newIndex >= all.length ||
        isFixedCharacterCategory(all[oldIndex].name)) {
      return;
    }
    if (_fixedCharacterCategoryName != null && newIndex == 0) newIndex = 1;
    if (oldIndex == newIndex) return;
    final moved = all.removeAt(oldIndex);
    all.insert(newIndex, moved);
    _categories = all;
    notifyListeners();
    unawaited(_persist());
  }

  void addSubgroupToCategory(String categoryName, String subgroupName) {
    final catName = categoryName.trim();
    final sub = subgroupName.trim();
    if (catName.isEmpty || sub.isEmpty) return;
    final idx = _categories.indexWhere((c) => c.name.trim() == catName);
    // Imported snippets can expose a category before it has its own record.
    final c = idx >= 0
        ? _categories[idx]
        : categories.where((c) => c.name.trim() == catName).firstOrNull;
    if (c == null || c.subgroups.contains(sub)) return;
    final now = _nextEdit(_categoryUpdatedAt[catName]);
    final nextCats = List<SnippetCategory>.from(_categories);
    final updated = c.copyWith(subgroups: [...c.subgroups, sub]);
    if (idx >= 0) {
      nextCats[idx] = updated;
    } else {
      nextCats.add(updated);
    }
    _categories = nextCats;
    _categoryUpdatedAt[catName] = now;
    notifyListeners();
    unawaited(_persist());
  }

  static int _nextEdit(int? previous) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return previous != null && previous >= now ? previous + 1 : now;
  }

  void deleteCategory(String categoryName) {
    final name = categoryName.trim();
    if (name.isEmpty ||
        isFixedCharacterCategory(name) ||
        !categories.any((c) => c.name.trim() == name)) {
      return;
    }
    _deleteCategories({name});
  }

  /// Recheck after the selection dialog. A Drive refresh could have added
  /// roots while it was open. Never clear those new assignments.
  int deleteEmptyCategories(Set<String> names) {
    final empty =
        categories.map((c) => c.name.trim()).toSet().intersection(names)
          ..remove(_fixedCharacterCategoryName)
          ..removeAll(snippetTree.roots.map((s) => s.category.trim()));
    if (empty.isNotEmpty) _deleteCategories(empty);
    return empty.length;
  }

  void _deleteCategories(Set<String> names) {
    final deleted = {
      for (final name in names) name: _nextEdit(_categoryUpdatedAt[name]),
    };
    for (final s in _snippets) {
      final name = s.category.trim();
      final stamp = deleted[name];
      if (stamp != null && (s.updatedAt ?? 0) >= stamp) {
        deleted[name] = s.updatedAt! + 1;
      }
    }
    _categories = _categories
        .where((c) => !names.contains(c.name.trim()))
        .toList();
    _deletedCategoryNames.addAll(names);
    _deletedCategoryTimestamps.addAll(deleted);
    _categoryUpdatedAt.removeWhere((name, _) => names.contains(name));
    _snippets = _snippets.map((s) {
      final tombstoneAt = deleted[s.category.trim()];
      if (tombstoneAt == null) return s;
      return s.copyWith(
        category: '',
        clearSubgroup: true,
        updatedAt: tombstoneAt,
      );
    }).toList();
    notifyListeners();
    unawaited(_persist());
  }

  void renameCategory(String oldName, String newName) {
    final oldClean = oldName.trim();
    final clean = newName.trim();
    if (oldClean.isEmpty ||
        clean.isEmpty ||
        clean == oldClean ||
        isFixedCharacterCategory(oldClean)) {
      return;
    }
    if (_categories.any((c) => c.name.trim() == clean)) return;
    var stamp = _nextEdit(_deletedCategoryTimestamps[clean]);
    final previous = _categoryUpdatedAt[oldClean] ?? 0;
    if (previous >= stamp) stamp = previous + 1;
    for (final s in _snippets) {
      if (s.category.trim() == oldClean && (s.updatedAt ?? 0) >= stamp) {
        stamp = s.updatedAt! + 1;
      }
    }
    _deletedCategoryNames.remove(clean);
    _deletedCategoryTimestamps.remove(clean);
    _deletedCategoryNames.add(oldClean);
    _deletedCategoryTimestamps[oldClean] = stamp;
    _categoryUpdatedAt.remove(oldClean);
    _categoryUpdatedAt[clean] = stamp;
    if (_categories.any((c) => c.name.trim() == oldClean)) {
      _categories = _categories
          .map((c) => c.name.trim() == oldClean ? c.copyWith(name: clean) : c)
          .toList();
    } else {
      final inferred = categories
          .where((c) => c.name.trim() == oldClean)
          .firstOrNull;
      _categories = [
        ..._categories,
        (inferred ??
                SnippetCategory(name: clean, target: SnippetTarget.positive))
            .copyWith(name: clean),
      ];
    }
    _snippets = _snippets
        .map(
          (s) => s.category.trim() == oldClean
              ? s.copyWith(
                  category: clean,
                  updatedAt: stamp > (s.updatedAt ?? 0)
                      ? stamp
                      : (s.updatedAt! + 1),
                )
              : s,
        )
        .toList();
    _pinCharacterCategory();
    notifyListeners();
    unawaited(_persist());
  }

  void removeSubgroupFromCategory(String categoryName, String subgroupName) {
    final catName = categoryName.trim();
    final sub = subgroupName.trim();
    if (catName.isEmpty || sub.isEmpty) return;
    final now = _nextEdit(_categoryUpdatedAt[catName]);
    _categories = _categories
        .map(
          (c) => c.name.trim() == catName
              ? c.copyWith(
                  subgroups: c.subgroups.where((s) => s != sub).toList(),
                )
              : c,
        )
        .toList();
    _categoryUpdatedAt[catName] = now;
    _snippets = _snippets
        .map(
          (s) => s.category.trim() == catName && s.subgroup?.trim() == sub
              ? s.copyWith(
                  clearSubgroup: true,
                  updatedAt: now > (s.updatedAt ?? 0)
                      ? now
                      : (s.updatedAt! + 1),
                )
              : s,
        )
        .toList();
    notifyListeners();
    unawaited(_persist());
  }

  void moveSnippetsBatch({
    required Set<String> ids,
    required String category,
    String? subgroup,
    bool updateSubgroup = false,
  }) {
    if (ids.isEmpty || category.trim().isEmpty) return;
    final cleanCat = category.trim();
    final cleanSub = subgroup?.trim() ?? '';
    final now = _nextEdit(_deletedCategoryTimestamps[cleanCat]);
    _deletedCategoryNames.remove(cleanCat);
    _deletedCategoryTimestamps.remove(cleanCat);
    if (!_categories.any((c) => c.name == cleanCat)) {
      _categoryUpdatedAt.putIfAbsent(cleanCat, () => now);
    }
    _snippets = _snippets.map((s) {
      if (!ids.contains(s.id)) return s;
      return s.copyWith(
        category: cleanCat,
        subgroup: updateSubgroup ? (cleanSub.isEmpty ? null : cleanSub) : null,
        clearSubgroup: updateSubgroup && cleanSub.isEmpty,
        updatedAt: now > (s.updatedAt ?? 0) ? now : s.updatedAt! + 1,
      );
    }).toList();
    notifyListeners();
    unawaited(_persist());
  }

  void _trimSessionResults() {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final maxCount = isMobile ? 16 : 30;
    final maxBytes = (isMobile ? 48 : 120) * 1024 * 1024;
    var totalBytes = 0;
    for (final item in _sessionResults) {
      totalBytes += item.bytes.length;
    }
    while (_sessionResults.length > 4 &&
        (_sessionResults.length > maxCount || totalBytes > maxBytes)) {
      final dropIdx = _sessionResults.length - 1;
      if (dropIdx == _selectedResultIndex) break;
      totalBytes -= _sessionResults[dropIdx].bytes.length;
      _sessionResults.removeAt(dropIdx);
    }
  }

  void _trimCloudImageCache() {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final maxBytes = (isMobile ? 24 : 64) * 1024 * 1024;
    var totalBytes = 0;
    for (final bytes in _cloudImageCache.values) {
      totalBytes += bytes.length;
    }
    while (_cloudImageCache.length > 1 &&
        (_cloudImageCache.length > 24 || totalBytes > maxBytes)) {
      final key = _cloudImageCache.keys.first;
      totalBytes -= _cloudImageCache.remove(key)?.length ?? 0;
    }
  }

  void _pruneUnusedThumbNotifiers() {
    if (_cloudThumbNotifiers.length <= 400) return;
    for (final entry in _cloudThumbNotifiers.entries.toList()) {
      if (!entry.value.hasListeners &&
          !_cloudThumbCache.containsKey(entry.key)) {
        _cloudThumbNotifiers.remove(entry.key)?.dispose();
      }
    }
  }

  Timer? _positionPersistTimer;

  void _mergeUploadedStoryPictures(List<StoryDocument> uploadedStories) {
    final byId = {for (final s in uploadedStories) s.id: s};
    var changed = false;
    final updatedStories = List<StoryDocument>.of(_stories);
    for (var i = 0; i < updatedStories.length; i++) {
      final live = updatedStories[i];
      final synced = byId[live.id];
      if (synced == null) continue;
      final syncedImages = {
        for (final img in synced.illustrations) img.id: img,
      };
      var storyChanged = false;
      final nextIllustrations = <StoryIllustration>[];
      for (final img in live.illustrations) {
        final src = syncedImages[img.id];
        if (src != null &&
            src.cloudFileId.isNotEmpty &&
            img.cloudFileId.isEmpty &&
            (img.assetHash.isEmpty || img.assetHash == src.assetHash)) {
          storyChanged = true;
          nextIllustrations.add(
            img.copyWith(
              cloudFileId: src.cloudFileId,
              assetHash: src.assetHash,
            ),
          );
        } else {
          nextIllustrations.add(img);
        }
      }
      if (storyChanged) {
        updatedStories[i] = live.copyWith(illustrations: nextIllustrations);
        changed = true;
      }
    }
    if (changed) _stories = updatedStories;
  }

  int deleteSnippetsBatch(Set<String> ids) {
    if (ids.isEmpty) return 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final before = _snippets.length;
    for (final s in _snippets) {
      if (ids.contains(s.id)) {
        _deletedSnippetIds[s.id] = now > (s.updatedAt ?? 0)
            ? now
            : (s.updatedAt! + 1);
      }
    }
    _snippets = _snippets
        .where((s) => !ids.contains(s.id))
        .map(
          (s) => (s.parentId != null && ids.contains(s.parentId))
              ? s.copyWith(
                  clearParent: true,
                  clearBranchGroup: true,
                  branchDefault: false,
                  updatedAt: _nextEdit(s.updatedAt),
                )
              : s,
        )
        .toList();
    final removed = before - _snippets.length;
    if (removed > 0) {
      notifyListeners();
      unawaited(_persist());
    }
    return removed;
  }

  Snippet? duplicateSnippet(String id) {
    final src = _snippets.where((s) => s.id == id).firstOrNull;
    if (src == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = src.copyWith(
      id: _uuid.v4(),
      name: '${src.name} (副本)',
      pinned: false,
      createdAt: now,
      updatedAt: now,
    );
    _snippets = [copy, ..._snippets];
    notifyListeners();
    unawaited(_persist());
    return copy;
  }

  Preset? duplicatePreset(String id) {
    final src = _presets.where((p) => p.id == id).firstOrNull;
    if (src == null) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    final copy = src.copyWith(
      id: _uuid.v4(),
      name: '${src.name} (副本)',
      pinned: false,
      createdAt: now,
      updatedAt: now,
    );
    _presets = [copy, ..._presets];
    notifyListeners();
    unawaited(_persist());
    return copy;
  }

  /// Inserts snippets into Studio, routing base positive/negative and character
  /// positive/negative automatically and preserving independent PromptBlocks.
  /// Returns -1 if the entire selection was rejected before editing the draft.
  int applySnippetsToStudio({
    required List<Snippet> items,
    Map<String, double> weights = const {},
    required bool replace,
    int? targetCharacterIndex,
    bool createNewCharacter = false,
    bool toggleCharacter = false,
    bool allowToggle = false,
    bool allowDedicatedSlot = false,
    ValueChanged<String>? onRejected,
  }) {
    final desiredIdx = targetCharacterIndex ?? activeCharacterIndex;
    if (items.isEmpty) return desiredIdx;

    final effectiveToggle = allowToggle || toggleCharacter;
    final resolvedCharIdx = resolveCharacterSlotForSnippets(
      items: items,
      targetCharacterIndex: targetCharacterIndex,
      createNewCharacter: createNewCharacter,
      allowDedicatedSlot: allowDedicatedSlot,
    );
    final masters = items.where(isCharacterMaster).toList();
    if (masters.length > 1) {
      onRejected?.call(
        strings.t('每张角色卡只能选择一个人物。', 'Choose one character per slot.'),
      );
      return -1;
    }
    final master = masters.firstOrNull;
    final deselect =
        effectiveToggle &&
        master != null &&
        characterMasterId(resolvedCharIdx) == master.id;
    // Deselect the applied bundle, even if the library's branch picks changed.
    if (deselect) items = [master];
    final posItems = items
        .where((s) => s.target == SnippetTarget.positive)
        .toList();
    final negItems = items
        .where((s) => s.target == SnippetTarget.negative)
        .toList();
    final charItems = items
        .where((s) => s.target == SnippetTarget.character)
        .toList();
    final charNegItems = items
        .where((s) => s.target == SnippetTarget.characterNegative)
        .toList();

    if (_config.isV5Medium &&
        (negItems.isNotEmpty || charNegItems.isNotEmpty)) {
      onRejected?.call(mediumNegativeNotice);
      return -1;
    }
    final hasCharacters = charItems.isNotEmpty || charNegItems.isNotEmpty;
    if (hasCharacters &&
        (resolvedCharIdx < 0 ||
            resolvedCharIdx >= _config.model.maxCharacters)) {
      onRejected?.call(characterLimitNotice);
      return -1;
    }
    _captureUndo(
      deselect
          ? strings.t('取消角色选择', 'Deselect character')
          : strings.t(
              '应用词块 (${items.length} 项)',
              'Apply snippets (${items.length})',
            ),
    );

    if (posItems.isNotEmpty) {
      if (replace) {
        _promptBlocks = posItems.asMap().entries.map((e) {
          final s = e.value;
          return PromptBlock(
            id: _uuid.v4(),
            title: s.name,
            content: s.content,
            weight: weights[s.id] ?? 1.0,
            colorIndex: (_promptBlocks.length + e.key) % 6,
            sourceSnippetId: s.id,
          );
        }).toList();
      } else {
        _promptBlocks = _applyBlockSnippets(
          blocks: _promptBlocks,
          items: posItems,
          target: SnippetTarget.positive,
          weights: weights,
          allowToggle: effectiveToggle,
        );
      }
      _syncBlocksToConfig();
    }

    if (negItems.isNotEmpty) {
      _config = _config.copyWith(
        negativePrompt: _applyNegativeSnippets(
          existing: _config.negativePrompt,
          items: negItems,
          target: SnippetTarget.negative,
          weights: weights,
          replace: replace,
          allowToggle: effectiveToggle,
        ),
      );
    }

    if (hasCharacters) {
      final roles = List<CharacterPrompt>.from(_config.characters);
      _ensureCharacterBlocksAligned();
      final blockLists = _characterPromptBlocks
          .map((l) => List<PromptBlock>.from(l))
          .toList();

      while (roles.length <= resolvedCharIdx) {
        _appendCharacter(roles);
        blockLists.add([]);
      }

      roles[resolvedCharIdx] = _applyCharacterSnippets(
        index: resolvedCharIdx,
        role: roles[resolvedCharIdx],
        blocks: blockLists[resolvedCharIdx],
        positive: charItems,
        negative: charNegItems,
        master: master,
        deselect: deselect,
        replace: replace,
        allowToggle: effectiveToggle,
        weights: weights,
      );
      _characterPromptBlocks = blockLists;
      _activeCharacterIndex = resolvedCharIdx;
      _config = _config.copyWith(characters: roles);
    }

    notifyListeners();
    return resolvedCharIdx;
  }

  // ---- Presets ----

  // Both Studio save buttons use the dock's current filter. This is view
  // state only, and a category removed during sync must no longer filter.
  String? get studioPresetCategory => _studioPresetCategory;
  String? get studioPresetSubgroup => _studioPresetSubgroup;

  void _validatePresetFilter() {
    final group = _studioPresetCategory;
    if (group == null || group.isEmpty) {
      _studioPresetSubgroup = null;
      return;
    }
    final members = _presets.where((p) => p.group?.trim() == group);
    if (members.isEmpty) {
      _studioPresetCategory = null;
      _studioPresetSubgroup = null;
    } else if (_studioPresetSubgroup != null &&
        !members.any((p) => (p.subgroup ?? '') == _studioPresetSubgroup)) {
      _studioPresetSubgroup = null;
    }
  }

  void setStudioPresetCategory(String? category, [String? subgroup]) {
    final old = (_studioPresetCategory, _studioPresetSubgroup);
    _studioPresetCategory = category?.trim();
    _studioPresetSubgroup = subgroup?.trim();
    _validatePresetFilter();
    if (old != (_studioPresetCategory, _studioPresetSubgroup)) {
      notifyListeners();
    }
  }

  // The existing group field is shared with the Chrome extension and Drive.
  // Derive categories from presets so an empty group needs no separate record.
  List<String> get presetCategories =>
      _presets
          .map((p) => p.group?.trim() ?? '')
          .where((group) => group.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

  List<String> presetSubgroups(String category) {
    final group = category.trim();
    if (group.isEmpty) return const [];
    return _presets
        .where((p) => p.group?.trim() == group)
        .map((p) => p.subgroup?.trim() ?? '')
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  /// Null includes all items at that level. An empty string selects only
  /// items with no category, or a parent category's direct members.
  List<Preset> filterPresets({
    String? category,
    String? subgroup,
    String query = '',
    bool pinnedOnly = false,
  }) {
    final group = category?.trim();
    final child = subgroup?.trim();
    final q = query.trim().toLowerCase();
    bool matches(String text) => text.toLowerCase().contains(q);
    return _presets.where((p) {
      if (pinnedOnly && !p.pinned) return false;
      final current = p.group?.trim() ?? '';
      if (group != null && current != group) return false;
      final sub = p.subgroup?.trim() ?? '';
      if (child != null && sub != child) return false;
      return q.isEmpty ||
          matches(p.name) ||
          matches(current) ||
          matches(sub) ||
          (sub.isNotEmpty && matches('$current / $sub')) ||
          matches(p.style) ||
          matches(p.prompt) ||
          matches(p.quality) ||
          matches(p.negative) ||
          matches(p.model) ||
          p.roles.any(
            (r) => matches(r.name) || matches(r.prompt) || matches(r.negative),
          );
    }).toList()..sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return (b.updatedAt ?? 0).compareTo(a.updatedAt ?? 0);
    });
  }

  int _nextPresetEdit(Preset preset, {int? previous}) => _nextEdit(
    max(
      previous ?? 0,
      max(preset.updatedAt ?? 0, _deletedPresetIds[preset.id] ?? 0),
    ),
  );

  int movePresetsToCategory(
    Iterable<String> ids,
    String? category, {
    String? subgroup,
  }) {
    final selected = ids.toSet();
    if (selected.isEmpty) return 0;
    final group = category?.trim() ?? '';
    final child = group.isEmpty ? '' : subgroup?.trim() ?? '';
    return _changePresetGroups(
      (p) => selected.contains(p.id),
      group,
      (_) => child,
    );
  }

  // Apply a move or rename atomically, keeping each preset's own revision.
  int _changePresetGroups(
    bool Function(Preset) matches,
    String group,
    String Function(Preset) subgroup, {
    VoidCallback? updateFilter,
  }) {
    List<Preset>? updated;
    var moved = 0;
    for (var i = 0; i < _presets.length; i++) {
      final p = _presets[i];
      if (!matches(p)) continue;
      final child = subgroup(p);
      if ((p.group?.trim() ?? '') == group &&
          (p.subgroup?.trim() ?? '') == child) {
        continue;
      }
      updated ??= List.of(_presets);
      updated[i] = p.copyWith(
        group: group,
        clearGroup: group.isEmpty,
        subgroup: child,
        clearSubgroup: child.isEmpty,
        updatedAt: _nextPresetEdit(p),
      );
      _deletedPresetIds.remove(p.id);
      moved++;
    }
    if (updated == null) return 0;
    _presets = updated;
    updateFilter?.call();
    _validatePresetFilter();
    notifyListeners();
    unawaited(_persist());
    return moved;
  }

  bool renamePresetCategory(String name, String newName) {
    final from = name.trim();
    final to = newName.trim();
    if (from.isEmpty ||
        to.isEmpty ||
        from == to ||
        presetCategories.contains(to)) {
      return false;
    }
    return _changePresetGroups(
          (p) => p.group?.trim() == from,
          to,
          (p) => p.subgroup?.trim() ?? '',
          updateFilter: () {
            if (_studioPresetCategory == from) _studioPresetCategory = to;
          },
        ) >
        0;
  }

  bool deletePresetCategory(String name) {
    final from = name.trim();
    if (from.isEmpty) return false;
    return _changePresetGroups((p) => p.group?.trim() == from, '', (_) => '') >
        0;
  }

  bool renamePresetSubgroup(String category, String name, String newName) {
    final to = newName.trim();
    if (to.isEmpty || presetSubgroups(category).contains(to)) return false;
    return _changePresetSubgroup(category.trim(), name.trim(), to);
  }

  bool deletePresetSubgroup(String category, String name) =>
      _changePresetSubgroup(category.trim(), name.trim(), '');

  bool _changePresetSubgroup(String group, String from, String to) {
    if (group.isEmpty || from.isEmpty || from == to) return false;
    return _changePresetGroups(
          (p) => p.group?.trim() == group && p.subgroup?.trim() == from,
          group,
          (_) => to,
          updateFilter: () {
            if (_studioPresetCategory == group &&
                _studioPresetSubgroup == from) {
              _studioPresetSubgroup = to;
            }
          },
        ) >
        0;
  }

  Preset upsertPreset(Preset preset) {
    final idx = preset.id.isEmpty
        ? -1
        : _presets.indexWhere((p) => p.id == preset.id);
    final current = idx < 0 ? null : _presets[idx];
    final now = _nextPresetEdit(preset, previous: current?.updatedAt);
    final group = preset.group?.trim() ?? '';
    final subgroup = group.isEmpty ? '' : preset.subgroup?.trim() ?? '';
    final clean = preset.copyWith(
      id: preset.id.isEmpty ? _uuid.v4() : preset.id,
      name: preset.name.trim().isEmpty ? '未命名预设' : preset.name.trim(),
      group: group,
      clearGroup: group.isEmpty,
      subgroup: subgroup,
      clearSubgroup: subgroup.isEmpty,
      createdAt:
          current?.createdAt ??
          preset.createdAt ??
          (current == null ? now : null),
      updatedAt: now,
    );
    if (current != null &&
        jsonEncode(current.toJson()..remove('updatedAt')) ==
            jsonEncode(clean.toJson()..remove('updatedAt'))) {
      return current;
    }
    _deletedPresetIds.remove(clean.id);
    if (idx >= 0) {
      _presets = List.of(_presets)..[idx] = clean;
    } else {
      _presets = [clean, ..._presets];
    }
    _validatePresetFilter();
    notifyListeners();
    unawaited(_persist());
    return clean;
  }

  Preset createPresetFromPng(
    ParsedPngMeta meta, {
    required String fileName,
    String? group,
    String? subgroup,
  }) {
    final name = fileName
        .replaceFirst(RegExp(r'\.png$', caseSensitive: false), '')
        .trim();
    return upsertPreset(
      _pngPreset(
        meta,
        name: name.isEmpty ? strings.t('PNG 预设', 'PNG Preset') : name,
        group: group,
        subgroup: subgroup,
      ),
    );
  }

  // Imported captions can be order-sensitive. Keep the editor's split
  // sections, but do not reorder tags or change separators when applying.
  String? _originalIfRegrouped(String source, SplitPromptParts parts) {
    final joined = [
      parts.style,
      parts.prompt,
      parts.quality,
    ].where((part) => part.isNotEmpty).join(',\n');
    return source.trim() == joined ? null : source.trim();
  }

  Preset _pngPreset(
    ParsedPngMeta meta, {
    String name = '',
    String? group,
    String? subgroup,
  }) {
    final parts = PromptTools.splitPromptParts(meta.prompt);
    // Whitelist generation settings only. Image bytes and reference data in
    // rawComment never enter a preset, a portable backup or Drive sync.
    return Preset(
      id: '',
      name: name,
      group: group,
      subgroup: subgroup,
      style: parts.style,
      prompt: parts.prompt,
      quality: parts.quality,
      originalPrompt: _originalIfRegrouped(meta.prompt, parts),
      negative: meta.negative,
      model: meta.modelLabel,
      v5Effort: meta.v5Effort,
      v5Quality: meta.v5Quality,
      transparentBackground: meta.transparentBackground,
      img2img: meta.img2img,
      width: meta.width,
      height: meta.height,
      steps: meta.steps,
      guidance: meta.scale,
      sampler: meta.sampler,
      noiseSchedule: meta.noiseSchedule,
      cfgRescale: meta.cfgRescale,
      nSamples: meta.nSamples,
      seed: meta.seed,
      qualityToggle: meta.qualityToggle,
      ucPreset: meta.ucPreset,
      smea: meta.smea,
      smeaDyn: meta.smeaDyn,
      varietyPlus: meta.varietyPlus,
      useCoords: meta.useCoords,
      roles: meta.characters,
      clearWhenEmpty: {
        if (meta.hasPrompt) PresetField.prompt,
        if (meta.hasNegative) PresetField.negative,
        if (meta.hasCharacters) PresetField.roles,
      },
    );
  }

  Preset createPresetFromStudio({
    required String name,
    String? group,
    String? subgroup,
  }) {
    final parts = PromptTools.splitPromptParts(_config.prompt);
    final now = DateTime.now().millisecondsSinceEpoch;
    final p = Preset(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? '未命名预设' : name.trim(),
      group: group,
      subgroup: subgroup,
      style: parts.style,
      prompt: parts.prompt,
      quality: parts.quality,
      originalPrompt: _originalIfRegrouped(_config.prompt, parts),
      negative: _config.negativePrompt,
      model: _config.model.id,
      v5Effort: _config.v5Effort,
      v5Quality: _config.v5Quality,
      transparentBackground: _config.transparentBackground,
      img2img: _config.img2img,
      width: _config.width,
      height: _config.height,
      steps: _config.steps,
      guidance: _config.scale,
      sampler: _config.sampler.id,
      noiseSchedule: _config.noiseSchedule,
      cfgRescale: _config.cfgRescale,
      nSamples: _config.nSamples,
      batchMode: _config.batchMode,
      seed: _config.seed,
      qualityToggle: _config.qualityToggle,
      ucPreset: _config.ucPreset,
      smea: _config.smea,
      smeaDyn: _config.smeaDyn,
      varietyPlus: _config.varietyPlus,
      useCoords: _config.useCoords,
      roles: _config.characters,
      clearWhenEmpty: PresetField.values.toSet(),
      createdAt: now,
      updatedAt: now,
    );
    _activePreset = p;
    return upsertPreset(p);
  }

  Preset? deletePreset(String id) {
    final idx = _presets.indexWhere((p) => p.id == id);
    if (idx < 0) return null;
    final removed = _presets[idx];
    _presets = List.of(_presets)..removeAt(idx);
    _validatePresetFilter();
    _deletedPresetIds[id] = _nextPresetEdit(removed);
    notifyListeners();
    unawaited(_persist());
    return removed;
  }

  void restorePreset(Preset preset) {
    if (_presets.any((p) => p.id == preset.id)) return;
    upsertPreset(preset);
  }

  void togglePresetPin(String id) {
    final preset = _presets.where((p) => p.id == id).firstOrNull;
    if (preset != null) upsertPreset(preset.copyWith(pinned: !preset.pinned));
  }

  void applyPresetToStudio(
    Preset preset, {
    bool applyPrompt = true,
    bool applyNegative = true,
    bool applyRoles = true,
    bool applyParams = true,
  }) {
    _captureUndo('应用预设：${preset.name}');
    _activePreset = preset;
    _applyPreset(
      preset,
      applyPrompt: applyPrompt,
      applyNegative: applyNegative,
      applyRoles: applyRoles,
      applyParams: applyParams,
    );
  }

  void importMetadataToStudio(
    ParsedPngMeta meta, {
    bool applyPrompt = true,
    bool applyParams = true,
  }) {
    _captureUndo('导入 PNG 元数据');
    _applyPreset(
      _pngPreset(meta),
      applyPrompt: applyPrompt,
      applyNegative: applyPrompt,
      applyRoles: applyPrompt,
      applyParams: applyParams,
    );
  }

  void _applyPreset(
    Preset preset, {
    required bool applyPrompt,
    required bool applyNegative,
    required bool applyRoles,
    required bool applyParams,
  }) {
    if (applyPrompt &&
        (preset.combinedPositive.isNotEmpty ||
            preset.clears(PresetField.prompt))) {
      final blocks = <PromptBlock>[];
      void addBlock(String title, String text, int color) {
        if (text.trim().isEmpty) return;
        blocks.add(
          PromptBlock(
            id: _uuid.v4(),
            title: title,
            content: text.trim(),
            colorIndex: color,
          ),
        );
      }

      if (preset.originalPrompt != null) {
        addBlock(
          strings.t('原始提示词', 'Original prompt'),
          preset.originalPrompt!,
          0,
        );
      } else {
        addBlock(strings.t('画风', 'Style'), preset.style, 1);
        addBlock(strings.t('主体', 'Subject'), preset.prompt, 0);
        addBlock(strings.t('质量词', 'Quality'), preset.quality, 2);
      }
      _promptBlocks = blocks;
      _syncBlocksToConfig();
    }
    if (applyNegative &&
        (preset.negative.trim().isNotEmpty ||
            preset.clears(PresetField.negative))) {
      _config = _config.copyWith(negativePrompt: preset.negative.trim());
    }
    if (applyRoles &&
        (preset.roles.isNotEmpty || preset.clears(PresetField.roles))) {
      _config = _config.copyWith(
        characters: List<CharacterPrompt>.from(preset.roles),
        useCoords: preset.useCoords,
      );
      _rebuildCharacterBlocksFromConfig();
    }
    if (applyParams) {
      final model = preset.model.isEmpty
          ? null
          : NaiModel.fromIdOrLabel(preset.model);
      final effort =
          preset.v5Effort ??
          (model?.isV5 == true
              ? (preset.model.toLowerCase().contains('medium')
                    ? V5Effort.medium
                    : V5Effort.high)
              : null);
      _config = _config.copyWith(
        model: model,
        v5Effort: effort,
        v5Quality: preset.v5Quality,
        transparentBackground: preset.transparentBackground,
        img2img: preset.img2img,
        clearImg2Img:
            preset.img2img == null && preset.clears(PresetField.img2img),
        width: preset.width,
        height: preset.height,
        steps: preset.steps,
        scale: preset.guidance,
        sampler: preset.sampler.isEmpty
            ? null
            : NaiSampler.fromIdOrLabel(preset.sampler),
        noiseSchedule: preset.noiseSchedule,
        cfgRescale: preset.cfgRescale,
        nSamples: preset.nSamples,
        batchMode: preset.batchMode,
        seed: preset.seed,
        clearSeed: preset.seed == null && preset.clears(PresetField.seed),
        qualityToggle: preset.qualityToggle,
        ucPreset: preset.ucPreset,
        smea: preset.smea,
        smeaDyn: preset.smeaDyn,
        varietyPlus: preset.varietyPlus,
      );
    }
    notifyListeners();
  }

  // ---- AI Prompt Converter ----

  void upsertAiProfile(AiProfile profile) {
    _storyCompressor.clear();
    final clean = profile.copyWith(
      id: profile.id.isEmpty ? _uuid.v4() : profile.id,
      name: profile.name.trim().isEmpty ? 'AI 配置' : profile.name.trim(),
    );
    final idx = _aiProfiles.indexWhere((p) => p.id == clean.id);
    if (idx >= 0) {
      _aiProfiles[idx] = clean;
    } else {
      _aiProfiles = [..._aiProfiles, clean];
    }
    _activeAiProfileId ??= clean.id;
    notifyListeners();
    unawaited(_persist());
  }

  void deleteAiProfile(String id) {
    _storyCompressor.clear();
    _aiProfiles = _aiProfiles.where((p) => p.id != id).toList();
    if (_activeAiProfileId == id) {
      _activeAiProfileId = _aiProfiles.isNotEmpty ? _aiProfiles.first.id : null;
    }
    notifyListeners();
    unawaited(_persist());
  }

  void selectAiProfile(String id) {
    _storyCompressor.clear();
    _activeAiProfileId = id;
    notifyListeners();
    unawaited(_persist());
  }

  Future<List<String>> fetchAiModels(AiProfile profile) =>
      _aiService.fetchModels(profile);

  Future<String> testAiProfile(AiProfile profile) =>
      _aiService.testConnection(profile);

  Future<AiConvertResult> convertWithAi({
    required String input,
    required AiConvertMode mode,
    required AiStyle style,
    required AiSyntax syntax,
    required bool includeNegative,
    required bool splitCharacters,
  }) async {
    final profile = activeAiProfile;
    if (profile == null) {
      throw const AiPromptException('请先在「设置 → AI 接口」添加并启用一组 AI 配置');
    }
    _isConvertingAi = true;
    notifyListeners();
    try {
      if (_useBlocksMode) _syncBlocksToConfig();
      final result = await _aiService.convertPrompt(
        profile: profile,
        input: input,
        mode: mode,
        style: style,
        syntax: syntax,
        includeNegative: includeNegative && !_config.isV5Medium,
        splitCharacters: splitCharacters && _config.model.isV4Family,
        maxCharacters: _config.model.maxCharacters,
        currentDraft: mode == AiConvertMode.refine ? _config : null,
      );
      _aiHistory.insert(0, result);
      if (_aiHistory.length > 10) {
        _aiHistory.removeRange(10, _aiHistory.length);
      }
      return result;
    } finally {
      _isConvertingAi = false;
      _notifyIfAlive();
    }
  }

  /// A failed conversion insert must leave the current draft and undo intact.
  String? applyAiResultToStudio(
    AiConvertResult result, {
    required bool replace,
  }) {
    if (result.roles.isNotEmpty &&
        result.roles.length + (replace ? 0 : _config.characters.length) >
            _config.model.maxCharacters) {
      return characterLimitNotice;
    }
    if (_config.isV5Medium &&
        (result.negative.trim().isNotEmpty ||
            result.roles.any((r) => r.negative.trim().isNotEmpty) ||
            (replace &&
                result.roles.isNotEmpty &&
                _config.characters.any((r) => r.negative.trim().isNotEmpty)))) {
      return mediumNegativeNotice;
    }
    _captureUndo('应用 AI 转换结果');
    if (result.positive.trim().isNotEmpty) {
      final block = PromptBlock(
        id: _uuid.v4(),
        title: 'AI 生成',
        content: result.positive.trim(),
        colorIndex: 3,
      );
      _promptBlocks = replace ? [block] : [..._promptBlocks, block];
      _syncBlocksToConfig();
    }
    if (result.negative.trim().isNotEmpty) {
      _config = _config.copyWith(
        negativePrompt: replace
            ? result.negative.trim()
            : PromptTools.appendPrompt(_config.negativePrompt, result.negative),
      );
    }
    if (result.roles.isNotEmpty) {
      final roles = replace
          ? <CharacterPrompt>[]
          : List<CharacterPrompt>.from(_config.characters);
      for (final role in result.roles) {
        _appendCharacter(roles, aiRole: role);
      }
      _config = _config.copyWith(characters: roles);
      if (replace) {
        _rebuildCharacterBlocksFromConfig();
      } else {
        _ensureCharacterBlocksAligned();
      }
    }
    notifyListeners();
    return null;
  }

  // ---- Archive & Gallery ----

  void updateArchiveConfig(ArchiveConfig next) {
    final sanitized =
        next.saveRootDir.trim().toLowerCase().startsWith('content://')
        ? next.copyWith(saveRootDir: '')
        : next;
    if (sanitized.saveRootDir.isEmpty && _archive.saveRootDir.isNotEmpty) {
      _archivePermissionLost = false;
      unawaited(WindowChrome.archiveFolder('', selected: true));
    }
    _archive = sanitized;
    notifyListeners();
    unawaited(_persist());
    unawaited(refreshGallery());
  }

  // ---- Google Drive Upload & Config Sync ----

  Future<void> _rebindRootFolder() async {
    final previous = _drive;
    try {
      final bound = await _driveService.bindRootFolder(previous);
      if (_drive != previous) return;
      updateDriveConfig(bound);
      unawaited(scanLegacyDriveFolders(silent: true));
      if (bound.autoSync && (bound.syncConfig || bound.syncStats)) {
        unawaited(
          syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: true),
        );
      }
      await refreshCloudImages(silent: true);
    } catch (e) {
      if (_drive != previous) return;
      _driveStatusMessage = e.toString();
      _notifyIfAlive();
    }
  }

  Future<bool> retryDriveFolderBind({bool autoSyncAfter = true}) async {
    if (_isConnectingDrive || !_drive.hasGrant) return false;
    _isConnectingDrive = true;
    _driveStatusMessage = null;
    notifyListeners();
    try {
      final bound = await _driveService.bindRootFolder(_drive);
      if (bound.rootFolderId != _drive.rootFolderId) {
        _invalidateDriveSyncStatus();
      }
      _drive = bound;
      _driveStatusMessage = '已绑定 Google Drive 目录（${bound.folderPath}/）';
      _restartDriveSyncTimer();
      await _persist();
      _notifyIfAlive();
      unawaited(scanLegacyDriveFolders(silent: true));
      if (autoSyncAfter && (bound.syncConfig || bound.syncStats)) {
        unawaited(
          syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: true),
        );
      }
      unawaited(refreshCloudImages(silent: true));
      return true;
    } catch (e) {
      _driveStatusMessage = e.toString();
      rethrow;
    } finally {
      _isConnectingDrive = false;
      _notifyIfAlive();
    }
  }

  Future<List<DriveLegacyFolder>> scanLegacyDriveFolders({
    bool silent = false,
  }) async {
    if (!_drive.isConnected || _isScanningLegacyDrive) {
      return _legacyDriveFolders;
    }
    _isScanningLegacyDrive = true;
    notifyListeners();
    try {
      final res = await _driveService.scanLegacyFolders(config: _drive);
      if (!_acceptDriveToken(res.updatedConfig)) return const [];
      _legacyDriveFolders = res.folders;
      if (!silent) {
        _driveStatusMessage = res.folders.isEmpty
            ? (strings.zh
                  ? '未发现需要迁移的旧版账号目录，所有文件均已在 ${_drive.folderPath}/ 下。'
                  : 'No legacy folders found. Everything is already in ${_drive.folderPath}/.')
            : (strings.zh
                  ? '发现 ${res.folders.length} 个旧版云端目录可一键迁移至 ${_drive.folderPath}/'
                  : 'Found ${res.folders.length} legacy folders ready to migrate into ${_drive.folderPath}/.');
      }
      return _legacyDriveFolders;
    } catch (e) {
      if (!silent) {
        _driveStatusMessage = e.toString();
        rethrow;
      }
      return const [];
    } finally {
      _isScanningLegacyDrive = false;
      _notifyIfAlive();
    }
  }

  Future<DriveMigrationResult> migrateLegacyDriveFolders() async {
    if (!_drive.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    if (_isSyncingDrive) {
      throw GoogleDriveException(
        strings.zh
            ? 'Drive 正在同步，请完成后再迁移目录'
            : 'Wait for Drive sync to finish before migrating folders.',
      );
    }
    if (_isMigratingDrive) {
      throw const GoogleDriveException('正在执行云端目录迁移，请稍候');
    }
    _isMigratingDrive = true;
    _driveStatusMessage = strings.zh
        ? '正在将旧版子目录文件迁移至 ${_drive.folderPath}/...'
        : 'Migrating legacy Drive folders into ${_drive.folderPath}/...';
    notifyListeners();
    try {
      final res = await _driveService.migrateLegacyFolders(config: _drive);
      if (_acceptDriveToken(res.updatedConfig)) {
        await _persist();
      }
      _legacyDriveFolders = [];
      _driveStatusMessage = strings.zh
          ? '云端迁移完成：处理 ${res.migratedFolders} 个旧目录（移动 ${res.movedFiles} 个文件 / ${res.movedFolders} 个目录，合并 ${res.mergedFolders} 个重名目录，清理 ${res.trashedEmptyFolders} 个空目录）'
          : 'Migration complete: ${res.migratedFolders} legacy folders (${res.movedFiles} files, ${res.movedFolders} folders moved, ${res.mergedFolders} merged)';
      notifyListeners();
      unawaited(refreshCloudImages(silent: true));
      return res;
    } catch (e) {
      _driveStatusMessage = e.toString();
      rethrow;
    } finally {
      _isMigratingDrive = false;
      _notifyIfAlive();
    }
  }

  void cancelDriveConnect() {
    _driveService.cancelPendingConnect();
  }

  void updateDriveConfig(GoogleDriveConfig next) {
    final previous = _drive;
    final owner = _uploadOwner;
    if (_drive.refreshToken != next.refreshToken ||
        (_drive.refreshToken.isEmpty &&
            _drive.accessToken != next.accessToken)) {
      _anonymousGrant = Object();
    }
    final sameFolder =
        _drive.rootFolderId == next.rootFolderId &&
        _drive.accountEmail == next.accountEmail &&
        _drive.deviceId == next.deviceId;
    _drive = sameFolder
        ? next
        : next.copyWith(
            syncBaseline: const {},
            ownConfigDigest: '',
            ownConfigScope: '',
            ownBooksDigest: '',
            configFileId: '',
            booksFileId: '',
            lastSyncedContentHash: '',
            lastSyncedUpdatedAtMs: 0,
            resolvedConflictHash: '',
            lastSyncAtMs: 0,
          );
    if (owner != _uploadOwner || !_drive.isConnected) _resetCloudGallery();
    if (!sameFolder || owner != _uploadOwner || !_drive.isConnected) {
      _driveUploadDebounceTimer?.cancel();
      _driveConfigDirty = false;
      _pendingDebouncedUploadAfterSync = false;
      _lastKnownLocalContentHash = _computeSyncContentHash();
      _invalidateDriveSyncStatus();
    } else if (previous.syncConfig != next.syncConfig ||
        previous.syncStats != next.syncStats) {
      _lastKnownLocalContentHash = _computeSyncContentHash();
      _invalidateDriveSyncStatus(remaining: next);
    }
    _restartDriveSyncTimer();
    notifyListeners();
    unawaited(_persist(trackDirty: false));
  }

  /// Replaces the legacy 5-minute periodic polling timer with event-driven
  /// debounced syncing: cancel pending uploads when auto-sync is off, or
  /// schedule one when local dirty edits are waiting.
  void _restartDriveSyncTimer() {
    final enabled =
        _drive.isConnected &&
        _drive.autoSync &&
        (_drive.syncConfig || _drive.syncStats);
    if (!enabled) {
      _driveUploadDebounceTimer?.cancel();
      _driveUploadDebounceTimer = null;
      return;
    }
    if (_driveConfigDirty &&
        _driveConfigIssue != DriveSyncIssue.conflict &&
        _driveStatsIssue != DriveSyncIssue.conflict) {
      _scheduleDebouncedDriveUpload();
    }
  }

  void _checkLocalSyncDirty() {
    if (!_drive.isConnected || (!_drive.syncConfig && !_drive.syncStats)) {
      return;
    }
    final currentHash = _computeSyncContentHash();
    if (currentHash == _lastKnownLocalContentHash) return;
    _lastKnownLocalContentHash = currentHash;
    _localConfigUpdatedAtMs = DateTime.now().millisecondsSinceEpoch;
    if (currentHash == _drive.lastSyncedContentHash &&
        _drive.configFileId.isNotEmpty) {
      _driveConfigDirty = false;
      _driveUploadDebounceTimer?.cancel();
      _driveUploadDebounceTimer = null;
      return;
    }
    _driveConfigDirty = true;
    if (_drive.autoSync) {
      _scheduleDebouncedDriveUpload();
    }
  }

  void _scheduleDebouncedDriveUpload() {
    _driveUploadDebounceTimer?.cancel();
    if (_disposed ||
        !_drive.isConnected ||
        !_drive.autoSync ||
        (!_drive.syncConfig && !_drive.syncStats)) {
      return;
    }
    _driveUploadDebounceTimer = Timer(_driveUploadDebounce, () {
      _driveUploadDebounceTimer = null;
      unawaited(_runDebouncedDriveUpload());
    });
  }

  Future<void> _runDebouncedDriveUpload() async {
    if (_disposed ||
        !_drive.isConnected ||
        !_drive.autoSync ||
        _isMigratingDrive ||
        (!_drive.syncConfig && !_drive.syncStats)) {
      return;
    }
    if (_driveConfigIssue == DriveSyncIssue.conflict ||
        _driveStatsIssue == DriveSyncIssue.conflict) {
      return;
    }
    // After a retryable or failed sync, pull and merge rather than risking a
    // direct overwrite with unmerged local state.
    if (_driveConfigIssue == DriveSyncIssue.retry ||
        _driveStatsIssue == DriveSyncIssue.retry ||
        _driveConfigIssue == DriveSyncIssue.failed ||
        _driveStatsIssue == DriveSyncIssue.failed) {
      await syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: false);
      return;
    }
    if (_inFlightDriveSync != null || _isSyncingDrive) {
      _pendingDebouncedUploadAfterSync = true;
      return;
    }
    if (!_driveConfigDirty) return;
    final start = _drive;
    final epoch = _driveSyncEpoch;
    final startHash = _computeSyncContentHash();
    if (startHash == start.lastSyncedContentHash &&
        start.configFileId.isNotEmpty) {
      _driveConfigDirty = false;
      return;
    }
    // Without a known `fileId` in `appDataFolder`, run a full pull-and-merge
    // sync first so we never overwrite another device's snapshot blindly.
    if (start.configFileId.isEmpty) {
      await syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: false);
      return;
    }

    final completer = Completer<DriveSyncResult>();
    _inFlightDriveSync = completer.future;
    _isSyncingDrive = true;
    _reportDriveProgress(phase: DriveSyncPhase.writing);
    if (!_disposed) notifyListeners();

    bool canReport() => !_disposed && epoch == _driveSyncEpoch;
    bool sameSession() => canReport() && _sameSyncSession(start);
    const skipped = DriveSyncResult(
      pulledPresets: 0,
      pulledSnippets: 0,
      pulledEvents: 0,
      uploadedSnapshot: false,
      remoteFileCount: 0,
    );
    var result = skipped;
    try {
      if (start.syncConfig) {
        _reconcileGalleryImageCollectionKeys();
        flushStoryEdits?.call();
      }
      final local = _syncState();
      final currentHash = _computeSyncContentHash(local);
      if (currentHash == start.lastSyncedContentHash &&
          start.configFileId.isNotEmpty) {
        _driveConfigDirty = false;
        return;
      }
      final missingImages = start.syncConfig
          ? await _syncStoryPictures(local.stories, start)
          : 0;
      if (!sameSession()) return;
      if (start.syncConfig) {
        _mergeUploadedStoryPictures(local.stories);
      }
      final uploadedHash = _computeSyncContentHash(local);
      final payload = _storage.buildPortableBackupJson(local);
      final saved = await _driveService.writeSyncSnapshot(
        config: _drive,
        fileId: _drive.configFileId,
        localPayloadJson: payload,
        verifyRemote: false,
      );
      if (!sameSession() || !_acceptDriveToken(saved)) return;
      final uploadedUpdatedAt = _maxInt(
        _localConfigUpdatedAtMs,
        saved.lastSyncAtMs,
      );
      final updatedBaseline = DriveSyncPlan(
        _storage,
        const [],
        baseline: start.syncBaseline,
        strict: true,
      ).syncedRevisionDigests(local);
      final mergedBaseline = <String, String>{};
      for (final entry in start.syncBaseline.entries) {
        final k = entry.key;
        final isDisabledSection = !start.syncConfig || !start.syncStats
            ? (_isUsageRevision(k) ? !start.syncStats : !start.syncConfig)
            : false;
        final isUsageEntry =
            k.startsWith('usage/') || k.startsWith('storyUsage/');
        final isPeerEntry = k.startsWith('peer/');
        if (isDisabledSection || isUsageEntry) {
          mergedBaseline[k] = entry.value;
        } else if (isPeerEntry) {
          final baseKey = k.substring(5);
          if (!updatedBaseline.containsKey(baseKey) ||
              updatedBaseline[baseKey] == start.syncBaseline[baseKey]) {
            mergedBaseline[k] = entry.value;
          }
        }
      }
      mergedBaseline.addAll(updatedBaseline);
      _drive = _drive.copyWith(
        deviceId: saved.deviceId,
        configFileId: saved.configFileId,
        booksFileId: saved.booksFileId,
        ownConfigDigest: saved.ownConfigDigest,
        ownConfigScope: saved.ownConfigScope,
        ownBooksDigest: saved.ownBooksDigest,
        lastSyncAtMs: saved.lastSyncAtMs,
        lastSyncedContentHash: uploadedHash,
        lastSyncedUpdatedAtMs: uploadedUpdatedAt,
        syncBaseline: mergedBaseline,
      );
      _lastKnownLocalContentHash = uploadedHash;
      final changedDuringUpload = _computeSyncContentHash() != uploadedHash;
      _driveConfigDirty = changedDuringUpload;
      await _persist(trackDirty: false);
      if (canReport()) {
        if (missingImages > 0) {
          _recordDriveSyncIssue(DriveSyncIssue.missingImages, stats: false);
        } else {
          _recordDriveSyncIssue(null);
        }
        _driveStatusMessage = strings.zh
            ? '已同步配置至 Google Drive（appDataFolder）'
            : 'Synced configuration to Google Drive (appDataFolder)';
      }
      result = const DriveSyncResult(
        pulledPresets: 0,
        pulledSnippets: 0,
        pulledEvents: 0,
        uploadedSnapshot: true,
        remoteFileCount: 1,
      );
    } catch (e) {
      if (canReport()) {
        _recordDriveSyncIssue(DriveSyncIssue.failed);
        _driveStatusMessage = e.toString();
      }
    } finally {
      _isSyncingDrive = false;
      _inFlightDriveSync = null;
      _reportDriveProgress();
      if (!_disposed) notifyListeners();
      completer.complete(result);
      final followUp =
          _pendingDebouncedUploadAfterSync ||
          (_driveConfigDirty &&
              _driveConfigIssue != DriveSyncIssue.conflict &&
              _driveStatsIssue != DriveSyncIssue.conflict &&
              _driveConfigIssue != DriveSyncIssue.failed &&
              _driveStatsIssue != DriveSyncIssue.failed);
      _pendingDebouncedUploadAfterSync = false;
      if (followUp && !_disposed && _drive.autoSync) {
        _scheduleDebouncedDriveUpload();
      }
    }
  }

  static int _maxInt(int a, int b) => a >= b ? a : b;

  Future<bool> connectGoogleDrive({bool autoSyncAfter = true}) async {
    if (_isConnectingDrive) return false;
    _isConnectingDrive = true;
    _pendingDriveAuthUrl = null;
    _driveStatusMessage = null;
    notifyListeners();
    final previous = _drive;
    try {
      final connected = await _driveService.connectInteractive(
        previous,
        onAuthUrl: (url, opened) {
          _pendingDriveAuthUrl = url;
          _driveStatusMessage = opened
              ? (strings.zh
                    ? '已在默认浏览器打开 Google 授权页，请完成授权（若未弹出可点击下方复制链接）。'
                    : 'Opened Google authorization in your browser. Copy the link below if it did not appear.')
              : (strings.zh
                    ? '未能自动弹出浏览器，请点击下方「复制授权链接」手动在浏览器中打开完成授权。'
                    : 'Could not open browser automatically. Copy the authorization link below and open it manually.');
          _notifyIfAlive();
        },
        onAuthorized: (authorized) {
          _invalidateDriveSyncStatus();
          _anonymousGrant = Object();
          // Persist the OAuth grant before binding the folder so transient
          // folder errors do not force the user through browser OAuth again.
          if (previous.accountEmail != authorized.accountEmail) {
            _clearDrive();
          } else {
            _resetCloudGallery();
          }
          _drive = authorized.copyWith(owner: '', rootFolderId: '');
          _restartDriveSyncTimer();
          unawaited(_persist(trackDirty: false));
        },
      );
      _invalidateDriveSyncStatus();
      _drive = connected;
      _driveStatusMessage = connected.syncConfig || connected.syncStats
          ? (strings.zh ? '已连接 Google Drive' : 'Google Drive connected')
          : (strings.zh
                ? '已连接 Google Drive。请确认账号后，按需开启配置同步、统计同步或原图直传。'
                : 'Drive connected. Check the account before enabling sync or image uploads.');
      _restartDriveSyncTimer();
      await _persist(trackDirty: false);
      _notifyIfAlive();
      unawaited(scanLegacyDriveFolders(silent: true));
      if (autoSyncAfter && (connected.syncConfig || connected.syncStats)) {
        unawaited(
          syncGoogleDriveNow(silent: true, skipUploadIfUnchanged: true),
        );
      }
      unawaited(refreshCloudImages(silent: true));
      return true;
    } catch (e) {
      _driveStatusMessage = e.toString();
      rethrow;
    } finally {
      _pendingDriveAuthUrl = null;
      _isConnectingDrive = false;
      _notifyIfAlive();
    }
  }

  void _clearDrive() {
    _invalidateDriveSyncStatus();
    _anonymousGrant = Object();
    _driveUploadDebounceTimer?.cancel();
    _driveUploadDebounceTimer = null;
    _driveConfigDirty = false;
    _pendingDebouncedUploadAfterSync = false;
    _drive = _drive.disconnected();
    _resetCloudGallery();
  }

  void _resetCloudGallery() {
    _driveImageArchive = DriveImageArchive();
    _cloudDeleteVersion++;
    _cloudRefresh = null;
    _isLoadingCloudImages = false;
    _isCheckingCloudUpdates = false;
    _removedCloudIds.clear();
    _cloudImages = [];
    _cloudImageCache.clear();
    _cloudDownloads.clear();
    _cloudThumbCache.clear();
    for (final n in _cloudThumbNotifiers.values) {
      n.dispose();
    }
    _cloudThumbNotifiers.clear();
    _loadingCloudThumbKeys.clear();
    _pendingDiskThumbQueue.clear();
    _pendingThumbQueue.clear();
    _cloudChangesPageToken = null;
    _lastCloudCheckAt = null;
    _legacyDriveFolders = [];
    _driveStatusMessage = null;
  }

  Future<void> disconnectGoogleDrive() async {
    _clearDrive();
    _driveStatusMessage = '已断开 Google Drive 连接';
    notifyListeners();
    await _persist();
  }

  bool get isCheckingCloudUpdates => _isCheckingCloudUpdates;

  /// Prefers the lightweight 640px cached thumbnail over multi-MB full PNG
  /// bytes so grid tiles decode fast without stalling raster frames.
  Uint8List? cachedCloudThumbnailBytes(DriveCloudImage img) =>
      _cloudThumbCache[img.thumbCacheKey] ?? _cloudImageCache[img.id];

  bool isLoadingCloudThumbnail(DriveCloudImage img) =>
      _loadingCloudThumbKeys.contains(img.thumbCacheKey);

  /// Per-tile isolated [ValueListenable] so thumbnail arrivals repaint ONLY
  /// that single tile without rebuilding `MaterialApp`, `DesktopShell`, or
  /// `GalleryPage`.
  ValueListenable<CloudThumbState> cloudThumbListenable(DriveCloudImage img) {
    final key = img.thumbCacheKey;
    return _cloudThumbNotifiers.putIfAbsent(
      key,
      () => ValueNotifier<CloudThumbState>((
        bytes: cachedCloudThumbnailBytes(img),
        loading: _loadingCloudThumbKeys.contains(key),
      )),
    );
  }

  void _emitThumbState(
    String key, {
    required Uint8List? bytes,
    required bool loading,
  }) {
    final notifier = _cloudThumbNotifiers[key];
    if (notifier != null) {
      notifier.value = (bytes: bytes, loading: loading);
    }
  }

  Future<Directory?> _resolveThumbCacheDir() async {
    if (_localPreferences.diskCacheMiB == 0) return null;
    if (_thumbCacheDirResolved) return _thumbCacheDir;
    _thumbCacheDirResolved = true;
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'novelai_drive_thumbs'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _thumbCacheDir = dir;
    } catch (_) {
      _thumbCacheDir = null;
    }
    return _thumbCacheDir;
  }

  String _safeThumbFileName(String cacheKey) =>
      '${cacheKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.thumb';

  void _storeThumbInMemory(String key, Uint8List bytes) {
    if (_cloudThumbCache.length >= 320) {
      final evicted = _cloudThumbCache.keys.first;
      _cloudThumbCache.remove(evicted);
      final n = _cloudThumbNotifiers[evicted];
      if (n != null && !n.hasListeners) {
        n.dispose();
        _cloudThumbNotifiers.remove(evicted);
      }
    }
    _cloudThumbCache[key] = bytes;
    _pruneUnusedThumbNotifiers();
  }

  void _evictThumbFor(DriveCloudImage img) {
    final key = img.thumbCacheKey;
    _cloudThumbCache.remove(key);
    _cloudImageCache.remove(img.id);
    final n = _cloudThumbNotifiers[key];
    if (n != null) {
      if (n.hasListeners) {
        n.value = (bytes: null, loading: false);
      } else {
        n.dispose();
        _cloudThumbNotifiers.remove(key);
      }
    }
    if (_thumbCacheDir != null) {
      final file = File(p.join(_thumbCacheDir!.path, _safeThumbFileName(key)));
      unawaited(
        file
            .exists()
            .then((exists) async {
              if (exists) await file.delete();
            })
            .catchError((_) {}),
      );
    }
  }

  /// Lazily loads & caches a Drive thumbnail (memory + disk) keyed by
  /// `(fileId, modifiedAtMs)` using isolated per-tile notifications and LIFO
  /// visible-first scheduling so scrolling stays buttery smooth.
  Future<void> ensureCloudThumbnailLoaded(DriveCloudImage img) async {
    final key = img.thumbCacheKey;
    final existing = cachedCloudThumbnailBytes(img);
    if (existing != null) {
      _emitThumbState(key, bytes: existing, loading: false);
      return;
    }
    if (_loadingCloudThumbKeys.contains(key)) {
      return;
    }
    final link = img.thumbnailLink?.trim() ?? '';
    if (link.isEmpty || !_drive.isConnected) return;

    _loadingCloudThumbKeys.add(key);
    _emitThumbState(key, bytes: null, loading: true);
    _pendingDiskThumbQueue.add(img);
    _pumpDiskThumbQueue();
  }

  void _pumpDiskThumbQueue() {
    while (_activeDiskThumbReads < 6 && _pendingDiskThumbQueue.isNotEmpty) {
      final next = _pendingDiskThumbQueue.removeLast();
      _activeDiskThumbReads++;
      unawaited(_loadThumbFromDiskOrQueueNetwork(next));
    }
  }

  Future<void> _loadThumbFromDiskOrQueueNetwork(DriveCloudImage img) async {
    final session = _driveImageArchive;
    final key = img.thumbCacheKey;
    try {
      final dir = await _resolveThumbCacheDir();
      if (dir != null) {
        final file = File(p.join(dir.path, _safeThumbFileName(key)));
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty &&
              !_disposed &&
              session == _driveImageArchive &&
              !_removedCloudIds.contains(img.id)) {
            _storeThumbInMemory(key, bytes);
            _loadingCloudThumbKeys.remove(key);
            _emitThumbState(key, bytes: bytes, loading: false);
            return;
          }
        }
      }
    } catch (_) {
      // Fall through to network fetch.
    } finally {
      _activeDiskThumbReads = (_activeDiskThumbReads - 1).clamp(0, 64);
      _pumpDiskThumbQueue();
    }

    // Queue network download (LIFO so tiles currently visible load first!).
    if (_disposed || session != _driveImageArchive) return;
    _pendingThumbQueue.add(img);
    _pumpThumbQueue();
  }

  void _pumpThumbQueue() {
    while (_activeThumbFetches < 4 && _pendingThumbQueue.isNotEmpty) {
      final next = _pendingThumbQueue.removeLast();
      _activeThumbFetches++;
      unawaited(_downloadSingleThumbnail(next));
    }
  }

  Future<void> _downloadSingleThumbnail(DriveCloudImage img) async {
    final session = _driveImageArchive;
    final key = img.thumbCacheKey;
    Uint8List? loadedBytes;
    try {
      final link = img.thumbnailLink?.trim() ?? '';
      if (link.isEmpty ||
          !_drive.isConnected ||
          _removedCloudIds.contains(img.id)) {
        return;
      }
      final res = await _driveService.fetchThumbnailBytes(
        config: _drive,
        thumbnailLink: link,
        fileId: img.id,
      );
      if (_disposed ||
          session != _driveImageArchive ||
          !_acceptDriveToken(res.updatedConfig) ||
          _removedCloudIds.contains(img.id)) {
        return;
      }
      if (res.refreshedThumbnailLink != null &&
          res.refreshedThumbnailLink!.isNotEmpty) {
        final idx = _cloudImages.indexWhere((e) => e.id == img.id);
        if (idx >= 0) {
          final updated = List<DriveCloudImage>.from(_cloudImages);
          updated[idx] = updated[idx].copyWith(
            thumbnailLink: res.refreshedThumbnailLink,
          );
          _cloudImages = updated;
        }
      }
      final bytes = res.bytes;
      if (bytes != null && bytes.isNotEmpty) {
        loadedBytes = bytes;
        _storeThumbInMemory(key, bytes);
        final dir = await _resolveThumbCacheDir();
        if (dir != null && !_removedCloudIds.contains(img.id)) {
          final file = File(p.join(dir.path, _safeThumbFileName(key)));
          final tmp = File(
            '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
          );
          unawaited(() async {
            try {
              await tmp.writeAsBytes(bytes, flush: false);
              await renameFileWithRetry(tmp, file.path);
              _scheduleCacheTrim();
            } on PathNotFoundException {
              _thumbCacheDirResolved = false;
            } catch (_) {
              // Best-effort disk cache write.
            } finally {
              if (await tmp.exists()) {
                try {
                  await tmp.delete();
                } catch (_) {}
              }
            }
          }());
        }
      }
    } catch (_) {
      // Keep placeholder cleanly on transient errors.
    } finally {
      _activeThumbFetches = (_activeThumbFetches - 1).clamp(0, 64);
      if (!_disposed && session == _driveImageArchive) {
        _loadingCloudThumbKeys.remove(key);
        _emitThumbState(
          key,
          bytes: loadedBytes ?? cachedCloudThumbnailBytes(img),
          loading: false,
        );
      }
      _pumpThumbQueue();
    }
  }

  /// Diff-merges incoming cloud image listings against the current list so
  /// unchanged items keep their existing instances, parsed metadata, and
  /// cached thumbnails with zero reload or flicker.
  CloudGalleryRefreshResult _mergeCloudImagesDiff(
    List<DriveCloudImage> incoming, {
    bool usedIncremental = false,
  }) {
    final existingById = {for (final item in _cloudImages) item.id: item};
    final incomingIds = <String>{};
    final merged = <DriveCloudImage>[];
    var added = 0;
    var updated = 0;

    for (final img in incoming) {
      incomingIds.add(img.id);
      final old = existingById[img.id];
      if (old == null) {
        merged.add(img);
        added++;
      } else if (old.sameRemoteState(img)) {
        // Keep the existing instance (preserving stable thumbnailLink & meta)
        // unless it had no thumbnailLink before and now has one.
        if ((old.thumbnailLink == null || old.thumbnailLink!.isEmpty) &&
            (img.thumbnailLink != null && img.thumbnailLink!.isNotEmpty)) {
          merged.add(old.copyWith(thumbnailLink: img.thumbnailLink));
        } else {
          merged.add(old);
        }
      } else {
        _evictThumbFor(old);
        merged.add(img);
        updated++;
      }
    }

    var removed = 0;
    for (final old in _cloudImages) {
      if (!incomingIds.contains(old.id)) {
        _evictThumbFor(old);
        removed++;
      }
    }

    final result = CloudGalleryRefreshResult(
      added: added,
      updated: updated,
      removed: removed,
      usedIncremental: usedIncremental,
    );
    if (result.hasChanges || _cloudImages.length != merged.length) {
      _cloudImages = merged;
    }
    return result;
  }

  Future<CloudGalleryRefreshResult>? _cloudRefresh;

  Future<CloudGalleryRefreshResult> refreshCloudImages({
    bool silent = false,
  }) async {
    if (_disposed || !_drive.isConnected) {
      return const CloudGalleryRefreshResult();
    }
    // Startup, gallery navigation and a manual refresh can request the same
    // scan. All callers wait for the listing and persistence to finish.
    var pending = _cloudRefresh;
    if (pending == null) {
      final completer = Completer<CloudGalleryRefreshResult>();
      _cloudRefresh = pending = completer.future;
      completer.complete(_refreshCloudImages(silent: silent));
    }
    try {
      return await pending;
    } catch (_) {
      if (!silent) rethrow;
      return const CloudGalleryRefreshResult();
    }
  }

  Future<CloudGalleryRefreshResult> _refreshCloudImages({
    required bool silent,
  }) async {
    final session = _driveImageArchive;
    final shouldShowSpinner = !silent || _cloudImages.isEmpty;
    _isLoadingCloudImages = true;
    var changedAnything = false;
    try {
      if (shouldShowSpinner) notifyListeners();
      final version = _cloudDeleteVersion;
      final res = await _driveService.listCloudImages(config: _drive);
      if (_disposed ||
          version != _cloudDeleteVersion ||
          !_acceptDriveToken(res.updatedConfig)) {
        return const CloudGalleryRefreshResult();
      }
      _removedCloudIds.removeAll(res.images.map((img) => img.id));
      final diff = _mergeCloudImagesDiff(res.images);
      _cloudChangesPageToken = _driveService.lastChangesStartPageToken;
      _lastCloudCheckAt = DateTime.now();
      final reconciled = _reconcileGalleryImageCollectionKeys();
      changedAnything = diff.hasChanges || reconciled;
      if (changedAnything) {
        await _persist();
      }
      return diff;
    } catch (e) {
      if (!_disposed && session == _driveImageArchive) {
        _driveStatusMessage = e.toString();
      }
      rethrow;
    } finally {
      if (session == _driveImageArchive) {
        _cloudRefresh = null;
        _isLoadingCloudImages = false;
        if (!_disposed && (shouldShowSpinner || changedAnything)) {
          notifyListeners();
        }
      }
    }
  }

  /// Lightweight auto-detection for Google Drive gallery updates using the
  /// Drive Changes API: only touches added/modified/removed items and leaves
  /// all unchanged thumbnails untouched without reloading.
  Future<CloudGalleryRefreshResult> checkCloudImagesForUpdates({
    bool silent = true,
    bool force = false,
  }) async {
    if (_disposed || !_drive.isConnected || _isCheckingCloudUpdates) {
      return const CloudGalleryRefreshResult();
    }
    if (_isLoadingCloudImages) return refreshCloudImages(silent: silent);
    final now = DateTime.now();
    if (!force &&
        _lastCloudCheckAt != null &&
        now.difference(_lastCloudCheckAt!) < const Duration(seconds: 10)) {
      return const CloudGalleryRefreshResult(usedIncremental: true);
    }

    final pageToken = _cloudChangesPageToken;
    if (_cloudImages.isEmpty || pageToken == null || pageToken.isEmpty) {
      return refreshCloudImages(silent: silent);
    }

    final session = _driveImageArchive;
    _isCheckingCloudUpdates = true;
    if (!silent) notifyListeners();
    try {
      final version = _cloudDeleteVersion;
      final delta = await _driveService.listDriveChanges(
        config: _drive,
        pageToken: pageToken,
      );
      if (_disposed ||
          version != _cloudDeleteVersion ||
          !_acceptDriveToken(delta.updatedConfig)) {
        return const CloudGalleryRefreshResult(usedIncremental: true);
      }
      if (delta.changes.isEmpty) {
        _cloudChangesPageToken = delta.newStartPageToken;
        _lastCloudCheckAt = DateTime.now();
        return const CloudGalleryRefreshResult(usedIncremental: true);
      }

      final folderPaths = _driveService.lastFolderPathsById;
      var needsFullDiffScan = false;
      final byId = {for (final img in _cloudImages) img.id: img};
      var added = 0;
      var updated = 0;
      var removed = 0;

      for (final ch in delta.changes) {
        // Deleted folders may be reported with just their ID.
        if (ch.isFolder || folderPaths.containsKey(ch.fileId)) {
          // A folder inside our tree may have been created, renamed, or trashed.
          if (folderPaths.containsKey(ch.fileId) ||
              ch.parents.any(folderPaths.containsKey)) {
            needsFullDiffScan = true;
            break;
          }
          continue;
        }

        if (ch.removed || ch.trashed) {
          final old = byId.remove(ch.fileId);
          if (old != null) {
            _evictThumbFor(old);
            removed++;
          }
          continue;
        }

        if (!ch.isSupportedImage) continue;

        final matchedParent = ch.parents
            .where(folderPaths.containsKey)
            .firstOrNull;
        if (matchedParent == null) {
          // Image might belong to a newly created subfolder not yet indexed.
          if (byId.containsKey(ch.fileId)) {
            // Moved out of our folder tree.
            final old = byId.remove(ch.fileId);
            if (old != null) {
              _evictThumbFor(old);
              removed++;
            }
          }
          continue;
        }

        final folderPath = folderPaths[matchedParent]!.isEmpty
            ? '根目录'
            : folderPaths[matchedParent]!;
        final nextImg = DriveCloudImage(
          id: ch.fileId,
          name: ch.name.isEmpty ? 'image.png' : ch.name,
          folderPath: folderPath,
          size: ch.size,
          sha256Checksum: ch.sha256Checksum,
          modifiedAt: ch.modifiedAt ?? DateTime.now(),
          thumbnailLink: ch.thumbnailLink,
          webViewLink: ch.webViewLink,
        );
        _removedCloudIds.remove(ch.fileId);
        final old = byId[ch.fileId];
        if (old == null) {
          byId[ch.fileId] = nextImg;
          added++;
        } else if (!old.sameRemoteState(nextImg)) {
          _evictThumbFor(old);
          byId[ch.fileId] = nextImg;
          updated++;
        }
      }

      if (needsFullDiffScan) {
        // A failed scan must trigger another full scan, not skip these changes.
        _cloudChangesPageToken = null;
        _isCheckingCloudUpdates = false;
        return await refreshCloudImages(silent: silent);
      }

      _cloudChangesPageToken = delta.newStartPageToken;
      _lastCloudCheckAt = DateTime.now();
      final result = CloudGalleryRefreshResult(
        added: added,
        updated: updated,
        removed: removed,
        usedIncremental: true,
      );
      if (result.hasChanges) {
        final nextList = byId.values.toList()
          ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
        _cloudImages = nextList;
        _reconcileGalleryImageCollectionKeys();
        await _persist();
        if (!_disposed) notifyListeners();
      }
      return result;
    } catch (e) {
      if (session != _driveImageArchive) {
        return const CloudGalleryRefreshResult();
      }
      // Token expired or Changes API unavailable -> fall back to diff-merged scan.
      _cloudChangesPageToken = null;
      _isCheckingCloudUpdates = false;
      return await refreshCloudImages(silent: silent);
    } finally {
      if (session == _driveImageArchive) {
        _isCheckingCloudUpdates = false;
        if (!silent && !_disposed) notifyListeners();
      }
    }
  }

  Future<Uint8List?> loadCloudImageBytes(DriveCloudImage img) =>
      loadCloudImageBytesById(img.id);

  Future<Uint8List?> loadCloudImageBytesById(String id) {
    if (_disposed || _removedCloudIds.contains(id)) return Future.value();
    final cached = _cloudImageCache[id];
    if (cached != null) return Future.value(cached);
    if (!_drive.isConnected) return Future.value();
    // Opening a preview can already have started the download when the user
    // chooses Copy. All callers should receive the same original image.
    final pending = _cloudDownloads[id];
    if (pending != null) return pending;
    late final Future<Uint8List?> download;
    download = _downloadCloudOriginal(id).whenComplete(() {
      if (_cloudDownloads[id] != download) return;
      _cloudDownloads.remove(id);
      if (!_disposed) notifyListeners();
    });
    _cloudDownloads[id] = download;
    notifyListeners();
    return download;
  }

  Future<Uint8List?> _downloadCloudOriginal(String id) async {
    final session = _driveImageArchive;
    try {
      final res = await _driveService.downloadFileBytes(
        config: _drive,
        fileId: id,
      );
      if (_disposed ||
          session != _driveImageArchive ||
          !_acceptDriveToken(res.updatedConfig) ||
          _removedCloudIds.contains(id)) {
        return null;
      }
      _cloudImageCache[id] = res.bytes;
      _trimCloudImageCache();
      // Parse PNG metadata off the UI isolate so large PNGs never drop frames.
      final parsed = await compute(PngMetadataParser.tryParse, res.bytes);
      if (_disposed ||
          session != _driveImageArchive ||
          _removedCloudIds.contains(id)) {
        return null;
      }
      if (parsed != null) {
        final idx = _cloudImages.indexWhere((e) => e.id == id);
        if (idx >= 0) {
          final updated = List<DriveCloudImage>.from(_cloudImages);
          updated[idx] = updated[idx].copyWith(meta: parsed);
          _cloudImages = updated;
        }
      }
      return res.bytes;
    } catch (_) {
      return null;
    }
  }

  Future<DriveImageSave> _saveCloudImage(
    DriveImageArchive session,
    String root,
    DriveCloudImage img,
  ) async {
    void checkSession() {
      if (_disposed ||
          !_drive.isConnected ||
          session != _driveImageArchive ||
          root != effectiveSaveRootDir ||
          _removedCloudIds.contains(img.id)) {
        throw GoogleDriveException(
          strings.t(
            '账号、存图目录或图片已变化，请刷新画廊后重试。',
            'Account, save folder or image changed. Refresh the gallery and retry.',
          ),
        );
      }
    }

    checkSession();
    try {
      return await session.save(
        root: root,
        image: img,
        zh: strings.zh,
        checkSession: checkSession,
        download: () async {
          // Join previews already in progress. A batch does not need a PNG
          // metadata parse and a UI rebuild for every downloaded original.
          final cached =
              _cloudImageCache[img.id] ?? await _cloudDownloads[img.id];
          checkSession();
          if (cached != null) return cached;
          final res = await _driveService.downloadFileBytes(
            config: _drive,
            fileId: img.id,
          );
          checkSession();
          if (!_acceptDriveToken(res.updatedConfig)) {
            throw GoogleDriveException(
              strings.t(
                'Drive 账号已变化，请重试。',
                'Drive account changed. Please retry.',
              ),
            );
          }
          return res.bytes;
        },
      );
    } on GoogleDriveException {
      // Never reuse a partial preview for the retry.
      if (session == _driveImageArchive) _cloudImageCache.remove(img.id);
      rethrow;
    }
  }

  Future<String> downloadCloudImageToLocal(DriveCloudImage img) async {
    final root = effectiveSaveRootDir;
    if (root.isEmpty) {
      throw const GoogleDriveException('请先在设置中配置本地存图根目录');
    }
    final saved = await _saveCloudImage(_driveImageArchive, root, img);
    if (!_disposed && saved.created) unawaited(refreshGallery());
    return saved.path;
  }

  bool isCurrentDrive(GoogleDriveConfig start) {
    final now = drive;
    return !_disposed &&
        start.isConnected &&
        now.isConnected &&
        now.rootFolderId == start.rootFolderId &&
        now.clientId == start.clientId &&
        now.accountEmail == start.accountEmail;
  }

  /// Snapshot and de-duplicate the selection. Continue on per-file failures,
  /// but never carry a deletion over to a new Drive connection.
  Future<Set<String>> trashCloudImages(Iterable<DriveCloudImage> images) async {
    final start = drive;
    final grant = _anonymousGrant;
    final targets = {for (final image in images) image.id: image};
    final removed = <String>{};
    for (final image in targets.values) {
      if (!isCurrentDrive(start) ||
          (start.accountEmail.trim().isEmpty && grant != _anonymousGrant)) {
        break;
      }
      try {
        await deleteCloudImage(image);
        removed.add(image.id);
      } catch (_) {
        // Leave failed items selected for retry.
      }
    }
    return removed;
  }

  Future<void> deleteCloudImage(DriveCloudImage img, {bool permanent = false}) {
    if (!permanent && _removedCloudIds.contains(img.id)) return Future.value();
    return _cloudDeletes.putIfAbsent(
      img.id,
      () => _deleteCloudImage(img, permanent).whenComplete(() {
        _cloudDeletes.remove(img.id);
      }),
    );
  }

  Future<void> _deleteCloudImage(DriveCloudImage img, bool permanent) async {
    if (!_drive.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    final updated = await _driveService.deleteFile(
      config: _drive,
      fileId: img.id,
      permanent: permanent,
    );
    if (_disposed) return;
    _removedCloudIds.add(img.id);
    _cloudDeleteVersion++;
    _favoriteImagePaths.remove('cloud:${img.id}');
    if (!_acceptDriveToken(updated)) {
      await _persist();
      return;
    }
    _cloudImages = _cloudImages.where((e) => e.id != img.id).toList();
    _evictThumbFor(img);
    _driveStatusMessage = permanent
        ? strings.t(
            '已从 Google Drive 永久删除：${img.name}',
            'Permanently deleted from Google Drive: ${img.name}',
          )
        : strings.t(
            '已将云端图片移入 Google Drive 回收站：${img.name}',
            'Moved to Google Drive Trash: ${img.name}',
          );
    notifyListeners();
    await _persist();
  }

  Future<int> syncCloudImagesToLocal({int limit = 40}) async {
    if (_disposed ||
        !_drive.isConnected ||
        _isSyncingCloudImages ||
        limit <= 0) {
      return 0;
    }
    final session = _driveImageArchive;
    final root = effectiveSaveRootDir;
    if (root.isEmpty) {
      throw const GoogleDriveException('请先在设置中配置本地存图根目录');
    }
    _isSyncingCloudImages = true;
    notifyListeners();
    var downloaded = 0;
    try {
      if (_cloudImages.isEmpty || _isLoadingCloudImages) {
        await refreshCloudImages();
      }
      // Count new downloads, not positions in the listing. Later runs can
      // continue past an already downloaded batch without touching its files.
      final images = _cloudImages;
      _reportDriveProgress(galleryTotal: images.length);
      for (final (index, img) in images.indexed) {
        if (downloaded >= limit || _disposed || session != _driveImageArchive) {
          break;
        }
        _reportDriveProgress(galleryChecked: index + 1);
        if (_removedCloudIds.contains(img.id)) continue;
        final saved = await _saveCloudImage(session, root, img);
        if (!saved.created) continue;
        downloaded++;
        _reportDriveProgress(galleryDownloaded: downloaded);
      }
      if (!_disposed && session == _driveImageArchive) {
        _driveStatusMessage = downloaded > 0
            ? (strings.zh
                  ? '已从 Google Drive 下载 $downloaded 张图片到本地画廊'
                  : 'Downloaded $downloaded images from Drive.')
            : (strings.zh
                  ? '云端图片均已保存在本地'
                  : 'All Drive images are already saved locally.');
      }
      return downloaded;
    } finally {
      try {
        if (!_disposed && downloaded > 0) await refreshGallery();
      } finally {
        _isSyncingCloudImages = false;
        _reportDriveProgress();
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<void> _uploadPngToDriveInBackground(
    String relativePath,
    GeneratedImageResult item,
    _GeneratedCopies copies,
  ) async {
    if (_disposed) return;
    final config = _drive;
    final bytes = item.bytes;
    _pendingDriveUploads++;
    _reportDriveProgress(uploadStarted: true);
    if (!_disposed) notifyListeners();
    try {
      final res = await _driveService.uploadPng(
        config: config,
        relativePath: relativePath,
        bytes: bytes,
      );
      if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(res.fileId) ||
          res.fileId == 'null') {
        throw const GoogleDriveException('Invalid upload receipt');
      }
      copies.receipt = DriveCloudImage(
        id: res.fileId,
        name: res.fileName,
        folderPath: p.dirname(relativePath) == '.'
            ? ''
            : p.dirname(relativePath),
        size: bytes.length,
        modifiedAt: item.createdAt,
      );
      if (_disposed ||
          copies.owner != _uploadOwner ||
          !_acceptDriveToken(res.updatedConfig) ||
          _removedCloudIds.contains(res.fileId)) {
        return;
      }
      if (_cloudImageCache.length >= 24) {
        _cloudImageCache.remove(_cloudImageCache.keys.first);
      }
      _cloudImageCache[res.fileId] = bytes;
      _driveStatusMessage = '已直传 Google Drive：${res.fileName}';
      await _persist();
      unawaited(checkCloudImagesForUpdates(silent: true, force: true));
    } catch (e) {
      copies.uploadUnconfirmed = copies.receipt == null;
      if (copies.owner == _uploadOwner) _driveStatusMessage = 'Drive 上传失败：$e';
    } finally {
      _pendingDriveUploads = max(0, _pendingDriveUploads - 1);
      _reportDriveProgress();
      if (!_disposed) notifyListeners();
    }
  }

  // Cloud image operations can finish after a settings change or disconnect.
  // Only copy credentials from their results, never stale sync preferences.
  bool _acceptDriveToken(GoogleDriveConfig result) {
    if (!_drive.isConnected ||
        result.rootFolderId != _drive.rootFolderId ||
        result.accountEmail != _drive.accountEmail ||
        result.clientId != _drive.clientId) {
      return false;
    }
    if (result.tokenExpiresAtMs > _drive.tokenExpiresAtMs) {
      _drive = _drive.copyWith(
        accessToken: result.accessToken,
        tokenExpiresAtMs: result.tokenExpiresAtMs,
        grantedScope: result.grantedScope,
      );
    }
    return true;
  }

  AppPersistedState _syncState() => AppPersistedState(
    drive: _drive,
    workflow: _drive.syncConfig ? _workflow : const WorkflowPreferences(),
    generationDefaults: _drive.syncConfig
        ? _generationDefaults
        : const GenerationDefaults(),
    archive: _archive,
    snippets: _drive.syncConfig ? List.of(_snippets) : const [],
    categories: _drive.syncConfig ? List.of(_categories) : const [],
    deletedCategoryNames: _drive.syncConfig
        ? Set.of(_deletedCategoryNames)
        : const {},
    deletedCategoryTimestamps: _drive.syncConfig
        ? Map<String, int>.from(_deletedCategoryTimestamps)
        : const {},
    categoryUpdatedAt: _drive.syncConfig
        ? Map<String, int>.from(_categoryUpdatedAt)
        : const {},
    deletedSnippetIds: _drive.syncConfig
        ? Map<String, int>.from(_deletedSnippetIds)
        : const {},
    deletedPresetIds: _drive.syncConfig
        ? Map<String, int>.from(_deletedPresetIds)
        : const {},
    deletedStoryIds: _drive.syncConfig
        ? Map<String, int>.from(_deletedStoryIds)
        : const {},
    deletedGalleryCollectionIds: _drive.syncConfig
        ? Map<String, int>.from(_deletedGalleryCollectionIds)
        : const {},
    presets: _drive.syncConfig ? List.of(_presets) : const [],
    stories: _drive.syncConfig ? List.of(_stories) : const [],
    galleryCollections: _drive.syncConfig
        ? List.of(_galleryCollections)
        : const [],
    galleryImageCollections: _drive.syncConfig
        ? {
            for (final e in _galleryImageCollections.entries)
              e.key: List<String>.from(e.value),
          }
        : const {},
    galleryImageCollectionsUpdatedAt: _drive.syncConfig
        ? Map<String, int>.from(_galleryImageCollectionsUpdatedAt)
        : const {},
    usageEvents: _drive.syncStats ? List.of(_usageEvents) : const [],
    storyEvents: _drive.syncStats ? List.of(_storyEvents) : const [],
  );

  bool _sameSyncSession(GoogleDriveConfig start) =>
      !_disposed &&
      _drive.isConnected &&
      start.rootFolderId == _drive.rootFolderId &&
      start.deviceId == _drive.deviceId &&
      start.accountEmail == _drive.accountEmail &&
      start.clientId == _drive.clientId &&
      start.syncConfig == _drive.syncConfig &&
      start.syncStats == _drive.syncStats &&
      start.conflictPolicy == _drive.conflictPolicy;

  static const _volatileTimestampKeys = {
    'updatedAt',
    'updatedAtMs',
    'orderUpdatedAtMs',
    'metadataUpdatedAtMs',
    'coverUpdatedAtMs',
  };

  static Object? _stripVolatileTimestamps(Object? node) {
    if (node is Map) {
      return {
        for (final entry in node.entries)
          if (!_volatileTimestampKeys.contains(entry.key))
            entry.key: _stripVolatileTimestamps(entry.value),
      };
    }
    if (node is List) {
      return [for (final item in node) _stripVolatileTimestamps(item)];
    }
    return node;
  }

  String _computeSyncContentHash([AppPersistedState? state]) {
    final normalized = _stripVolatileTimestamps(
      jsonDecode(_syncContents(state ?? _syncState())),
    );
    return sha256.convert(utf8.encode(jsonEncode(normalized))).toString();
  }

  static int _maxRemoteUpdatedAt(List<String> payloads) {
    var maxTs = 0;
    for (final raw in payloads) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final ts = decoded['updatedAt'] ?? decoded['exportedAt'];
          final value = ts is int
              ? ts
              : int.tryParse(ts?.toString() ?? '') ?? 0;
          if (value > maxTs) maxTs = value;
        }
      } catch (_) {}
    }
    return maxTs;
  }

  static String _syncContents(AppPersistedState state) => jsonEncode([
    state.workflow.toJson(),
    state.generationDefaults.toJson(),
    state.presets,
    state.snippets,
    state.categories,
    state.deletedCategoryNames.toList()..sort(),
    state.deletedCategoryTimestamps,
    state.categoryUpdatedAt,
    state.deletedSnippetIds,
    state.deletedPresetIds,
    state.deletedStoryIds,
    state.deletedGalleryCollectionIds,
    state.stories,
    state.galleryCollections,
    state.galleryImageCollections,
    state.galleryImageCollectionsUpdatedAt,
    state.usageEvents,
    state.storyEvents,
  ]);

  void _applyDriveConfiguration(AppPersistedState next) {
    _workflow = next.workflow;
    _generationDefaults = next.generationDefaults;
    _presets = List.of(next.presets);
    _validatePresetFilter();
    _snippets = List.of(next.snippets);
    _categories = List.of(next.categories);
    _deletedCategoryNames
      ..clear()
      ..addAll(next.deletedCategoryNames);
    _deletedCategoryTimestamps = Map.of(next.deletedCategoryTimestamps);
    _categoryUpdatedAt = Map.of(next.categoryUpdatedAt);
    _pinCharacterCategory();
    _deletedSnippetIds = Map.of(next.deletedSnippetIds);
    _deletedPresetIds = Map.of(next.deletedPresetIds);
    _deletedStoryIds = Map.of(next.deletedStoryIds);
    _deletedGalleryCollectionIds = Map.of(next.deletedGalleryCollectionIds);
    final oldStory = _stories.where((s) => s.id == _activeStoryId).firstOrNull;
    _stories = List.of(next.stories);
    if (_stories.isEmpty) {
      _stories = _fallbackStories();
    }
    if (!_stories.any((s) => s.id == _activeStoryId)) {
      _activeStoryId = _stories.first.id;
    }
    if (oldStory?.id != _activeStoryId ||
        oldStory?.updatedAtMs != activeStory.updatedAtMs ||
        oldStory?.title != activeStory.title ||
        oldStory?.memory != activeStory.memory ||
        oldStory?.authorsNote != activeStory.authorsNote ||
        oldStory?.content != activeStory.content) {
      _clearStoryUndoHistory();
      _storyContentVersion++;
    }
    _galleryCollections = List.of(next.galleryCollections);
    _galleryImageCollections = {
      for (final e in next.galleryImageCollections.entries)
        e.key: List<String>.of(e.value),
    };
    _galleryImageCollectionsUpdatedAt = Map.of(
      next.galleryImageCollectionsUpdatedAt,
    );
    _reconcileGalleryImageCollectionKeys();
  }

  List<StoryDocument> _fallbackStories() {
    final defaults = StorageService.defaultStarterStories();
    if (!_deletedStoryIds.containsKey(defaults.first.id)) return defaults;
    final now = DateTime.now().millisecondsSinceEpoch;
    return [
      StoryDocument(
        id: _uuid.v4(),
        title: strings.zh ? '新故事' : 'New story',
        createdAtMs: now,
        updatedAtMs: now,
      ),
    ];
  }

  Future<List<DriveHistoryEntry>> listDriveHistory() =>
      _driveHistory.list(_drive);

  Future<void> restoreDriveHistory(DriveHistoryEntry entry) async {
    final start = _drive;
    final epoch = _driveSyncEpoch;
    if (!_sameSyncSession(start) ||
        !start.syncConfig ||
        _isConnectingDrive ||
        _isSyncingDrive ||
        _isMigratingDrive ||
        _isGeneratingStory) {
      throw GoogleDriveException(
        strings.zh ? '请开启配置同步，并在当前操作结束后重试。' : 'Enable configuration sync and wait for pending operations to finish.',
      );
    }
    _isSyncingDrive = true;
    _reportDriveProgress(phase: DriveSyncPhase.restoring);
    if (!_disposed) notifyListeners();
    try {
      final local = _syncState();
      final baseline = _syncContents(local);
      final raw = await _driveHistory.read(start, entry);
      final restored = restoreDriveConfiguration(local, raw, _storage);
      _reportDriveProgress(phase: DriveSyncPhase.backingUp);
      await _driveHistory.record(
        start,
        _storage.buildPortableBackupJson(local),
        beforeSync: true,
      );
      if (epoch != _driveSyncEpoch ||
          !_sameSyncSession(start) ||
          _isGeneratingStory ||
          _syncContents(_syncState()) != baseline) {
        throw GoogleDriveException(
          strings.zh
              ? '本地数据或账号已变化，请重新选择版本。'
              : 'The account or library changed. Select the version again.',
        );
      }
      // Keep the published baseline. Restoring a version is a new local edit,
      // never a silent rewind of the remote snapshot.
      _reportDriveProgress(phase: DriveSyncPhase.saving);
      _drive = _drive.copyWith(
        autoSync: false,
        conflictPolicy: DriveConflictPolicy.ask,
      );
      _driveConfigDirty = true;
      _restartDriveSyncTimer();
      _applyDriveConfiguration(restored);
      await _persist(reportFailure: true, trackDirty: false);
      _lastKnownLocalContentHash = _computeSyncContentHash();
      if (_disposed || epoch != _driveSyncEpoch) return;
      _recordDriveSyncIssue(null);
      _driveStatusMessage = strings.zh
          ? '已恢复本机版本并暂停自动同步。检查后点击「立即同步 Drive」发布更改。'
          : 'Restored locally. Auto-sync is paused. Review and use Sync Now to publish.';
    } finally {
      _isSyncingDrive = false;
      _reportDriveProgress();
      if (!_disposed) notifyListeners();
    }
  }

  Future<DriveSyncResult> syncGoogleDriveNow({
    bool silent = false,
    bool skipUploadIfUnchanged = false,
    Future<DriveConflictPolicy?> Function(int count)? resolveConflicts,
    Future<Map<String, DriveConflictPolicy>?> Function(
      List<DriveConflict> details,
    )?
    resolveDetails,
  }) async {
    const skipped = DriveSyncResult(
      pulledPresets: 0,
      pulledSnippets: 0,
      pulledEvents: 0,
      uploadedSnapshot: false,
      remoteFileCount: 0,
    );
    if (!_drive.isConnected) {
      throw const GoogleDriveException('尚未连接 Google Drive');
    }
    if (_disposed ||
        _isSyncingDrive ||
        _inFlightDriveSync != null ||
        _isMigratingDrive ||
        (!_drive.syncConfig && !_drive.syncStats)) {
      return skipped;
    }
    final start = _drive;
    final epoch = _driveSyncEpoch;
    final lockCompleter = Completer<DriveSyncResult>();
    _inFlightDriveSync = lockCompleter.future;
    _isSyncingDrive = true;
    var finalResult = skipped;
    if (!silent) _driveStatusMessage = null;
    _reportDriveProgress(phase: DriveSyncPhase.reading);
    if (!_disposed) notifyListeners();

    // A successful write may assign the device ID for the first time.
    bool canReport() => !_disposed && epoch == _driveSyncEpoch;
    bool sameSession() => canReport() && _sameSyncSession(start);
    try {
      var batch = await _driveService.readSyncSnapshots(config: start);
      if (!sameSession() || !_acceptDriveToken(batch.updatedConfig)) {
        return skipped;
      }
      _reportDriveProgress(phase: DriveSyncPhase.merging);
      if (start.syncConfig) {
        _reconcileGalleryImageCollectionKeys();
        flushStoryEdits?.call();
      }
      final local = _syncState();
      final remoteUpdatedAt = _maxRemoteUpdatedAt(batch.remotePayloads);
      final plan = DriveSyncPlan(
        _storage,
        batch.remotePayloads,
        baseline: start.syncBaseline,
        strict: true,
      );
      var policy = start.conflictPolicy;
      var result = plan.resolve(local, policy);
      if (policy == DriveConflictPolicy.ask && result.conflicts > 0) {
        Map<String, DriveConflictPolicy>? choices;
        if (!silent && (resolveDetails != null || resolveConflicts != null)) {
          _reportDriveProgress(phase: DriveSyncPhase.reviewing);
          if (resolveDetails != null) {
            choices = await resolveDetails(result.details);
          } else {
            final choice = await resolveConflicts?.call(result.conflicts);
            if (choice != null) {
              choices = {for (final d in result.details) d.key: choice};
            }
          }
        }
        if (!sameSession()) return skipped;
        final selections = choices ?? const <String, DriveConflictPolicy>{};
        final unresolved = result.details.where(
          (d) =>
              selections[d.key] == null ||
              selections[d.key] == DriveConflictPolicy.ask,
        );
        if (selections.isEmpty || unresolved.isNotEmpty) {
          _recordDriveSyncIssue(
            DriveSyncIssue.conflict,
            config: unresolved.any((d) => !_isUsageRevision(d.key)),
            stats: unresolved.any((d) => _isUsageRevision(d.key)),
          );
          _driveStatusMessage = strings.zh
              ? '同步已暂停，发现 ${result.conflicts} 项冲突。点击「立即同步 Drive」选择处理方式。'
              : 'Sync paused for ${result.conflicts} conflicts. Choose Sync Now to resolve them.';
          return skipped;
        }
        final decisions = selections.values.toSet();
        _reportDriveProgress(phase: DriveSyncPhase.merging);
        policy = decisions.length == 1
            ? decisions.single
            : DriveConflictPolicy.merge;
        result = plan.resolve(
          local,
          policy,
          conflictsOnly: true,
          choices: selections,
        );
        // A review can stay open for minutes. Never apply a decision to a
        // different revision that arrived while the user was reading it.
        _reportDriveProgress(phase: DriveSyncPhase.rechecking);
        final latest = await _driveService.readSyncSnapshots(config: _drive);
        if (!sameSession() || !_acceptDriveToken(latest.updatedConfig)) {
          return skipped;
        }
        if (batch.fileId != latest.fileId ||
            batch.updatedConfig.ownConfigDigest !=
                latest.updatedConfig.ownConfigDigest ||
            batch.updatedConfig.ownBooksDigest !=
                latest.updatedConfig.ownBooksDigest ||
            !listEquals(batch.remotePayloads, latest.remotePayloads)) {
          _recordDriveSyncIssue(DriveSyncIssue.retry);
          _driveStatusMessage = strings.zh ? '核对期间云端数据发生了变化，尚未写入。请重新同步后再确认。' : 'Drive changed during review. Nothing was written. Sync again to review the new version.';
          return skipped;
        }
        batch = latest;
      }
      // Do not overwrite edits made while the dialog or upload was in flight.
      final baseline = _syncContents(local);
      final baselineHash = _computeSyncContentHash(local);
      bool unchanged() {
        if (!sameSession()) return false;
        if (start.syncConfig) flushStoryEdits?.call();
        if (_syncContents(_syncState()) == baseline) return true;
        _recordDriveSyncIssue(DriveSyncIssue.retry);
        _driveStatusMessage = strings.zh
            ? '同步期间本地数据有变化，已保留本地修改，请重新同步。'
            : 'Local edits were preserved. Please sync again.';
        return false;
      }

      if (!unchanged()) return skipped;
      final next = result.state;
      final nextContents = _syncContents(next);
      final remoteChangedLocal = nextContents != baseline;
      final count = batch.remotePayloads.length;

      // On startup / silent pull: when merged state matches local state and
      // local content hash equals the last synced snapshot, skip uploading.
      if (skipUploadIfUnchanged &&
          !remoteChangedLocal &&
          batch.fileId != null &&
          baselineHash == start.lastSyncedContentHash &&
          remoteUpdatedAt <= start.lastSyncedUpdatedAtMs &&
          driveSyncIssue == null) {
        _drive = _drive.copyWith(
          deviceId: batch.updatedConfig.deviceId,
          configFileId: batch.updatedConfig.configFileId.isNotEmpty
              ? batch.updatedConfig.configFileId
              : batch.fileId!,
          booksFileId: batch.updatedConfig.booksFileId,
          ownConfigDigest: batch.updatedConfig.ownConfigDigest,
          ownBooksDigest: batch.updatedConfig.ownBooksDigest,
        );
        _lastKnownLocalContentHash = baselineHash;
        _driveConfigDirty = false;
        await _persist(trackDirty: false);
        finalResult = DriveSyncResult(
          pulledPresets: result.presets,
          pulledSnippets: result.snippets,
          pulledEvents: result.events,
          pulledStories: result.stories,
          pulledGalleryCollections: result.galleryCollections,
          uploadedSnapshot: false,
          remoteFileCount: count,
        );
        return finalResult;
      }

      var historyAvailable = true;
      if (start.syncConfig && remoteChangedLocal) {
        _reportDriveProgress(phase: DriveSyncPhase.backingUp);
        try {
          await _driveHistory.record(
            start,
            _storage.buildPortableBackupJson(local),
            beforeSync: true,
          );
        } catch (_) {
          historyAvailable = false;
        }
        if (!unchanged()) return skipped;
      }
      // A restored or stale instance must not publish over a newer
      // generation. Flush pending edits and verify the file revision first.
      await _persist(reportFailure: true, trackDirty: false);
      if (!unchanged()) return skipped;
      final missingImages = start.syncConfig
          ? await _syncStoryPictures(next.stories, start)
          : 0;
      if (!unchanged()) return skipped;
      final syncedHash = _computeSyncContentHash(next);
      _reportDriveProgress(phase: DriveSyncPhase.writing);
      final payload = _storage.buildPortableBackupJson(next);
      final saved = await _driveService.writeSyncSnapshot(
        config: _drive.copyWith(
          deviceId: batch.updatedConfig.deviceId,
          configFileId: batch.updatedConfig.configFileId,
          booksFileId: batch.updatedConfig.booksFileId,
          ownConfigDigest: batch.updatedConfig.ownConfigDigest,
          ownBooksDigest: batch.updatedConfig.ownBooksDigest,
        ),
        fileId: batch.fileId,
        localPayloadJson: payload,
      );
      if (!unchanged() || !_acceptDriveToken(saved)) return skipped;
      _reportDriveProgress(phase: DriveSyncPhase.saving);
      if (start.syncConfig) _applyDriveConfiguration(next);
      if (start.syncStats) {
        _usageEvents = next.usageEvents;
        _storyEvents = next.storyEvents;
      }
      final syncedUpdatedAt = _maxInt(
        _maxInt(remoteUpdatedAt, _localConfigUpdatedAtMs),
        saved.lastSyncAtMs,
      );
      _drive = _drive.copyWith(
        deviceId: saved.deviceId,
        configFileId: saved.configFileId,
        booksFileId: saved.booksFileId,
        lastSyncAtMs: saved.lastSyncAtMs,
        lastSyncedContentHash: syncedHash,
        lastSyncedUpdatedAtMs: syncedUpdatedAt,
        ownConfigDigest: saved.ownConfigDigest,
        ownConfigScope: saved.ownConfigScope,
        ownBooksDigest: saved.ownBooksDigest,
        syncBaseline: {
          if (!start.syncConfig || !start.syncStats)
            for (final entry in start.syncBaseline.entries)
              if (_isUsageRevision(entry.key)
                  ? !start.syncStats
                  : !start.syncConfig)
                entry.key: entry.value,
          ...plan.syncedRevisionDigests(next),
        },
        resolvedConflictHash: '',
      );
      _lastKnownLocalContentHash = syncedHash;
      _driveConfigDirty = false;
      final dedupNote = result.deduplicatedCount > 0
          ? (strings.zh
                ? ' · 已自动清理 ${result.deduplicatedCount} 条重复项'
                : ' · Cleaned ${result.deduplicatedCount} duplicate(s)')
          : '';
      _driveStatusMessage = count == 0 && !_drive.hasAppDataScope
          ? (strings.zh
                ? '未读取到历史同步文件，请重新授权以启用隐藏配置目录（appDataFolder）'
                : 'Re-authorize to enable hidden appDataFolder sync.')
          : (strings.zh
                ? 'Drive 同步完成（$count 份云端快照 · 预设 ${result.presets} / 词块 ${result.snippets} / 故事 ${result.stories} / 统计 ${result.events}$dedupNote）'
                : 'Drive synced ($count snapshots, ${result.presets} presets, ${result.snippets} snippets, ${result.stories} stories, ${result.events} events$dedupNote)');
      await _persist(reportFailure: true, trackDirty: false);
      if (start.syncConfig) {
        try {
          await _driveHistory.record(start, payload, beforeSync: false);
        } catch (_) {
          historyAvailable = false;
        }
      }
      if (canReport()) {
        if (missingImages > 0) {
          _recordDriveSyncIssue(DriveSyncIssue.missingImages, stats: false);
          _driveStatusMessage = strings.zh
              ? '正文已同步。$missingImages 张故事图片暂不可用，请检查原图或网络后重新同步。'
              : 'Text synced. $missingImages story images unavailable. Check the originals or connection and sync again.';
        } else if (!historyAvailable) {
          _recordDriveSyncIssue(DriveSyncIssue.history, stats: false);
          _driveStatusMessage = strings.zh
              ? 'Drive 同步成功，但未能完整保存本机同步历史。'
              : 'Drive synced, but local history could not be fully saved.';
        } else {
          _recordDriveSyncIssue(null);
        }
      }
      finalResult = DriveSyncResult(
        pulledPresets: result.presets,
        pulledSnippets: result.snippets,
        pulledEvents: result.events,
        pulledStories: result.stories,
        pulledGalleryCollections: result.galleryCollections,
        uploadedSnapshot: true,
        remoteFileCount: count,
      );
      return finalResult;
    } catch (e) {
      if (canReport()) {
        _recordDriveSyncIssue(DriveSyncIssue.failed);
        _driveStatusMessage = e.toString();
      }
      if (!silent) rethrow;
      return skipped;
    } finally {
      _isSyncingDrive = false;
      _inFlightDriveSync = null;
      _reportDriveProgress();
      if (!_disposed) notifyListeners();
      lockCompleter.complete(finalResult);
      final followUp =
          _pendingDebouncedUploadAfterSync ||
          (_driveConfigDirty &&
              _driveConfigIssue != DriveSyncIssue.conflict &&
              _driveStatsIssue != DriveSyncIssue.conflict &&
              _driveConfigIssue != DriveSyncIssue.failed &&
              _driveStatsIssue != DriveSyncIssue.failed &&
              _driveConfigIssue != DriveSyncIssue.retry &&
              _driveStatsIssue != DriveSyncIssue.retry);
      _pendingDebouncedUploadAfterSync = false;
      if (followUp && !_disposed && _drive.autoSync) {
        _scheduleDebouncedDriveUpload();
      }
    }
  }

  Future<void> refreshGallery() async {
    final root = effectiveSaveRootDir;
    final version = ++_galleryScanVersion;
    if (root.isEmpty) {
      _isScanningGallery = false;
      return;
    }
    _isScanningGallery = true;
    notifyListeners();
    try {
      final items = await _archiveService.scanGallery(
        rootDir: root,
        favoritePaths: _favoriteImagePaths
            .where((key) => !key.startsWith('cloud:'))
            .toSet(),
      );
      if (_disposed || version != _galleryScanVersion) return;
      _galleryItems = items
          .map((i) => i.copyWith(isFavorite: isFavoriteImage(i.path)))
          .toList();
      if (_reconcileGalleryImageCollectionKeys()) {
        unawaited(_persist());
      }
    } catch (_) {
      if (version == _galleryScanVersion && !await Directory(root).exists()) {
        _galleryItems = [];
      }
    } finally {
      if (!_disposed && version == _galleryScanVersion) {
        _isScanningGallery = false;
        notifyListeners();
      }
    }
  }

  /// Lazily loads & caches PNG metadata for a specific gallery item on demand.
  Future<void> ensureGalleryMetaLoaded(String path) async {
    final idx = _galleryItems.indexWhere((i) => i.path == path);
    if (idx < 0 || _galleryItems[idx].meta != null) return;
    final parsed = await _archiveService.loadMetadataLazy(path);
    if (_disposed || parsed == null) return;
    final latestIdx = _galleryItems.indexWhere((i) => i.path == path);
    if (latestIdx < 0) return;
    _galleryItems[latestIdx] = _galleryItems[latestIdx].copyWith(meta: parsed);
    _notifyIfAlive();
  }

  bool isFavoriteImage(String path) =>
      _favoriteImagePaths.contains(ImageArchiveService.favoriteKey(path));

  bool isCloudFavorite(DriveCloudImage image) =>
      _favoriteImagePaths.contains('cloud:${image.id}');

  void favoriteCloudImages(Iterable<String> fileIds) {
    setFavoriteImagesBatch([
      for (final id in fileIds)
        if (!_removedCloudIds.contains(id)) 'cloud:$id',
    ], true);
  }

  void toggleCloudFavorite(DriveCloudImage image) {
    if (!_removedCloudIds.contains(image.id)) {
      toggleFavoriteImage('cloud:${image.id}');
    }
  }

  void toggleFavoriteImage(String path) {
    setFavoriteImagesBatch([path], !isFavoriteImage(path));
  }

  static bool _isUsageRevision(String key) {
    final record = key.startsWith('peer/') ? key.substring(5) : key;
    return record.startsWith('usage/') || record.startsWith('storyUsage/');
  }

  // ---- Gallery Collections & Unified Local/Drive Classification ----

  int _deduplicateLocalState({bool persistIfChanged = true}) {
    var removed = 0;
    final snRes = SyncDedupHelper.deduplicateSnippets(
      _snippets,
      existingDeletedIds: _deletedSnippetIds,
    );
    if (snRes.removedCount > 0) {
      _snippets = snRes.snippets;
      _deletedSnippetIds = snRes.deletedIds;
      removed += snRes.removedCount;
    }

    final prRes = SyncDedupHelper.deduplicatePresets(
      _presets,
      existingDeletedIds: _deletedPresetIds,
    );
    if (prRes.removedCount > 0) {
      _presets = prRes.presets;
      _validatePresetFilter();
      _deletedPresetIds = prRes.deletedIds;
      removed += prRes.removedCount;
    }

    final gcRes = SyncDedupHelper.deduplicateGalleryCollections(
      _galleryCollections,
      imageCollections: _galleryImageCollections,
      existingDeletedIds: _deletedGalleryCollectionIds,
    );
    if (gcRes.removedCount > 0) {
      _galleryCollections = gcRes.collections;
      _galleryImageCollections = gcRes.imageCollections;
      _deletedGalleryCollectionIds = gcRes.deletedIds;
      removed += gcRes.removedCount;
    }

    final migratedKeys = _reconcileGalleryImageCollectionKeys();
    if (persistIfChanged && (removed > 0 || migratedKeys)) {
      notifyListeners();
      unawaited(_persist());
    }
    return removed;
  }

  /// Cleans up duplicate snippets, presets, and gallery albums locally and
  /// records tombstones so duplicates are also removed on Drive peers.
  int deduplicateLocalLibrary() => _deduplicateLocalState();

  String _computeLocalKey(String fullPath, String root) {
    if (root.isNotEmpty) {
      final rel = p.relative(fullPath, from: root).replaceAll(r'\', '/');
      if (!rel.startsWith('..') && !p.isAbsolute(rel)) {
        final unified = SyncDedupHelper.galleryPathKeyFromRelative(rel);
        if (unified.isNotEmpty) return unified;
      }
    }
    return 'local:${fullPath.replaceAll(r'\', '/')}';
  }

  String _computeCloudKey(DriveCloudImage img) {
    final unified = SyncDedupHelper.galleryPathKeyForCloud(
      folderPath: img.folderPath,
      fileName: img.name,
    );
    return unified.isNotEmpty ? unified : 'cloud:${img.id}';
  }

  /// Lazily rebuilds O(1) lookup maps ONLY when gallery items, cloud images,
  /// root save dir, or album assignment maps actually changed. Eliminates
  /// O(N²) per-frame scans during gallery rendering and scrolling.
  void _ensureGalleryIndex() {
    final root = effectiveSaveRootDir;
    if (_indexedRootDir == root &&
        identical(_indexedLocalItems, _galleryItems) &&
        identical(_indexedCloudImages, _cloudImages) &&
        identical(_indexedCollections, _galleryCollections) &&
        identical(_indexedImageMap, _galleryImageCollections) &&
        identical(_indexedImageTsMap, _galleryImageCollectionsUpdatedAt)) {
      return;
    }
    _indexedRootDir = root;
    _indexedLocalItems = _galleryItems;
    _indexedCloudImages = _cloudImages;
    _indexedCollections = _galleryCollections;
    _indexedImageMap = _galleryImageCollections;
    _indexedImageTsMap = _galleryImageCollectionsUpdatedAt;

    final localKeyByPath = <String, String>{};
    final localByKey = <String, GalleryItem>{};
    final localByNameSize = <String, GalleryItem>{};
    for (final item in _galleryItems) {
      final k = _computeLocalKey(item.path, root);
      localKeyByPath[item.path] = k;
      localByKey.putIfAbsent(k, () => item);
      if (item.fileSize > 0) {
        localByNameSize.putIfAbsent(
          '${item.fileName}|${item.fileSize}',
          () => item,
        );
      }
    }

    final cloudKeyById = <String, String>{};
    final cloudById = <String, DriveCloudImage>{};
    final cloudByKey = <String, DriveCloudImage>{};
    final cloudByNameSize = <String, DriveCloudImage>{};
    for (final img in _cloudImages) {
      final k = _computeCloudKey(img);
      cloudKeyById[img.id] = k;
      cloudById[img.id] = img;
      cloudByKey.putIfAbsent(k, () => img);
      if (img.size > 0) {
        cloudByNameSize.putIfAbsent('${img.name}|${img.size}', () => img);
      }
    }

    _localKeyByPath = localKeyByPath;
    _cloudKeyById = cloudKeyById;
    _cloudById = cloudById;
    _cloudByKey = cloudByKey;
    _localByKey = localByKey;
    _cloudByNameSize = cloudByNameSize;
    _localByNameSize = localByNameSize;

    final validIds = _galleryCollections.map((c) => c.id).toSet();
    if (validIds.isEmpty || _galleryImageCollections.isEmpty) {
      _effectiveCollectionsByKey = const {};
      return;
    }

    final effective = <String, List<String>>{};
    final candidateKeys = <String>{
      ..._galleryImageCollections.keys,
      ...localKeyByPath.values,
      ...cloudKeyById.values,
    };
    for (final key in candidateKeys) {
      final cluster = _resolveGalleryKeyClusterIndexed(key);
      var bestTs = -1;
      List<String>? bestCols;
      final unionCols = <String>{};
      for (final k in cluster.linkedKeys) {
        final cols = _galleryImageCollections[k];
        final ts = _galleryImageCollectionsUpdatedAt[k] ?? 0;
        if (ts > bestTs && (cols != null || ts > 0)) {
          bestTs = ts;
          bestCols = cols ?? const [];
        }
        if (cols != null) unionCols.addAll(cols);
      }
      final raw = bestTs > 0 ? (bestCols ?? const <String>[]) : unionCols;
      if (raw.isEmpty) continue;
      final filtered = raw
          .where(validIds.contains)
          .toSet()
          .toList(growable: false);
      if (filtered.isNotEmpty) {
        effective[key] = filtered;
      }
    }
    _effectiveCollectionsByKey = effective;
  }

  /// Unified gallery key for a local file path (O(1) cached lookup).
  String galleryKeyForLocalPath(String fullPath) {
    _ensureGalleryIndex();
    return _localKeyByPath[fullPath] ??
        _computeLocalKey(fullPath, effectiveSaveRootDir);
  }

  String galleryKeyForCloudImage(DriveCloudImage img) {
    _ensureGalleryIndex();
    return _cloudKeyById[img.id] ?? _computeCloudKey(img);
  }

  String galleryKeyForCloudId(String fileId) {
    _ensureGalleryIndex();
    return _cloudKeyById[fileId] ?? 'cloud:$fileId';
  }

  /// O(1) indexed cluster resolution using precomputed maps.
  ({String canonical, Set<String> linkedKeys}) _resolveGalleryKeyClusterIndexed(
    String rawKey,
  ) {
    var canonical = SyncDedupHelper.normalizeGalleryImageKey(rawKey);
    final linked = <String>{if (canonical.isNotEmpty) canonical};
    if (rawKey.trim().isNotEmpty) linked.add(rawKey.trim());

    DriveCloudImage? matchedCloud;
    GalleryItem? matchedLocal;

    if (rawKey.startsWith('cloud:')) {
      final cid = rawKey.substring(6);
      matchedCloud = _cloudById[cid];
      if (matchedCloud != null) {
        canonical = _cloudKeyById[cid] ?? _computeCloudKey(matchedCloud);
        linked.add(canonical);
      }
    } else if (canonical.startsWith('path:')) {
      matchedCloud = _cloudByKey[canonical];
      matchedLocal = _localByKey[canonical];
    }

    if (matchedCloud != null) {
      linked.add('cloud:${matchedCloud.id}');
      if (matchedLocal == null && matchedCloud.size > 0) {
        matchedLocal =
            _localByNameSize['${matchedCloud.name}|${matchedCloud.size}'];
      }
    }
    if (matchedLocal != null) {
      final localKey =
          _localKeyByPath[matchedLocal.path] ??
          _computeLocalKey(matchedLocal.path, _indexedRootDir);
      linked.add(localKey);
      if (matchedCloud == null && matchedLocal.fileSize > 0) {
        matchedCloud =
            _cloudByNameSize['${matchedLocal.fileName}|${matchedLocal.fileSize}'];
      }
      if (matchedCloud != null) {
        linked.add('cloud:${matchedCloud.id}');
        linked.add(
          _cloudKeyById[matchedCloud.id] ?? _computeCloudKey(matchedCloud),
        );
      }
    }

    return (canonical: canonical, linkedKeys: linked);
  }

  ({String canonical, Set<String> linkedKeys}) _resolveGalleryKeyCluster(
    String rawKey,
  ) {
    _ensureGalleryIndex();
    return _resolveGalleryKeyClusterIndexed(rawKey);
  }

  /// Migrates legacy `local:<rel>` and `cloud:<fileId>` map entries into
  /// unified `path:<rel>` keys whenever local or Drive image lists load.
  bool _reconcileGalleryImageCollectionKeys() {
    var changed = false;
    final nextMap = <String, List<String>>{};
    final nextTs = <String, int>{};

    void absorb(String targetKey, List<String> cols, int ts) {
      final existingTs = nextTs[targetKey] ?? 0;
      final existingCols = nextMap[targetKey];
      if (existingCols == null) {
        nextMap[targetKey] = cols.toSet().toList()..sort();
        if (ts > 0) nextTs[targetKey] = ts;
        return;
      }
      if (ts > existingTs) {
        nextMap[targetKey] = cols.toSet().toList()..sort();
        nextTs[targetKey] = ts;
      } else if (ts == existingTs) {
        nextMap[targetKey] = <String>{...existingCols, ...cols}.toList()
          ..sort();
      }
    }

    final cloudById = {for (final img in _cloudImages) img.id: img};
    final allKeys = <String>{
      ..._galleryImageCollections.keys,
      ..._galleryImageCollectionsUpdatedAt.keys,
    };

    for (final rawKey in allKeys) {
      var targetKey = SyncDedupHelper.normalizeGalleryImageKey(rawKey);
      if (targetKey.startsWith('cloud:')) {
        final img = cloudById[targetKey.substring(6)];
        if (img != null) {
          targetKey = galleryKeyForCloudImage(img);
        }
      }
      if (targetKey.isEmpty) continue;
      if (targetKey != rawKey) changed = true;
      final cols = _galleryImageCollections[rawKey] ?? const <String>[];
      final ts = _galleryImageCollectionsUpdatedAt[rawKey] ?? 0;
      if (cols.isEmpty && ts == 0) continue;
      absorb(targetKey, cols, ts);
    }

    // Mirror classifications between cross-folder local <-> cloud pairs that
    // match by exact (fileName, fileSize).
    if (_galleryItems.isNotEmpty && _cloudImages.isNotEmpty) {
      final cloudByNameSize = <String, DriveCloudImage>{};
      for (final img in _cloudImages) {
        if (img.size > 0) {
          cloudByNameSize['${img.name}|${img.size}'] = img;
        }
      }
      for (final localItem in _galleryItems) {
        if (localItem.fileSize <= 0) continue;
        final cloud =
            cloudByNameSize['${localItem.fileName}|${localItem.fileSize}'];
        if (cloud == null) continue;
        final localKey = galleryKeyForLocalPath(localItem.path);
        final cloudKey = galleryKeyForCloudImage(cloud);
        if (localKey == cloudKey) continue;
        final hasLocal = nextMap.containsKey(localKey);
        final hasCloud = nextMap.containsKey(cloudKey);
        if (!hasLocal && !hasCloud) continue;
        final localTs = nextTs[localKey] ?? 0;
        final cloudTs = nextTs[cloudKey] ?? 0;
        final localCols = nextMap[localKey] ?? const <String>[];
        final cloudCols = nextMap[cloudKey] ?? const <String>[];
        final List<String> resolvedCols;
        final int resolvedTs;
        if (localTs > cloudTs) {
          resolvedCols = localCols;
          resolvedTs = localTs;
        } else if (cloudTs > localTs) {
          resolvedCols = cloudCols;
          resolvedTs = cloudTs;
        } else {
          resolvedCols = <String>{...localCols, ...cloudCols}.toList()..sort();
          resolvedTs = localTs;
        }
        if (jsonEncode(nextMap[localKey]) != jsonEncode(resolvedCols) ||
            jsonEncode(nextMap[cloudKey]) != jsonEncode(resolvedCols)) {
          nextMap[localKey] = List<String>.from(resolvedCols);
          nextMap[cloudKey] = List<String>.from(resolvedCols);
          if (resolvedTs > 0) {
            nextTs[localKey] = resolvedTs;
            nextTs[cloudKey] = resolvedTs;
          }
          changed = true;
        }
      }
    }

    if (changed) {
      _galleryImageCollections = nextMap;
      _galleryImageCollectionsUpdatedAt = nextTs;
    }
    return changed;
  }

  List<String> collectionIdsForImageKey(String key) {
    _ensureGalleryIndex();
    final direct = _effectiveCollectionsByKey[key];
    if (direct != null) return direct;
    final norm = SyncDedupHelper.normalizeGalleryImageKey(key);
    if (norm != key) {
      final normHit = _effectiveCollectionsByKey[norm];
      if (normHit != null) return normHit;
    }
    if (key.startsWith('cloud:')) {
      final mapped = _cloudKeyById[key.substring(6)];
      if (mapped != null) {
        return _effectiveCollectionsByKey[mapped] ?? const [];
      }
    }
    return const [];
  }

  GalleryCollection upsertGalleryCollection(GalleryCollection collection) {
    final existing = _galleryCollections
        .where((c) => c.id == collection.id)
        .firstOrNull;
    final now = _nextEdit(
      existing != null
          ? max(existing.updatedAtMs, collection.updatedAtMs)
          : collection.updatedAtMs,
    );
    final cleanName = collection.name.trim();
    final resolved = collection.copyWith(
      id: collection.id.isEmpty ? _uuid.v4() : collection.id,
      name: cleanName.isEmpty
          ? (strings.zh ? '未命名分类' : 'Untitled Album')
          : cleanName,
      createdAtMs: collection.createdAtMs == 0 ? now : collection.createdAtMs,
      updatedAtMs: now,
    );
    _deletedGalleryCollectionIds.remove(resolved.id);
    final idx = _galleryCollections.indexWhere((c) => c.id == resolved.id);
    if (idx >= 0) {
      final list = List<GalleryCollection>.from(_galleryCollections);
      list[idx] = resolved;
      _galleryCollections = list;
    } else {
      _galleryCollections = [..._galleryCollections, resolved];
    }
    notifyListeners();
    unawaited(_persist());
    return resolved;
  }

  void deleteGalleryCollection(String id) {
    final existing = _galleryCollections.where((c) => c.id == id).firstOrNull;
    if (existing == null) return;
    final now = _nextEdit(existing.updatedAtMs);
    _deletedGalleryCollectionIds[id] = now;
    _galleryCollections = _galleryCollections.where((c) => c.id != id).toList();
    final nextMap = <String, List<String>>{};
    final nextTs = Map<String, int>.from(_galleryImageCollectionsUpdatedAt);
    for (final entry in _galleryImageCollections.entries) {
      final had = entry.value.contains(id);
      final remaining = entry.value.where((cid) => cid != id).toList();
      if (remaining.isNotEmpty) {
        nextMap[entry.key] = remaining;
        if (had) nextTs[entry.key] = _nextEdit(nextTs[entry.key]);
      } else if (had) {
        nextMap[entry.key] = const [];
        nextTs[entry.key] = _nextEdit(nextTs[entry.key]);
      } else if ((nextTs[entry.key] ?? 0) > 0) {
        nextMap[entry.key] = const [];
      }
    }
    _galleryImageCollections = nextMap;
    _galleryImageCollectionsUpdatedAt = nextTs;
    notifyListeners();
    unawaited(_persist());
  }

  void _writeImageCollectionsForKey(
    Map<String, List<String>> map,
    Map<String, int> tsMap,
    String rawKey,
    List<String> updatedCols,
    int now,
  ) {
    final cluster = _resolveGalleryKeyCluster(rawKey);
    final sorted = updatedCols.toSet().toList()..sort();
    // Write to all canonical `path:` keys in the cluster (usually just 1, or 2
    // if local and Drive copies live in different subfolders), and clean up
    // obsolete `local:` / `cloud:` alias keys.
    final pathTargets = cluster.linkedKeys
        .where((k) => k.startsWith('path:'))
        .toSet();
    final writeTargets = pathTargets.isNotEmpty
        ? pathTargets
        : {cluster.canonical};
    var stamp = now;
    for (final k in cluster.linkedKeys) {
      stamp = max(stamp, _nextEdit(tsMap[k]));
      if (!writeTargets.contains(k)) {
        map.remove(k);
        tsMap.remove(k);
      }
    }
    for (final target in writeTargets) {
      map[target] = List<String>.from(sorted);
      tsMap[target] = stamp;
    }
  }

  void toggleImageCollection(String imageKey, String collectionId) {
    if (!_galleryCollections.any((c) => c.id == collectionId)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final current = List<String>.from(collectionIdsForImageKey(imageKey));
    if (current.contains(collectionId)) {
      current.remove(collectionId);
    } else {
      current.add(collectionId);
    }
    final nextMap = Map<String, List<String>>.from(_galleryImageCollections);
    final nextTs = Map<String, int>.from(_galleryImageCollectionsUpdatedAt);
    _writeImageCollectionsForKey(nextMap, nextTs, imageKey, current, now);
    _galleryImageCollections = nextMap;
    _galleryImageCollectionsUpdatedAt = nextTs;
    notifyListeners();
    unawaited(_persist());
  }

  void assignImagesToCollection(
    Iterable<String> imageKeys,
    String collectionId, {
    bool replaceExisting = false,
  }) {
    if (!_galleryCollections.any((c) => c.id == collectionId)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextMap = Map<String, List<String>>.from(_galleryImageCollections);
    final nextTs = Map<String, int>.from(_galleryImageCollectionsUpdatedAt);
    var changed = false;
    for (final key in imageKeys) {
      final cur = replaceExisting
          ? <String>[collectionId]
          : <String>{...collectionIdsForImageKey(key), collectionId}.toList();
      _writeImageCollectionsForKey(nextMap, nextTs, key, cur, now);
      changed = true;
    }
    if (!changed) return;
    _galleryImageCollections = nextMap;
    _galleryImageCollectionsUpdatedAt = nextTs;
    notifyListeners();
    unawaited(_persist());
  }

  void removeImagesFromCollection(
    Iterable<String> imageKeys,
    String collectionId,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final nextMap = Map<String, List<String>>.from(_galleryImageCollections);
    final nextTs = Map<String, int>.from(_galleryImageCollectionsUpdatedAt);
    var changed = false;
    for (final key in imageKeys) {
      final cur = collectionIdsForImageKey(key);
      if (!cur.contains(collectionId)) continue;
      final remaining = cur.where((c) => c != collectionId).toList();
      _writeImageCollectionsForKey(nextMap, nextTs, key, remaining, now);
      changed = true;
    }
    if (!changed) return;
    _galleryImageCollections = nextMap;
    _galleryImageCollectionsUpdatedAt = nextTs;
    notifyListeners();
    unawaited(_persist());
  }

  void setFavoriteImagesBatch(Iterable<String> paths, bool favorite) {
    final targetPaths = paths.toSet();
    if (targetPaths.isEmpty) return;
    final keys = targetPaths.map(ImageArchiveService.favoriteKey);
    if (favorite) {
      _favoriteImagePaths.addAll(keys);
    } else {
      _favoriteImagePaths.removeAll(keys);
    }
    _galleryItems = _galleryItems
        .map(
          (item) => targetPaths.contains(item.path)
              ? item.copyWith(isFavorite: favorite)
              : item,
        )
        .toList();
    notifyListeners();
    unawaited(_persist());
  }

  Future<int> deleteGalleryImagesBatch(Iterable<String> paths) async {
    final targets = paths.toSet();
    if (targets.isEmpty) return 0;
    return _withStoryImagesPreserved(
      targets,
      () => _deleteGalleryFiles(targets),
    );
  }

  Future<int> _deleteGalleryFiles(Set<String> targets) async {
    var deleted = 0;
    final deletedPaths = <String>{};
    final nextMap = Map<String, List<String>>.from(_galleryImageCollections);
    final cloudKeys = _cloudImages.map(galleryKeyForCloudImage).toSet();
    try {
      for (final path in targets) {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
        deletedPaths.add(path);
        _forgetGeneratedPath(path);
        _favoriteImagePaths.remove(ImageArchiveService.favoriteKey(path));
        final key = galleryKeyForLocalPath(path);
        final keepForCloud =
            _drive.isConnected &&
            (_cloudImages.isEmpty || cloudKeys.contains(key));
        if (!keepForCloud) {
          nextMap.remove(key);
        }
        deleted++;
      }
    } finally {
      if (deletedPaths.isNotEmpty) {
        _galleryImageCollections = nextMap;
        _galleryItems = _galleryItems
            .where((i) => !deletedPaths.contains(i.path))
            .toList();
        _notifyIfAlive();
        unawaited(_persist());
      }
    }
    return deleted;
  }

  Future<void> deleteGalleryImage(String path) async {
    await deleteGalleryImagesBatch([path]);
  }

  // ---- Portable Backup & Migration ----

  String exportBackupJson() {
    flushStoryEdits?.call();
    return _storage.buildPortableBackupJson(
      AppPersistedState(
        workflow: _workflow,
        generationDefaults: _generationDefaults,
        themePreset: _themePreset,
        language: _language,
        sidebarExpanded: _sidebarExpanded,
        archive: _archive,
        snippets: _snippets,
        categories: _categories,
        deletedCategoryTimestamps: _deletedCategoryTimestamps,
        categoryUpdatedAt: _categoryUpdatedAt,
        deletedSnippetIds: _deletedSnippetIds,
        deletedPresetIds: _deletedPresetIds,
        deletedGalleryCollectionIds: _deletedGalleryCollectionIds,
        presets: _presets,
        galleryCollections: _galleryCollections,
        galleryImageCollections: _galleryImageCollections,
        galleryImageCollectionsUpdatedAt: _galleryImageCollectionsUpdatedAt,
        usageEvents: _usageEvents,
      ),
    );
  }

  String exportStoriesJson() {
    flushStoryEdits?.call();
    return _storage.buildPortableBackupJson(
      AppPersistedState(
        stories: _stories,
        deletedStoryIds: _deletedStoryIds,
        storyEvents: _storyEvents,
      ),
      storiesOnly: true,
    );
  }

  List<StoryDocument> _storyConflicts(List<StoryDocument> incoming) {
    final local = {for (final s in _stories) s.id: s};
    return [
      for (final story in incoming)
        if (local.containsKey(story.id) &&
            jsonEncode(local[story.id]!.toPortableJson()) !=
                jsonEncode(story.toPortableJson()))
          story,
    ];
  }

  List<String> backupStoryConflicts(String rawJson) {
    flushStoryEdits?.call();
    return _storyConflicts(_storage.parseBackupJson(rawJson).stories)
        .map((s) => s.title)
        .toList();
  }

  BackupImportSummary importBackupJson(
    String rawJson, {
    bool copyConflictingStories = false,
  }) {
    flushStoryEdits?.call();
    final parsed = _storage.parseBackupJson(rawJson);
    // Manual import only adds missing IDs. Restoring a locally deleted item
    // is a new edit so a peer's copy of our old deletion cannot remove it.
    ({List<T> items, Map<String, int> deleted}) importMissing<T>(
      List<T> local,
      List<T> incoming,
      Map<String, int> tombstones,
      String Function(T) id,
      int? Function(T) updated,
      T Function(T, int) stamp,
    ) {
      final seen = local.map(id).toSet();
      final items = [...local];
      final deleted = Map.of(tombstones);
      for (final item in incoming) {
        final key = id(item);
        if (!seen.add(key)) continue;
        final removedAt = deleted.remove(key);
        items.add(
          removedAt == null
              ? item
              : stamp(item, _nextEdit(max(removedAt, updated(item) ?? 0))),
        );
      }
      return (items: items, deleted: deleted);
    }

    // Carry deletion evidence to a new device without applying destructive
    // changes to live data during a manual, additive import.
    Map<String, int> mergeMarks(
      Map<String, int> local,
      Map<String, int> incoming,
      Iterable<String> active,
    ) {
      final result = Map.of(local);
      final live = active.toSet();
      for (final e in incoming.entries) {
        if (!live.contains(e.key) && e.value > (result[e.key] ?? 0)) {
          result[e.key] = e.value;
        }
      }
      return result;
    }

    final mergedStories = importMissing(
      _stories,
      [
        ...parsed.stories,
        if (copyConflictingStories)
          for (final story in _storyConflicts(parsed.stories))
            story.copyWith(
              id: _uuid.v4(),
              title: strings.zh
                  ? '${story.title}（备份）'
                  : '${story.title} (Backup)',
              updatedAtMs: _nextEdit(story.updatedAtMs),
            ),
      ],
      _deletedStoryIds,
      (s) => s.id,
      (s) => s.updatedAtMs,
      (s, t) => s.copyWith(
        updatedAtMs: t,
        priorDeletionMs: max(s.priorDeletionMs, _deletedStoryIds[s.id] ?? 0),
      ),
    );
    final storyEventMap = {for (final e in _storyEvents) e.id: e};
    for (final e in parsed.storyEvents) {
      storyEventMap.putIfAbsent(e.id, () => e);
    }

    void applyStories() {
      _stories = mergedStories.items;
      _deletedStoryIds = mergeMarks(
        mergedStories.deleted,
        parsed.deletedStoryIds,
        _stories.map((s) => s.id),
      );
      _storyEvents = storyEventMap.values.toList()
        ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
      _storyContentVersion++;
    }

    if (parsed.summary.sourceKind == 'novelai-stories') {
      applyStories();
      notifyListeners();
      unawaited(_persist());
      return parsed.summary;
    }
    _workflow = WorkflowPreferences.latest(_workflow, parsed.workflow);
    if (parsed.generationDefaults.updatedAt > _generationDefaults.updatedAt) {
      _generationDefaults = parsed.generationDefaults;
    }

    final mergedPresets = importMissing(
      _presets,
      parsed.presets,
      _deletedPresetIds,
      (p) => p.id,
      (p) => p.updatedAt,
      (p, t) => p.copyWith(updatedAt: t),
    );
    final mergedSnippets = importMissing(
      _snippets,
      parsed.snippets,
      _deletedSnippetIds,
      (s) => s.id,
      (s) => s.updatedAt,
      (s, t) => s.copyWith(updatedAt: t),
    );

    final dedupedSnippets = SyncDedupHelper.deduplicateSnippets(
      mergedSnippets.items,
      existingDeletedIds: mergedSnippets.deleted,
    );
    final dedupedPresets = SyncDedupHelper.deduplicatePresets(
      mergedPresets.items,
      existingDeletedIds: mergedPresets.deleted,
    );

    final mergedCats = SnippetTreeHelper.allCategories(
      dedupedSnippets.snippets,
      [..._categories, ...parsed.categories],
    );
    if (SnippetCategory.fixedNameFor(mergedCats) == SnippetCategory.roleName &&
        !_categoryUpdatedAt.containsKey(SnippetCategory.fixedCharacterName) &&
        !parsed.categoryUpdatedAt.containsKey(
          SnippetCategory.fixedCharacterName,
        )) {
      mergedCats.removeWhere(
        (c) => c.isUnusedStarter(dedupedSnippets.snippets),
      );
    }

    final mergedCols = importMissing(
      _galleryCollections,
      parsed.galleryCollections,
      _deletedGalleryCollectionIds,
      (g) => g.id,
      (g) => g.updatedAtMs,
      (g, t) => g.copyWith(updatedAtMs: t),
    );
    final mergedGalleryMap = <String, List<String>>{
      for (final e in _galleryImageCollections.entries)
        SyncDedupHelper.normalizeGalleryImageKey(e.key): List<String>.from(
          e.value,
        ),
    };
    final mergedGalleryTs = Map<String, int>.from(
      _galleryImageCollectionsUpdatedAt,
    );
    for (final e in parsed.galleryImageCollections.entries) {
      final normKey = SyncDedupHelper.normalizeGalleryImageKey(e.key);
      if (normKey.isEmpty) continue;
      final incomingTs = parsed.galleryImageCollectionsUpdatedAt[e.key] ?? 0;
      final existingTs = mergedGalleryTs[normKey] ?? 0;
      if (incomingTs > existingTs && incomingTs > 0) {
        mergedGalleryMap[normKey] = List<String>.from(e.value);
        mergedGalleryTs[normKey] = incomingTs;
      } else if (existingTs == 0) {
        final combined = <String>{
          ...(mergedGalleryMap[normKey] ?? const []),
          ...e.value,
        }.toList()..sort();
        if (combined.isNotEmpty) {
          mergedGalleryMap[normKey] = combined;
        }
      }
    }
    final dedupedGc = SyncDedupHelper.deduplicateGalleryCollections(
      mergedCols.items,
      imageCollections: mergedGalleryMap,
      existingDeletedIds: mergedCols.deleted,
    );

    final eventMap = {for (final e in _usageEvents) e.id: e};
    for (final e in parsed.events) {
      eventMap.putIfAbsent(e.id, () => e);
    }

    _presets = dedupedPresets.presets;
    _validatePresetFilter();
    _deletedPresetIds = mergeMarks(
      dedupedPresets.deletedIds,
      parsed.deletedPresetIds,
      _presets.map((p) => p.id),
    );
    _snippets = dedupedSnippets.snippets;
    _deletedSnippetIds = mergeMarks(
      dedupedSnippets.deletedIds,
      parsed.deletedSnippetIds,
      _snippets.map((s) => s.id),
    );
    final priorNames = _categories.map((c) => c.name).toSet();
    _categories = mergedCats;
    final activeNames = mergedCats.map((c) => c.name).toSet();
    for (final name in activeNames.difference(priorNames)) {
      final removedAt = _deletedCategoryTimestamps.remove(name);
      final updated = parsed.categoryUpdatedAt[name] ?? 0;
      if (removedAt != null || _deletedCategoryNames.contains(name)) {
        _categoryUpdatedAt[name] = _nextEdit(max(removedAt ?? 0, updated));
      } else if (updated > 0) {
        _categoryUpdatedAt[name] = updated;
      }
    }
    _deletedCategoryNames.removeAll(activeNames);
    _deletedCategoryTimestamps = mergeMarks(
      _deletedCategoryTimestamps,
      parsed.deletedCategoryTimestamps,
      activeNames,
    );
    _deletedCategoryNames.addAll(
      _deletedCategoryTimestamps.keys.where(
        (name) => !activeNames.contains(name),
      ),
    );
    _pinCharacterCategory();
    if (parsed.stories.isNotEmpty ||
        parsed.storyEvents.isNotEmpty ||
        parsed.deletedStoryIds.isNotEmpty) {
      applyStories();
    }
    _galleryCollections = dedupedGc.collections;
    _deletedGalleryCollectionIds = mergeMarks(
      dedupedGc.deletedIds,
      parsed.deletedGalleryCollectionIds,
      _galleryCollections.map((g) => g.id),
    );
    _galleryImageCollections = dedupedGc.imageCollections;
    _galleryImageCollectionsUpdatedAt = mergedGalleryTs;
    _reconcileGalleryImageCollectionKeys();
    _usageEvents = eventMap.values.toList()
      ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
    notifyListeners();
    unawaited(_persist());
    return parsed.summary;
  }
}
