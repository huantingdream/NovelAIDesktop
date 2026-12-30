import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'credential_vault.dart';
import 'file_ops.dart';

class StateReadFailure implements Exception {
  const StateReadFailure({
    this.locked = false,
    this.hasPrevious = false,
    this.newer = false,
  });
  final bool locked;
  final bool hasPrevious;
  final bool newer;
}

class StateConflict implements Exception {
  const StateConflict();
}

/// Serialize writers within an isolate as POSIX file locks are per process.
/// Other processes also take a lock and must match the revision they read.
class StateJournal {
  static Future<void> _tail = Future.value();
  String? _revision;
  bool _read = false;
  bool _blocked = false;
  bool _canRecover = false;

  static String? _hash(List<int>? data) =>
      data == null ? null : sha256.convert(data).toString();

  static Future<Uint8List?> _readFile(File file) async {
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  Future<String?> read(File file) async {
    await _tail;
    _blocked = true;
    _canRecover = false;
    final data = await _readFile(file);
    _read = true;
    _revision = _hash(data);
    _canRecover = true;
    return data == null ? null : utf8.decode(data);
  }

  void accepted() => _blocked = false;
  void block({bool newer = false}) {
    _blocked = true;
    if (newer) _canRecover = false;
  }

  static File previous(File file) => File('${file.path}.previous');

  static Future<String> quarantinePath(File state, String name) async {
    final dir = Directory(p.join(state.parent.path, 'Recovery'));
    await dir.create(recursive: true);
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const StateConflict();
    }
    if (Platform.isIOS) {
      await const MethodChannel('novelai_desktop/window')
          .invokeMethod<void>('excludeRecovery', dir.path);
    }
    return p.join(
      dir.path,
      '${p.basename(name)}.unreadable-${const Uuid().v4()}',
    );
  }

  static String _restorable(String raw) {
    final fields = jsonDecode(raw) as Map<String, dynamic>;
    CredentialVault.detach(fields);
    fields.remove('credentialBox');
    fields.remove('subscription');
    return jsonEncode(fields);
  }

  static Future<void> replace(
    File file,
    String data, {
    Future<void> Function()? beforeRename,
  }) async {
    final tmp = File('${file.path}.${const Uuid().v4()}.tmp');
    try {
      await tmp.writeAsString(data, flush: true);
      await beforeRename?.call();
      await renameFileWithRetry(tmp, file.path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  static Future<void> _locked(File file, Future<void> Function() work) {
    final task = _tail.then((_) async {
      await file.parent.create(recursive: true);
      final lock = await File('${file.path}.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        await work();
      } finally {
        await lock.close();
      }
    });
    _tail = task.catchError((_) {});
    return task;
  }

  /// Maintenance and commits share the same process and file locks.
  Future<void> inspect(File file, Future<void> Function(String? raw) work) =>
      _locked(file, () async {
        final data = await _readFile(file);
        if (_blocked || (_read && _revision != _hash(data))) {
          throw const StateConflict();
        }
        await work(data == null ? null : utf8.decode(data));
      });

  Future<void> write(
    File file,
    String encoded, {
    bool recovery = false,
    Future<void> Function(String? current)? prepare,
    Future<void> Function()? committed,
  }) {
    return _locked(file, () async {
      if (recovery ? !_canRecover || !_blocked : _blocked) {
        throw const StateConflict();
      }
      final current = await _readFile(file);
      final text = current == null || recovery ? null : utf8.decode(current);
      if (_read
          ? _hash(current) != _revision
          : text != null && text.trim() != '{}') {
        throw const StateConflict();
      }
      await prepare?.call(text);
      if (current != null && recovery) {
        // An explicit recovery preserves the only original, including unknown
        // fields. Never rotate this quarantined file into portable backups.
        await file.copy(await quarantinePath(file, p.basename(file.path)));
      }
      // Fresh credential nonces must not replace a distinct undo point.
      // Fully stage the new main file before touching the last backup.
      if (text == encoded) return;
      final last = text == null || text.trim() == '{}'
          ? null
          : _restorable(text);
      final rotate = last != null && last != _restorable(encoded);
      await replace(
        file,
        encoded,
        beforeRename: rotate ? () => replace(previous(file), last) : null,
      );
      _revision = _hash(utf8.encode(encoded));
      _read = true;
      _blocked = false;
      _canRecover = false;
      // Retiring superseded objects is optional and must never turn a
      // completed commit into a reported write failure.
      try {
        if (rotate) await committed?.call();
      } catch (_) {}
    });
  }
}
