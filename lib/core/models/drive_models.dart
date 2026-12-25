class GoogleDriveConfig {
  const GoogleDriveConfig({
    this.clientId = '',
    this.clientSecret = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.tokenExpiresAtMs = 0,
    this.accountName = '',
    this.accountEmail = '',
    this.rootFolderId = '',
    this.rootFolderName = 'NovelAI',
    this.deviceId = '',
    this.uploadImages = false,
    this.syncConfig = false,
    this.syncStats = false,
    this.autoSync = true,
    this.lastSyncAtMs = 0,
  });

  final String clientId;
  final String clientSecret;
  final String accessToken;
  final String refreshToken;
  final int tokenExpiresAtMs;
  final String accountName;
  final String accountEmail;
  final String rootFolderId;
  final String rootFolderName;
  final String deviceId;
  final bool uploadImages;
  final bool syncConfig;
  final bool syncStats;
  final bool autoSync;
  final int lastSyncAtMs;

  bool get isConnected =>
      (accessToken.isNotEmpty || refreshToken.isNotEmpty) &&
      rootFolderId.isNotEmpty;

  String get folderWebUrl => rootFolderId.isNotEmpty
      ? 'https://drive.google.com/drive/folders/$rootFolderId'
      : 'https://drive.google.com';

  GoogleDriveConfig copyWith({
    String? clientId,
    String? clientSecret,
    String? accessToken,
    String? refreshToken,
    int? tokenExpiresAtMs,
    String? accountName,
    String? accountEmail,
    String? rootFolderId,
    String? rootFolderName,
    String? deviceId,
    bool? uploadImages,
    bool? syncConfig,
    bool? syncStats,
    bool? autoSync,
    int? lastSyncAtMs,
  }) {
    return GoogleDriveConfig(
      clientId: clientId ?? this.clientId,
      clientSecret: clientSecret ?? this.clientSecret,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      tokenExpiresAtMs: tokenExpiresAtMs ?? this.tokenExpiresAtMs,
      accountName: accountName ?? this.accountName,
      accountEmail: accountEmail ?? this.accountEmail,
      rootFolderId: rootFolderId ?? this.rootFolderId,
      rootFolderName: rootFolderName ?? this.rootFolderName,
      deviceId: deviceId ?? this.deviceId,
      uploadImages: uploadImages ?? this.uploadImages,
      syncConfig: syncConfig ?? this.syncConfig,
      syncStats: syncStats ?? this.syncStats,
      autoSync: autoSync ?? this.autoSync,
      lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
    );
  }

  GoogleDriveConfig disconnected() {
    return copyWith(
      accessToken: '',
      refreshToken: '',
      tokenExpiresAtMs: 0,
      accountName: '',
      accountEmail: '',
      rootFolderId: '',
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
    'accountName': accountName,
    'accountEmail': accountEmail,
    'rootFolderId': rootFolderId,
    'rootFolderName': rootFolderName,
    'deviceId': deviceId,
    'uploadImages': uploadImages,
    'syncConfig': syncConfig,
    'syncStats': syncStats,
    'autoSync': autoSync,
    'lastSyncAtMs': lastSyncAtMs,
  };

  factory GoogleDriveConfig.fromJson(Map<String, dynamic> json) {
    return GoogleDriveConfig(
      clientId: (json['clientId'] ?? '').toString(),
      clientSecret: (json['clientSecret'] ?? '').toString(),
      accessToken: (json['accessToken'] ?? '').toString(),
      refreshToken: (json['refreshToken'] ?? '').toString(),
      tokenExpiresAtMs: (json['tokenExpiresAtMs'] as num?)?.toInt() ?? 0,
      accountName: (json['accountName'] ?? '').toString(),
      accountEmail: (json['accountEmail'] ?? '').toString(),
      rootFolderId: (json['rootFolderId'] ?? '').toString(),
      rootFolderName: (json['rootFolderName'] ?? 'NovelAI').toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      uploadImages: json['uploadImages'] == true,
      syncConfig: json['syncConfig'] == true,
      syncStats: json['syncStats'] == true,
      autoSync: json['autoSync'] != false,
      lastSyncAtMs: (json['lastSyncAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class DriveSyncResult {
  const DriveSyncResult({
    required this.pulledPresets,
    required this.pulledSnippets,
    required this.pulledEvents,
    required this.uploadedSnapshot,
    required this.remoteFileCount,
  });

  final int pulledPresets;
  final int pulledSnippets;
  final int pulledEvents;
  final bool uploadedSnapshot;
  final int remoteFileCount;
}
