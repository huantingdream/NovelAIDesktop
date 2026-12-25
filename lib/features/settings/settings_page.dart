import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/platform/desktop_platform.dart';
import '../../shared/widgets/section_card.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final modifier = DesktopPlatform.primaryModifierLabel;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: 'Appearance',
            subtitle: 'Choose how ${AppConstants.appName} looks on desktop.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.system,
                      icon: Icon(Icons.brightness_auto_outlined),
                      label: Text('System'),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_outlined),
                      label: Text('Light'),
                    ),
                    ButtonSegment<ThemeMode>(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_outlined),
                      label: Text('Dark'),
                    ),
                  ],
                  selected: {controller.themeMode},
                  onSelectionChanged: (selection) {
                    if (selection.isNotEmpty) {
                      controller.setThemeMode(selection.first);
                    }
                  },
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Expanded navigation sidebar'),
                  subtitle: Text('Shortcut: $modifier+B on wide windows'),
                  value: controller.sidebarExpanded,
                  onChanged: controller.setSidebarExpanded,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Environment & Shortcuts',
            subtitle: 'Cross-platform desktop runtime diagnostics.',
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.desktop_windows_outlined),
                  title: const Text('Active Platform'),
                  trailing: Text(DesktopPlatform.displayName),
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.keyboard_outlined),
                  title: const Text('Switch sections'),
                  trailing: Text('$modifier+1 .. $modifier+4'),
                ),
                const Divider(),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.info_outline),
                  title: Text('Application Version'),
                  trailing: Text(AppConstants.appVersion),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
