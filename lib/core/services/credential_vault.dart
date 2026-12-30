import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

/// Local vault keys never travel in the portable configuration.
typedef DeviceKeyReader = Future<Uint8List?> Function(bool create);

class CredentialVault {
  CredentialVault({DeviceKeyReader? reader}) : _reader = reader ?? testReader;

  @visibleForTesting
  static DeviceKeyReader? testReader;
  static const _channel = MethodChannel('novelai_desktop/window');
  final DeviceKeyReader? _reader;
  String _keyId = '';

  void selectKey(Map<String, dynamic> config) {
    final id = config['credentialKeyId'] ?? '';
    if (id is! String ||
        id.isNotEmpty && !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
      throw const VaultUnavailable();
    }
    if (_keyId != id) {
      _cached = null;
      _keyId = id;
    }
  }

  Future<Uint8List?> _nativeKey(bool create) =>
      _channel.invokeMethod<Uint8List>(
        'getStorageKey',
        _keyId.isEmpty ? create : {'create': create, 'keyId': _keyId},
      );
  SecretKey? _cached;
  Future<SecretKey> _deviceKey(bool create) async {
    if (_cached != null) return _cached!;
    try {
      final raw = await (_reader ?? _nativeKey)(create);
      if (raw == null || raw.length != 32) throw const VaultUnavailable();
      return _cached = SecretKey(raw);
    } catch (_) {
      throw const VaultUnavailable();
    }
  }

  static final _cipher = AesGcm.with256bits();
  static const _local = 'novelai-device-v1';
  static const portable = 'novelai-credentials-v1';
  static const maxLength = 1024 * 1024;

  static Future<Map<String, dynamic>> _seal(
    Map<String, dynamic> fields,
    SecretKey key,
    String purpose,
  ) async {
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(fields)),
      secretKey: key,
      aad: utf8.encode(purpose),
    );
    return {'kind': purpose, 'box': base64Encode(box.concatenation())};
  }

  static Future<Map<String, dynamic>> _open(
    Map<String, dynamic> envelope,
    SecretKey key,
    String purpose,
  ) async {
    if (envelope['kind'] != purpose) throw const FormatException();
    final box = SecretBox.fromConcatenation(
      base64Decode(envelope['box'] as String),
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    );
    final clear = await _cipher.decrypt(
      box,
      secretKey: key,
      aad: utf8.encode(purpose),
    );
    return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
  }

  // Split before writing any bytes, including temporary and recovery files.
  static Map<String, dynamic> detach(Map<String, dynamic> json) {
    final fields = <String, dynamic>{};
    void take(Map source, String key, String label) {
      final value = source.remove(key);
      if (value != null && value != '') fields[label] = value;
    }

    take(json, 'novelAiToken', 'token');
    if (json['drive'] case final Map drive) {
      for (final field in ['clientSecret', 'accessToken', 'refreshToken']) {
        take(drive, field, field);
      }
    }
    if (json['proxy'] case final Map proxy) {
      if (proxy['customUrl'].toString().contains('@')) {
        take(proxy, 'customUrl', 'proxy');
      }
    }
    if (json['aiProfiles'] case final List profiles) {
      for (final profile in profiles.whereType<Map>()) {
        take(profile, 'apiKey', 'ai:${profile['id']}');
      }
    }
    return fields;
  }

  // Bind secrets to their local destinations, not to mutable display labels.
  static String _purpose(Map<String, dynamic> json) => jsonEncode([
    _local,
    json['apiBaseUrl'],
    json['imageBaseUrl'],
    json['textBaseUrl'],
    json['drive']?['clientId'],
    for (final p in (json['aiProfiles'] as List? ?? const []))
      [p['id'], p['baseUrl']],
  ]);

  Future<void> protect(Map<String, dynamic> json) async {
    if (_keyId.isNotEmpty) json['credentialKeyId'] = _keyId;
    final secrets = detach(json);
    if (secrets.isEmpty) return;
    final key = await _deviceKey(true);
    final sealed = await _seal(secrets, key, _purpose(json));
    json['credentialBox'] = sealed['box'];
  }

  Future<void> unlock(Map<String, dynamic> json) async {
    selectKey(json);
    if (!json.containsKey('credentialBox')) return;
    try {
      final purpose = _purpose(json);
      final fields = await _open(
        {'kind': purpose, 'box': json['credentialBox']},
        await _deviceKey(false),
        purpose,
      );
      json['novelAiToken'] = fields['token'] ?? '';
      if (json['drive'] case final Map drive) {
        for (final field in ['clientSecret', 'accessToken', 'refreshToken']) {
          drive[field] = fields[field] ?? '';
        }
      }
      if (fields.containsKey('proxy')) {
        if (json['proxy'] case final Map proxy) {
          proxy['customUrl'] = fields['proxy'];
        }
      }
      for (final p in (json['aiProfiles'] as List? ?? const [])) {
        p['apiKey'] = fields['ai:${p['id']}'] ?? '';
      }
    } catch (_) {
      throw const VaultUnavailable();
    }
  }

  static Future<SecretKey> _derive(String password, List<int> salt) async {
    if (password.trim().length < 12 ||
        password.length > 1024 ||
        salt.length != 16) {
      throw const FormatException();
    }
    final bytes = await Isolate.run(() async {
      final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 600000,
        bits: 256,
      );
      final key = await kdf.deriveKey(
        secretKey: SecretKey(utf8.encode(password)),
        nonce: salt,
      );
      return key.extractBytes();
    });
    return SecretKey(bytes);
  }

  static Future<String> encryptTransfer(
    Map<String, dynamic> data,
    String password,
  ) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final sealed = await _seal(data, await _derive(password, salt), portable);
    final encoded = jsonEncode({...sealed, 'salt': base64Encode(salt)});
    if (encoded.length > maxLength) throw const FormatException();
    return encoded;
  }

  static Future<Map<String, dynamic>> decryptTransfer(
    String raw,
    String password,
  ) async {
    try {
      if (raw.length > maxLength) throw const FormatException();
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      if (obj['kind'] != portable) throw const FormatException();
      final key = await _derive(password, base64Decode(obj['salt'] as String));
      return await _open(obj, key, portable);
    } catch (_) {
      throw const VaultUnavailable();
    }
  }
}

class VaultUnavailable implements Exception {
  const VaultUnavailable();
}
