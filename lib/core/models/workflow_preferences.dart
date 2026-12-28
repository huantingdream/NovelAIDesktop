import 'shortcut_bindings.dart';

/// Only the explicit fields here can travel through backups and Drive.
class WorkflowPreferences {
  const WorkflowPreferences({
    this.confirmCost = false,
    this.threshold = 20,
    this.shortcuts = const {},
    this.updatedAt = 0,
  });
  final bool confirmCost;
  final int threshold;
  final Map<String, String> shortcuts;
  final int updatedAt;

  bool confirm(int? price) =>
      confirmCost && (price == null || price > threshold);

  WorkflowPreferences copyWith({
    bool? confirmCost,
    int? threshold,
    Map<String, String>? shortcuts,
    int? updatedAt,
  }) => WorkflowPreferences(
    confirmCost: confirmCost ?? this.confirmCost,
    threshold: (threshold ?? this.threshold).clamp(0, 99999),
    shortcuts: Map.unmodifiable(
      ShortcutBindings.sanitize(shortcuts ?? this.shortcuts),
    ),
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory WorkflowPreferences.read(Object? value) {
    if (value is! Map ||
        value['confirmCost'] is! bool ||
        value['threshold'] is! int) {
      return const WorkflowPreferences();
    }
    final raw = value['shortcuts'];
    final time = value['updatedAt'];
    return const WorkflowPreferences().copyWith(
      confirmCost: value['confirmCost'] as bool,
      threshold: value['threshold'] as int,
      updatedAt: time is int && time > 0 && time < 8640000000000000 ? time : 0,
      shortcuts: raw is Map
          ? {
              for (final e in raw.entries)
                if (e.key is String && e.value is String)
                  e.key as String: e.value as String,
            }
          : const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'confirmCost': confirmCost,
    'threshold': threshold,
    'shortcuts': ShortcutBindings.sanitize(shortcuts),
    'updatedAt': updatedAt,
  };

  static WorkflowPreferences latest(
    WorkflowPreferences a,
    WorkflowPreferences b,
  ) => a.updatedAt >= b.updatedAt ? a : b;
}

enum PromptClearTarget { positive, negative, characters }

class LocalPreferences {
  const LocalPreferences({
    this.notifications = false,
    this.sound = false,
    this.imageCacheMiB = 100,
    this.diskCacheMiB = 256,
    this.promptClearTargets = const {...PromptClearTarget.values},
  });
  final bool notifications, sound;
  final int imageCacheMiB, diskCacheMiB;
  final Set<PromptClearTarget> promptClearTargets;
  static const imageBudgets = [32, 64, 100, 128, 256, 512];
  static const diskBudgets = [0, 32, 64, 128, 256, 512, 1024];

  LocalPreferences copyWith({
    bool? notifications,
    bool? sound,
    int? imageCacheMiB,
    int? diskCacheMiB,
    Set<PromptClearTarget>? promptClearTargets,
  }) => LocalPreferences(
    notifications: notifications ?? this.notifications,
    sound: sound ?? this.sound,
    imageCacheMiB: imageBudgets.contains(imageCacheMiB)
        ? imageCacheMiB!
        : this.imageCacheMiB,
    diskCacheMiB: diskBudgets.contains(diskCacheMiB)
        ? diskCacheMiB!
        : this.diskCacheMiB,
    promptClearTargets: promptClearTargets == null || promptClearTargets.isEmpty
        ? this.promptClearTargets
        : Set.unmodifiable(promptClearTargets),
  );

  factory LocalPreferences.read(Object? data) {
    if (data is! Map) return const LocalPreferences();
    final targets = data['promptClearTargets'];
    return const LocalPreferences().copyWith(
      notifications: data['notifications'] == true,
      sound: data['sound'] == true,
      imageCacheMiB: data['imageCacheMiB'] is int
          ? data['imageCacheMiB']
          : null,
      diskCacheMiB: data['diskCacheMiB'] is int ? data['diskCacheMiB'] : null,
      promptClearTargets: targets is List
          ? PromptClearTarget.values
                .where((t) => targets.contains(t.name))
                .toSet()
          : null,
    );
  }
  Map<String, dynamic> toJson() => {
    'notifications': notifications,
    'sound': sound,
    'imageCacheMiB': imageCacheMiB,
    'diskCacheMiB': diskCacheMiB,
    'promptClearTargets': promptClearTargets.map((t) => t.name).toList(),
  };
}
