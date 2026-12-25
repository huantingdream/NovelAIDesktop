import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/section_card.dart';

class GalleryPage extends StatelessWidget {
  const GalleryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: SectionCard(
        title: 'Local Gallery',
        subtitle: 'Browse generated images, inspect PNG metadata, and export.',
        trailing: OutlinedButton.icon(
          onPressed: null,
          icon: const Icon(Icons.folder_open_outlined, size: 18),
          label: const Text('Open Folder'),
        ),
        child: Container(
          height: 260,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.photo_library_outlined,
                size: 40,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              Text('No local items yet', style: textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Generated assets saved to your local library will be indexed here.',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
