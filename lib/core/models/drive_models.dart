import 'gallery_models.dart';

enum DriveConflictPolicy { ask, merge, local, remote }

/// A single unresolved pair shown in the sync dialog. A null side represents
/// a deletion. The comparison only includes portable record fields.
class DriveConflict {
  const DriveConflict({
    required this.key,
    required this.kind,
    required this.name,
    required this.local,
    required this.remote,
  });

  final String key;
  final String kind;
  final String name;
  final Map<String, dynamic>? local;
  final Map<String, dynamic>? remote;
}

class GoogleDriveConfig {
  const GoogleDriveConfig({
    this.clientId = '',
    this.clientSecret = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.tokenExpiresAtMs = 0,
    this.grantedScope = '',
    this.accountName = '',
    this.accountEmail = '',
    this.rootFolderId = '',
    this.rootFolderName = 'NovelAI',
    this.owner = '',
    this.deviceId = '',
    this.uploadImages = false,
    this.syncConfig = false,
    this.syncStats = false,
    this.autoSync = true,
    this.conflictPolicy = DriveConflictPolicy.ask,
    this.resolvedConflictHash = '',
    this.syncBaseline = const {},
    this.ownConfigDigest = '',
    this.ownConfigScope = '',
    this.ownBooksDigest = '',
    this.configFileId = '',
    this.booksFileId = '',
    this.lastSyncedContentHash = '',
    this.lastSyncedUpdatedAtMs = 0,
    this.lastSyncAtMs = 0,
  });

  final String clientId;
  final String clientSecret;
  final String accessToken;
  final String refreshToken;
  final int tokenExpiresAtMs;
  final String grantedScope;
  final String accountName;
  final String accountEmail;
  final String rootFolderId;
  final String rootFolderName;
  // Legacy field kept for JSON migration from v1.0.2~v1.0.4 (unused for binding).
  final String owner;
  String get folderPath =>
      rootFolderName.trim().isEmpty ? 'NovelAI' : rootFolderName.trim();
  final String deviceId;
  final bool uploadImages;
  final bool syncConfig;
  final bool syncStats;
  final bool autoSync;
  final DriveConflictPolicy conflictPolicy;
  final String resolvedConflictHash;

  /// Local-only record digests from the last completed configuration sync.
  /// These never enter a Drive snapshot or a portable backup.
  final Map<String, String> syncBaseline;
  // A restored local backup may share an ID with a newer cloud snapshot.
  // Only ignore our own files if their exact bytes were already accepted.
  final String ownConfigDigest;
  final String ownConfigScope;
  final String ownBooksDigest;

  /// Cached Drive `fileId`s inside `appDataFolder` so incremental updates can
  /// call `files.update` directly without listing the folder first.
  final String configFileId;
  final String booksFileId;

  /// Local-only SHA-256 hash and logical timestamp of the last synced payload.
  final String lastSyncedContentHash;
  final int lastSyncedUpdatedAtMs;
  final int lastSyncAtMs;

  bool get hasGrant => accessToken.isNotEmpty || refreshToken.isNotEmpty;
  bool get isConnected => hasGrant && rootFolderId.isNotEmpty;

  Set<String> get _grantedScopes =>
      grantedScope.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toSet();

  bool get hasAppDataScope =>
      _grantedScopes.contains('https://www.googleapis.com/auth/drive.appdata');

  bool get hasDriveFileScope =>
      _grantedScopes.contains('https://www.googleapis.com/auth/drive.file') ||
      _grantedScopes.contains('https://www.googleapis.com/auth/drive');

  bool get hasRequiredScopes => hasDriveFileScope && hasAppDataScope;

  /// Full `drive` scope allows reading existing Chrome extension folders,
  /// `nai-sync-v1-*.json` snapshots, and previously uploaded PNG images across
  /// different OAuth Client IDs.
  bool get hasFullDriveScope =>
      _grantedScopes.contains('https://www.googleapis.com/auth/drive');

  String get folderWebUrl => rootFolderId.isNotEmpty
      ? 'https://drive.google.com/drive/folders/$rootFolderId'
      : 'https://drive.google.com';

  GoogleDriveConfig copyWith({
    String? clientId,
    String? clientSecret,
    String? accessToken,
    String? refreshToken,
    int? tokenExpiresAtMs,
    String? grantedScope,
    String? accountName,
    String? accountEmail,
    String? rootFolderId,
    String? rootFolderName,
    String? owner,
    String? deviceId,
    bool? uploadImages,
    bool? syncConfig,
    bool? syncStats,
    bool? autoSync,
    DriveConflictPolicy? conflictPolicy,
    String? resolvedConflictHash,
    Map<String, String>? syncBaseline,
    String? ownConfigDigest,
    String? ownConfigScope,
    String? ownBooksDigest,
    String? configFileId,
    String? booksFileId,
    String? lastSyncedContentHash,
    int? lastSyncedUpdatedAtMs,
    int? lastSyncAtMs,
  }) {
    return GoogleDriveConfig(
      clientId: clientId ?? this.clientId,
      clientSecret: clientSecret ?? this.clientSecret,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      tokenExpiresAtMs: tokenExpiresAtMs ?? this.tokenExpiresAtMs,
      grantedScope: grantedScope ?? this.grantedScope,
      accountName: accountName ?? this.accountName,
      accountEmail: accountEmail ?? this.accountEmail,
      rootFolderId: rootFolderId ?? this.rootFolderId,
      rootFolderName: rootFolderName ?? this.rootFolderName,
      owner: owner ?? this.owner,
      deviceId: deviceId ?? this.deviceId,
      uploadImages: uploadImages ?? this.uploadImages,
      syncConfig: syncConfig ?? this.syncConfig,
      syncStats: syncStats ?? this.syncStats,
      autoSync: autoSync ?? this.autoSync,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
      resolvedConflictHash: resolvedConflictHash ?? this.resolvedConflictHash,
      syncBaseline: syncBaseline ?? this.syncBaseline,
      ownConfigDigest: ownConfigDigest ?? this.ownConfigDigest,
      ownConfigScope: ownConfigScope ?? this.ownConfigScope,
      ownBooksDigest: ownBooksDigest ?? this.ownBooksDigest,
      configFileId: configFileId ?? this.configFileId,
      booksFileId: booksFileId ?? this.booksFileId,
      lastSyncedContentHash:
          lastSyncedContentHash ?? this.lastSyncedContentHash,
      lastSyncedUpdatedAtMs:
          lastSyncedUpdatedAtMs ?? this.lastSyncedUpdatedAtMs,
      lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
    );
  }

  GoogleDriveConfig disconnected() {
    return copyWith(
      accessToken: '',
      refreshToken: '',
      tokenExpiresAtMs: 0,
      grantedScope: '',
      accountName: '',
      accountEmail: '',
      rootFolderId: '',
      owner: '',
      lastSyncAtMs: 0,
      resolvedConflictHash: '',
      syncBaseline: const {},
      ownConfigDigest: '',
      ownConfigScope: '',
      ownBooksDigest: '',
      configFileId: '',
      booksFileId: '',
      lastSyncedContentHash: '',
      lastSyncedUpdatedAtMs: 0,
      uploadImages: false,
      syncConfig: false,
      syncStats: false,
    );
  }

  Map<String, dynamic> toJson() => {
    'clientId': clientId,
    'clientSecret': clientSecret,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'tokenExpiresAtMs': tokenExpiresAtMs,
    'grantedScope': grantedScope,
    'accountName': accountName,
    'accountEmail': accountEmail,
    'rootFolderId': rootFolderId,
    'rootFolderName': rootFolderName,
    'owner': owner,
    'deviceId': deviceId,
    'uploadImages': uploadImages,
    'syncConfig': syncConfig,
    'syncStats': syncStats,
    'autoSync': autoSync,
    'conflictPolicy': conflictPolicy.name,
    'resolvedConflictHash': resolvedConflictHash,
    if (syncBaseline.isNotEmpty) 'syncBaseline': syncBaseline,
    if (ownConfigDigest.isNotEmpty) 'ownConfigDigest': ownConfigDigest,
    if (ownConfigScope.isNotEmpty) 'ownConfigScope': ownConfigScope,
    if (ownBooksDigest.isNotEmpty) 'ownBooksDigest': ownBooksDigest,
    if (configFileId.isNotEmpty) 'configFileId': configFileId,
    if (booksFileId.isNotEmpty) 'booksFileId': booksFileId,
    if (lastSyncedContentHash.isNotEmpty)
      'lastSyncedContentHash': lastSyncedContentHash,
    if (lastSyncedUpdatedAtMs > 0)
      'lastSyncedUpdatedAtMs': lastSyncedUpdatedAtMs,
    'lastSyncAtMs': lastSyncAtMs,
  };

  factory GoogleDriveConfig.fromJson(Map<String, dynamic> json) {
    return GoogleDriveConfig(
      clientId: (json['clientId'] ?? '').toString(),
      clientSecret: (json['clientSecret'] ?? '').toString(),
      accessToken: (json['accessToken'] ?? '').toString(),
      refreshToken: (json['refreshToken'] ?? '').toString(),
      tokenExpiresAtMs: (json['tokenExpiresAtMs'] as num?)?.toInt() ?? 0,
      grantedScope: (json['grantedScope'] ?? '').toString(),
      accountName: (json['accountName'] ?? '').toString(),
      accountEmail: (json['accountEmail'] ?? '').toString(),
      rootFolderId: (json['rootFolderId'] ?? '').toString(),
      rootFolderName: (json['rootFolderName'] ?? 'NovelAI').toString(),
      owner: (json['owner'] ?? '').toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      uploadImages: json['uploadImages'] == true,
      syncConfig: json['syncConfig'] == true,
      syncStats: json['syncStats'] == true,
      autoSync: json['autoSync'] != false,
      conflictPolicy: DriveConflictPolicy.values.firstWhere(
        (v) => v.name == json['conflictPolicy'],
        orElse: () => DriveConflictPolicy.ask,
      ),
      resolvedConflictHash: (json['resolvedConflictHash'] ?? '').toString(),
      ownConfigDigest: json['ownConfigDigest']?.toString() ?? '',
      ownConfigScope: json['ownConfigScope']?.toString() ?? '',
      ownBooksDigest: json['ownBooksDigest']?.toString() ?? '',
      configFileId: json['configFileId']?.toString() ?? '',
      booksFileId: json['booksFileId']?.toString() ?? '',
      lastSyncedContentHash: json['lastSyncedContentHash']?.toString() ?? '',
      lastSyncedUpdatedAtMs:
          (json['lastSyncedUpdatedAtMs'] as num?)?.toInt() ?? 0,
      syncBaseline: {
        if (json['syncBaseline'] is Map)
          for (final e in (json['syncBaseline'] as Map).entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String,
      },
      lastSyncAtMs: (json['lastSyncAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class DriveSyncResult {
  const DriveSyncResult({
    required this.pulledPresets,
    required this.pulledSnippets,
    required this.pulledEvents,
    this.pulledStories = 0,
    this.pulledGalleryCollections = 0,
    required this.uploadedSnapshot,
    required this.remoteFileCount,
  });

  final int pulledPresets;
  final int pulledSnippets;
  final int pulledEvents;
  final int pulledStories;
  final int pulledGalleryCollections;
  final bool uploadedSnapshot;
  final int remoteFileCount;
}

class DriveCloudImage {
  const DriveCloudImage({
    required this.id,
    required this.name,
    required this.folderPath,
    required this.size,
    required this.modifiedAt,
    this.sha256Checksum,
    this.thumbnailLink,
    this.webViewLink,
    this.meta,
  });

  final String id;
  final String name;
  final String folderPath;
  final int size;
  final DateTime modifiedAt;
  final String? sha256Checksum;
  final String? thumbnailLink;
  final String? webViewLink;
  final ParsedPngMeta? meta;

  String get thumbCacheKey => '${id}_${modifiedAt.millisecondsSinceEpoch}';

  bool sameRemoteState(DriveCloudImage other) =>
      id == other.id &&
      name == other.name &&
      folderPath == other.folderPath &&
      size == other.size &&
      sha256Checksum == other.sha256Checksum &&
      modifiedAt.millisecondsSinceEpoch ==
          other.modifiedAt.millisecondsSinceEpoch;

  DriveCloudImage copyWith({
    String? name,
    String? folderPath,
    int? size,
    DateTime? modifiedAt,
    String? thumbnailLink,
    String? webViewLink,
    ParsedPngMeta? meta,
  }) {
    return DriveCloudImage(
      id: id,
      name: name ?? this.name,
      folderPath: folderPath ?? this.folderPath,
      size: size ?? this.size,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      sha256Checksum: sha256Checksum,
      thumbnailLink: thumbnailLink ?? this.thumbnailLink,
      webViewLink: webViewLink ?? this.webViewLink,
      meta: meta ?? this.meta,
    );
  }
}

class DriveFileChange {
  const DriveFileChange({
    required this.fileId,
    required this.removed,
    this.trashed = false,
    this.mimeType = '',
    this.name = '',
    this.size = 0,
    this.sha256Checksum,
    this.modifiedAt,
    this.parents = const [],
    this.thumbnailLink,
    this.webViewLink,
  });

  final String fileId;
  final bool removed;
  final bool trashed;
  final String mimeType;
  final String name;
  final int size;
  final String? sha256Checksum;
  final DateTime? modifiedAt;
  final List<String> parents;
  final String? thumbnailLink;
  final String? webViewLink;

  bool get isFolder => mimeType == 'application/vnd.google-apps.folder';
  bool get isSupportedImage =>
      mimeType == 'image/png' ||
      mimeType == 'image/webp' ||
      mimeType == 'image/jpeg';
}

class CloudGalleryRefreshResult {
  const CloudGalleryRefreshResult({
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
    this.usedIncremental = false,
  });

  final int added;
  final int updated;
  final int removed;
  final bool usedIncremental;

  bool get hasChanges => added > 0 || updated > 0 || removed > 0;
}

class DriveLegacyFolder {
  const DriveLegacyFolder({
    required this.id,
    required this.name,
    required this.isDuplicateRoot,
    required this.itemCount,
  });

  final String id;
  final String name;
  final bool isDuplicateRoot;
  final int itemCount;
}

class DriveMigrationResult {
  const DriveMigrationResult({
    required this.migratedFolders,
    required this.movedFiles,
    required this.movedFolders,
    required this.mergedFolders,
    required this.trashedEmptyFolders,
    required this.updatedConfig,
  });

  final int migratedFolders;
  final int movedFiles;
  final int movedFolders;
  final int mergedFolders;
  final int trashedEmptyFolders;
  final GoogleDriveConfig updatedConfig;
}
