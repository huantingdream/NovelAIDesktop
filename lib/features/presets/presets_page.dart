import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/section_card.dart';

class PresetsPage extends StatelessWidget {
  const PresetsPage({super.key});

  static const _starterPresets = [
    (
      name: 'Clean Anime Portrait',
      description:
          'Balanced CFG and step defaults for character illustrations.',
      icon: Icons.face_retouching_natural_outlined,
    ),
    (
      name: 'Cinematic Landscape',
      description: 'Wide aspect ratio template for scenic backgrounds.',
      icon: Icons.landscape_outlined,
    ),
    (
      name: 'Story Moodboard',
      description: 'Quick concept art draft settings with low iteration time.',
      icon: Icons.auto_fix_high_outlined,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: SectionCard(
        title: 'Prompt & Parameter Presets',
        subtitle: 'Starter preset slots ready to back with local persistence.',
        child: Column(
          children: [
            for (var i = 0; i < _starterPresets.length; i++) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: colorScheme.secondaryContainer,
                  foregroundColor: colorScheme.onSecondaryContainer,
                  child: Icon(_starterPresets[i].icon),
                ),
                title: Text(_starterPresets[i].name),
                subtitle: Text(_starterPresets[i].description),
                trailing: const Chip(label: Text('Template')),
              ),
              if (i < _starterPresets.length - 1) const Divider(),
            ],
          ],
        ),
      ),
    );
  }
}
