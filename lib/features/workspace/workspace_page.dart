import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_constants.dart';
import '../../shared/widgets/section_card.dart';

class WorkspacePage extends StatefulWidget {
  const WorkspacePage({super.key});

  @override
  State<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends State<WorkspacePage> {
  final TextEditingController _promptController = TextEditingController();
  final TextEditingController _negativePromptController =
      TextEditingController();
  double _steps = 28;
  double _guidance = 5.5;

  @override
  void dispose() {
    _promptController.dispose();
    _negativePromptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= AppConstants.wideSplitBreakpoint;

        if (isWide) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 380,
                  child: SingleChildScrollView(
                    child: _buildComposerPanel(context),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(child: _buildPreviewCanvas(context)),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildComposerPanel(context),
              const SizedBox(height: 20),
              SizedBox(height: 360, child: _buildPreviewCanvas(context)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildComposerPanel(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: 'Prompt Composer',
          subtitle: 'Scaffold ready to connect to your generation backend.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _promptController,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Prompt',
                  hintText: 'Enter scene, style, lighting, or tags...',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _negativePromptController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Undesired Content',
                  hintText: 'Optional negative tags...',
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Steps', style: textTheme.bodyMedium),
                  Text('${_steps.round()}', style: textTheme.labelLarge),
                ],
              ),
              Slider(
                value: _steps,
                min: 10,
                max: 50,
                divisions: 40,
                onChanged: (value) => setState(() => _steps = value),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Prompt Guidance', style: textTheme.bodyMedium),
                  Text(
                    _guidance.toStringAsFixed(1),
                    style: textTheme.labelLarge,
                  ),
                ],
              ),
              Slider(
                value: _guidance,
                min: 1,
                max: 10,
                divisions: 18,
                onChanged: (value) => setState(() => _guidance = value),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Generation pipeline placeholder — wire up API client in lib/core/.',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.bolt_rounded),
                label: const Text('Generate Preview'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewCanvas(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  Icons.image_outlined,
                  size: 36,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Preview Canvas',
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  'Generated outputs, zoom/pan inspection, and metadata overlays will appear here.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
