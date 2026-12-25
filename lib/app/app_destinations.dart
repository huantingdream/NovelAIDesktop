import 'package:material_ui/material_ui.dart';

enum AppDestination {
  workspace(
    label: 'Workspace',
    subtitle: 'Prompt composer, generation parameters, and live preview canvas',
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
  ),
  gallery(
    label: 'Gallery',
    subtitle: 'Local output library, metadata inspector, and batch exports',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
  ),
  presets(
    label: 'Presets',
    subtitle: 'Reusable prompt templates, negative prompts, and model configs',
    icon: Icons.bookmarks_outlined,
    selectedIcon: Icons.bookmarks,
  ),
  settings(
    label: 'Settings',
    subtitle: 'Appearance, API configuration, storage paths, and shortcuts',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  );

  const AppDestination({
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final String subtitle;
  final IconData icon;
  final IconData selectedIcon;
}
