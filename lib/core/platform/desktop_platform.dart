import 'package:flutter/foundation.dart';

abstract final class DesktopPlatform {
  static bool get isMacOS => defaultTargetPlatform == TargetPlatform.macOS;
  static bool get isWindows => defaultTargetPlatform == TargetPlatform.windows;

  static String get displayName {
    return switch (defaultTargetPlatform) {
      TargetPlatform.macOS => 'macOS',
      TargetPlatform.windows => 'Windows',
      TargetPlatform.linux => 'Linux',
      _ => 'Desktop',
    };
  }

  static String get primaryModifierLabel => isMacOS ? '⌘' : 'Ctrl';
}
