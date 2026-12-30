part of 'app_controller.dart';

/// Credentials are transferred only by an explicit action, never by the
/// periodic Drive sync. Google grants are always acquired on each device.
class CredentialImport {
  CredentialImport._(this._token, this._profiles, this._current);
  final String _token;
  final List<AiProfile> _profiles;
  final bool Function() _current;
  bool get replacesLogin => _token.isNotEmpty;
  int get profileCount => _profiles.length;
  List<String> get providers => [
    for (final p in _profiles) Uri.parse(p.baseUrl).origin,
  ];
}

extension CredentialTransfer on AppController {
  bool get hasCredentials =>
      isLoggedIn || aiProfiles.any((p) => p.apiKey.isNotEmpty);

  Future<String> exportCredentials(
    String password, {
    bool toDrive = false,
  }) async {
    if (!hasCredentials) throw const VaultUnavailable();
    final owner = _uploadOwner;
    final login = _accountSession;
    bool current() =>
        !_disposed &&
        login == _accountSession &&
        (!toDrive || owner == _uploadOwner && _drive.isConnected);
    final raw = await CredentialVault.encryptTransfer({
      if (isLoggedIn) 'novelAiToken': _novelAiToken,
      'aiProfiles': [
        for (final p in aiProfiles)
          if (p.apiKey.isNotEmpty)
            p.toJson(includeKey: true)..remove('customSystemPrompt'),
      ],
    }, password);
    if (!current()) throw const VaultUnavailable();
    if (toDrive) {
      final result = await _driveService.transferCredentials(
        config: _drive,
        stillCurrent: current,
        encrypted: raw,
        verifyReplacement: (old) async {
          await CredentialVault.decryptTransfer(old, password);
        },
      );
      if (!current() || !_acceptDriveToken(result.updatedConfig)) {
        throw const VaultUnavailable();
      }
      await _persist(reportFailure: true);
    }
    return raw;
  }

  Future<CredentialImport> previewCredentials(
    String password, {
    String? file,
  }) async {
    final owner = _uploadOwner;
    final session = _accountSession;
    final endpoints = (_apiBaseUrl, _imageBaseUrl, _textBaseUrl);
    final fromDrive = file == null;
    final startingProfiles = List<AiProfile>.of(_aiProfiles);
    bool current() =>
        !_disposed &&
        session == _accountSession &&
        listEquals(startingProfiles, _aiProfiles) &&
        endpoints == (_apiBaseUrl, _imageBaseUrl, _textBaseUrl) &&
        (!fromDrive || _drive.isConnected && owner == _uploadOwner);
    if (file == null) {
      final result = await _driveService.transferCredentials(
        config: _drive,
        stillCurrent: current,
      );
      if (!current() || !_acceptDriveToken(result.updatedConfig)) {
        throw const VaultUnavailable();
      }
      file = result.payload;
      if (file == null) throw const VaultUnavailable();
    }
    final obj = await CredentialVault.decryptTransfer(file, password);
    final token = (obj['novelAiToken'] as String? ?? '').trim();
    final rawProfiles = obj['aiProfiles'];
    if (rawProfiles is! List) throw const VaultUnavailable();
    final profiles = <AiProfile>[];
    for (final entry in rawProfiles) {
      if (entry is! Map<String, dynamic>) throw const VaultUnavailable();
      final parsed = AiProfile.fromJson(entry);
      final normalizedBase = parsed.baseUrl.trim().isEmpty
          ? AiPromptService.normalizeBaseUrl('', parsed.protocol)
          : parsed.baseUrl.trim();
      final profile = parsed.copyWith(baseUrl: normalizedBase);
      final url = Uri.tryParse(profile.baseUrl);
      if (profile.id.isEmpty ||
          profile.apiKey.isEmpty ||
          url == null ||
          !['https', 'http'].contains(url.scheme) ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty) {
        throw const VaultUnavailable();
      }
      profiles.add(profile);
    }
    if (!current() || (profiles.isEmpty && token.isEmpty)) {
      throw const VaultUnavailable();
    }
    // Re-importing the same login only updates provider keys. Keep the
    // current session and any unsaved studio images intact.
    return CredentialImport._(
      token == _novelAiToken.trim() ? '' : token,
      profiles,
      current,
    );
  }

  Future<void> applyCredentials(CredentialImport imported) async {
    if (!imported._current() ||
        _credentialCommit != null ||
        _isAuthenticating ||
        _isGenerating ||
        isGeneratingStory ||
        _isConvertingAi) {
      throw const VaultUnavailable();
    }
    final next = List<AiProfile>.of(_aiProfiles);
    for (final profile in imported._profiles) {
      // An ID collision at a different provider must never attach a key to
      // that provider. Reuse the same alternate ID on subsequent imports.
      var id = profile.id;
      var collision = 0;
      while (true) {
        final index = next.indexWhere((p) => p.id == id);
        if (index < 0) {
          next.add(profile.copyWith(id: id));
          break;
        }
        final local = next[index];
        if (local.baseUrl == profile.baseUrl &&
            local.protocol == profile.protocol) {
          next[index] = local.copyWith(apiKey: profile.apiKey);
          break;
        }
        id = AppController._uuid.v5(
          Namespace.url.value,
          jsonEncode([
            profile.id,
            profile.baseUrl,
            profile.protocol.name,
            collision++,
          ]),
        );
      }
    }
    // Write the prospective state before changing the active session. A failed
    // disk write cannot activate a different account or start a request.
    final token = imported.replacesLogin ? imported._token : null;
    final active = _activeAiProfileId ?? next.firstOrNull?.id;
    final barrier = _credentialCommit = Completer<void>();
    try {
      await _persist(
        reportFailure: true,
        credentials: (token: token, profiles: next, active: active),
      );
      if (_disposed) return;
      if (!imported._current()) {
        unawaited(_persist());
        throw const VaultUnavailable();
      }
      _aiProfiles = next;
      _activeAiProfileId = active;
    } finally {
      _credentialCommit = null;
      barrier.complete();
    }
    if (token != null) {
      _authRequest++;
      _resetSubscriptionRefresh();
      _prepareLogin(token);
      _subscription = null;
      _authError = null;
      _studioImages = const StudioImages();
    }
    _notifyIfAlive();
    if (token != null) unawaited(refreshSubscription(silent: true));
  }
}
