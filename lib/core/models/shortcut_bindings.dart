import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;

import '../platform/desktop_platform.dart';

enum ShortcutAction {
  submit('Enter', '生成、续写或提交图片工具', 'Generate, continue or apply image tools'),
  studio('1', '切换到创作', 'Go to Studio'),
  library('2', '切换到词库', 'Go to Library'),
  gallery('3', '切换到画廊', 'Go to Gallery'),
  account('4', '切换到用量', 'Go to Account'),
  settings('5', '切换到设置', 'Go to Settings'),
  toggleLibrary('B', '展开或收起词块栏、书架', 'Toggle library or story shelf'),
  openSnippets('K', '打开生图词块栏', 'Open image snippets');

  const ShortcutAction(this.key, this.zh, this.en);
  final String key;
  final String zh;
  final String en;

  String get original => 'Primary+$key';
  String label(bool chinese) => chinese ? zh : en;
}

/// Store logical keys, never raw key events or platform-specific scan codes.
/// "Primary" follows the keyboard conventions of the device using the binding.
class ShortcutBindings {
  ShortcutBindings(Map<String, String> values) : overrides = sanitize(values);

  final Map<String, String> overrides;
  static final _keys = <String, LogicalKeyboardKey>{
    'Enter': LogicalKeyboardKey.enter,
    for (var i = 0; i < 26; i++)
      String.fromCharCode(65 + i): LogicalKeyboardKey(
        LogicalKeyboardKey.keyA.keyId + i,
      ),
    for (var i = 0; i < 10; i++)
      '$i': LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + i),
    for (var i = 0; i < 12; i++)
      'F${i + 1}': LogicalKeyboardKey(LogicalKeyboardKey.f1.keyId + i),
  };

  static const _reserved = {
    'Primary+A',
    'Primary+C',
    'Primary+X',
    'Primary+V',
    'Primary+Z',
    'Primary+Y',
    'Primary+Shift+Z',
    'Primary+Shift+V',
    'Primary+Q',
    'Primary+Shift+Q',
    'Primary+M',
    'Primary+H',
    'Primary+W',
    'Primary+F4',
    'Primary+Alt+H',
    'Primary+Alt+M',
  };

  static bool isValid(String value) {
    if (value.length > 23 || _reserved.contains(value)) return false;
    final key = value.split('+').last;
    if (!_keys.containsKey(key)) return false;
    return value == 'Primary+$key' ||
        value == 'Primary+Shift+$key' ||
        value == 'Primary+Alt+$key' ||
        value == 'Primary+Alt+Shift+$key';
  }

  static Map<String, String> sanitize(Map<String, String> values) {
    if (values.isEmpty) return const {};
    final result = <String, String>{};
    for (final action in ShortcutAction.values) {
      final value = values[action.name];
      if (value != null && value != action.original && isValid(value)) {
        result[action.name] = value;
      }
    }
    // A fallback can itself collide. Repeat until every action has a unique
    // binding. Valid swaps and cycles are preserved on import.
    while (result.isNotEmpty) {
      final used = <String>{};
      final duplicates = <String>{};
      for (final action in ShortcutAction.values) {
        final value = result[action.name] ?? action.original;
        if (!used.add(value)) duplicates.add(value);
      }
      if (duplicates.isEmpty) break;
      result.removeWhere((_, value) => duplicates.contains(value));
    }
    return Map.unmodifiable(result);
  }

  String value(ShortcutAction action) =>
      overrides[action.name] ?? action.original;

  ShortcutAction? conflict(ShortcutAction action, String candidate) =>
      ShortcutAction.values
          .where((other) => other != action && value(other) == candidate)
          .firstOrNull;

  static String? capture(LogicalKeyboardKey key, HardwareKeyboard keyboard) {
    final mac = DesktopPlatform.isMacOS;
    if (keyboard.isMetaPressed != mac || keyboard.isControlPressed == mac) {
      return null;
    }
    final symbol = _keys.entries
        .where((entry) => entry.value == key)
        .firstOrNull
        ?.key;
    if (symbol == null) return null;
    final candidate = [
      'Primary',
      if (keyboard.isAltPressed) 'Alt',
      if (keyboard.isShiftPressed) 'Shift',
      symbol,
    ].join('+');
    return isValid(candidate) ? candidate : null;
  }

  SingleActivator activator(ShortcutAction action) {
    final keys = value(action).split('+');
    return SingleActivator(
      _keys[keys.last]!,
      control: !DesktopPlatform.isMacOS,
      meta: DesktopPlatform.isMacOS,
      shift: keys.contains('Shift'),
      alt: keys.contains('Alt'),
      includeRepeats: false,
    );
  }

  static String display(String value, {bool compact = false}) {
    final labels = [
      for (final key in value.split('+'))
        switch (key) {
          'Primary' => DesktopPlatform.primaryModifierLabel,
          'Alt' => DesktopPlatform.isMacOS ? '⌥' : 'Alt',
          'Shift' when compact => '⇧',
          'Enter' when compact => '↵',
          _ => key,
        },
    ];
    if (compact && (DesktopPlatform.isMacOS || labels.last == '↵')) {
      return labels.join();
    }
    return labels.join(compact ? '+' : ' + ');
  }

  String label(ShortcutAction action, {bool compact = false}) =>
      display(value(action), compact: compact);
}
