import 'dart:io';

/// Retries transient Windows sharing/access errors (`ERROR_ACCESS_DENIED`,
/// `ERROR_SHARING_VIOLATION`, `ERROR_LOCK_VIOLATION`) briefly during atomic
/// file renames when Defender, Explorer, or cloud sync tools hold a handle.
Future<File> renameFileWithRetry(File source, String destination) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await source.rename(destination);
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      if (!Platform.isWindows ||
          attempt >= 4 ||
          (code != 5 && code != 32 && code != 33)) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 15 * (1 << attempt)));
    }
  }
}

/// Synchronous counterpart of [renameFileWithRetry] for reservation-and-rename
/// critical sections that must finish within a single event-loop turn unless a
/// transient Windows file lock requires a brief retry.
File renameFileSyncWithRetry(File source, String destination) {
  for (var attempt = 0; ; attempt++) {
    try {
      return source.renameSync(destination);
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      if (!Platform.isWindows ||
          attempt >= 4 ||
          (code != 5 && code != 32 && code != 33)) {
        rethrow;
      }
      sleep(Duration(milliseconds: 15 * (1 << attempt)));
    }
  }
}

/// Directory counterpart of [renameFileWithRetry] for Windows atomic directory
/// swaps when antivirus or Explorer briefly locks a temp folder.
Future<Directory> renameDirectoryWithRetry(
  Directory source,
  String destination,
) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await source.rename(destination);
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      if (!Platform.isWindows ||
          attempt >= 4 ||
          (code != 5 && code != 32 && code != 33)) {
        rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 15 * (1 << attempt)));
    }
  }
}
