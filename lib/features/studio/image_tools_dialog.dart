import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../app/app_destinations.dart';
import '../../core/models/account_models.dart';
import '../../core/models/gallery_models.dart';
import '../../core/models/generation_models.dart';
import '../../core/models/image_tools.dart';
import '../../core/models/shortcut_bindings.dart';
import '../../core/models/story_models.dart';
import '../../core/models/studio_images.dart';
import '../../core/services/file_transfer_service.dart';
import '../../core/services/inpaint_codec.dart';
import '../../core/services/novelai_api.dart';
import '../../core/services/png_metadata.dart';
import '../../core/services/studio_image_codec.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/prompt_tag_field.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/studio_image_picker.dart';
import 'image_tool_options.dart';
import 'canvas_editor_dialog.dart';
import 'inpaint_editor.dart';
import 'generation_confirmation.dart';

Future<void> showStudioImageTools(
  BuildContext context,
  AppController controller, {
  Future<Uint8List?> Function()? readBytes,
}) async {
  final s = controller.strings;
  late final Uint8List bytes;
  (int, int)? originalSize;
  ParsedPngMeta? meta;
  try {
    Uint8List? raw;
    if (readBytes == null) {
      final file = await FileTransferService.pickBinaryFile(
        acceptedTypeGroups: const [studioImageTypeGroup],
        maxBytes: StudioImageCodec.maxBytes,
      );
      if (file == null) return;
      raw = file.bytes;
    } else {
      raw = await readBytes();
    }
    if (raw == null) throw const FormatException();
    bytes = await StudioImageCodec.importImage(
      raw,
      onResize: (width, height) => originalSize = (width, height),
    );
    meta = PngMetadataParser.tryParse(raw);
  } catch (_) {
    if (context.mounted) {
      showStudioFeedback(
        context,
        s.t(
          '无法读取原图，请选择 32 MB 以内的 PNG、JPEG 或 WebP 图片。',
          'Choose a readable PNG, JPEG or WebP up to 32 MB.',
        ),
      );
    }
    return;
  }
  if (!context.mounted) return;
  final route = ModalRoute.of(context);
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ImageToolsDialog(
      controller: controller,
      bytes: bytes,
      meta: meta,
      originalSize: originalSize,
    ),
  );
  if (ok != true) return;
  if (context.mounted && route is PopupRoute && route.isCurrent) {
    Navigator.of(context).pop();
  }
  controller.setStudioMode(StudioWorkspaceMode.image);
  controller.selectDestination(AppDestination.studio);
}

extension on ImageTool {
  String title(bool zh) => switch (this) {
    ImageTool.inpaint => zh ? '局部重绘' : 'Inpaint',
    ImageTool.outpaint => zh ? '扩图' : 'Outpaint',
    ImageTool.enhance => zh ? '增强' : 'Enhance',
    ImageTool.upscale => zh ? '超分放大' : 'Upscale',
    ImageTool.director => zh ? '导演工具' : 'Director Tools',
  };
  IconData get icon => switch (this) {
    ImageTool.inpaint => Icons.brush_outlined,
    ImageTool.outpaint => Icons.open_in_full_rounded,
    ImageTool.enhance => Icons.auto_awesome_outlined,
    ImageTool.upscale => Icons.hd_outlined,
    ImageTool.director => Icons.movie_filter_outlined,
  };
}

class ImageToolsDialog extends StatefulWidget {
  const ImageToolsDialog({
    super.key,
    required this.controller,
    required this.bytes,
    this.meta,
    this.originalSize,
  });
  final AppController controller;
  final Uint8List bytes;
  final ParsedPngMeta? meta;
  final (int, int)? originalSize;

  @override
  State<ImageToolsDialog> createState() => _ImageToolsDialogState();
}

class _ImageToolsDialogState extends State<ImageToolsDialog> {
  AppController get c => widget.controller;
  bool get zh => c.strings.zh;
  late final _source = StudioImageCodec.pngSize(widget.bytes)!;
  late final _draft = c.config;
  late NaiModel _model = _draft.model;
  late final _prompt = TextEditingController(
    text: _draft.prompt.trim().isEmpty ? widget.meta?.prompt : _draft.prompt,
  );
  late final _negative = TextEditingController(
    text: _draft.prompt.trim().isEmpty && _draft.negativePrompt.isEmpty
        ? widget.meta?.negative
        : _draft.negativePrompt,
  );
  final _paint = InpaintEditorController();
  final _dialogFocus = FocusNode();
  final _canvasKey = GlobalKey();
  final _expand = InpaintEditorController();
  InpaintEditorController get _editor =>
      _tool == ImageTool.outpaint ? _expand : _paint;
  final _visited = {ImageTool.inpaint};
  ImageTool _tool = ImageTool.inpaint;
  ImageToolOptions _options = const ImageToolOptions();
  EnhanceScale _scale = EnhanceScale.original;
  bool _refs = false;
  bool _custom = false;
  bool _busy = false;
  bool _mobileInspector = false;
  int _magnitude = 3;
  double _infill = 1;
  double _strength = .5;
  double _noise = 0;
  String? _error;
  static const _levels = [(.2, 0.0), (.4, 0.0), (.5, 0.0), (.6, 0.0), (.7, .1)];

  bool get _hasUnsavedEdits =>
      _paint.hasEdits ||
      _expand.hasEdits ||
      _prompt.text != _draft.prompt ||
      _negative.text != _draft.negativePrompt;

  Future<void> _requestClose() async {
    if (_busy) return;
    if (!_hasUnsavedEdits) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c.strings.t('放弃本次编辑？', 'Discard edits?')),
        content: Text(
          c.strings.t(
            '当前蒙版、扩图边距或提示词改动尚未应用。',
            'Your painted mask, outpaint margins, or prompt edits have not been applied.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(c.strings.t('继续编辑', 'Keep editing')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(c.strings.t('放弃并关闭', 'Discard')),
          ),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _dialogFocus.dispose();
    _prompt.dispose();
    _negative.dispose();
    _paint.dispose();
    _expand.dispose();
    super.dispose();
  }

  ImageEditRequest _request([InpaintCanvas? canvas]) {
    final (strength, noise) = _custom
        ? (_strength, _noise)
        : _levels[_magnitude - 1];
    return ImageEditRequest(
      tool: _tool,
      bytes: widget.bytes,
      config: _draft.copyWith(
        model: _model,
        prompt: _prompt.text,
        negativePrompt: _negative.text,
      ),
      options: _options,
      scale: _scale,
      canvas: canvas,
      references: _refs ? c.studioImages : const StudioImages(),
      strength: _tool.paints ? _infill : strength,
      noise: _tool.paints ? 0 : noise,
    );
  }

  Future<void> _run() async {
    if (_busy) return;
    final t = c.strings.t;
    if (c.isGenerating || !c.isLoggedIn) {
      setState(
        () => _error = c.isGenerating
            ? t('请等待当前任务结束。', 'Wait for the current job to finish.')
            : t('请先在「用量」页登录 NovelAI。', 'Sign in to NovelAI in Account first.'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final canvas = _tool.paints ? await _editor.render() : null;
      if (!mounted) return;
      final request = _request(canvas);
      final issue = request.problem(zh);
      if (issue != null) throw NovelAiApiException(issue);
      if (!await confirmGenerationCost(context, c, edit: request) || !mounted) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final result = await c.runImageTool(request);
      if (!mounted) return;
      if (result.isEmpty) {
        throw NovelAiApiException(
          t('未返回图片，请稍后重试。', 'No image returned. Try again later.'),
        );
      }
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          NovelAiApiException() => e.message,
          FormatException() when _tool.paints && e.message.isNotEmpty =>
            e.message,
          _ => t(
            '处理失败，请检查图片、参数或网络连接。',
            'Check the image, settings and connection.',
          ),
        };
      });
    }
  }

  Widget _hint(String value) => Text(
    value,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: StudioPalette.of(context).mutedText),
  );
  Widget _slider(String label, double value, ValueChanged<double> change) =>
      StudioParamSlider(
        label: label,
        valueText: value.toStringAsFixed(2),
        value: value,
        min: 0,
        max: 1,
        divisions: 100,
        onChanged: (v) => setState(() => change(v)),
      );

  Widget _enhanceOptions() {
    final t = c.strings.t;
    final (w, h) = _source;
    final (tw, th) = _scale.size(w, h);
    final scales = EnhanceScale.values.where((s) => s.available(w, h, _model));
    if (scales.isEmpty) {
      return _hint(
        t('原图太大，请先缩小至 3 MP 以内。', 'Resize the image to 3 MP or less first.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        _hint(
          '${t("输出尺寸", "Output")}  ${_scale == EnhanceScale.maximum ? "≈ " : ""}$tw × $th',
        ),
        StudioSegment<EnhanceScale>(
          compact: true,
          selected: _scale,
          onChanged: (s) => setState(() => _scale = s),
          items: [
            for (final scale in scales)
              (value: scale, label: scale.label, icon: null),
          ],
        ),
        StudioSwitchRow(
          label: t('自定义强度与噪声', 'Custom strength and noise'),
          value: _custom,
          onChanged: (v) => setState(() {
            if (v) {
              _strength = _levels[_magnitude - 1].$1;
              _noise = _levels[_magnitude - 1].$2;
            }
            _custom = v;
          }),
        ),
        if (_custom) ...[
          _slider(t('强度', 'Strength'), _strength, (v) => _strength = v),
          _slider(t('噪声', 'Noise'), _noise, (v) => _noise = v),
        ] else
          StudioParamSlider(
            label: t('增强幅度', 'Magnitude'),
            valueText: '$_magnitude / 5',
            value: _magnitude.toDouble(),
            min: 1,
            max: 5,
            divisions: 4,
            onChanged: (v) => setState(() => _magnitude = v.round()),
          ),
      ],
    );
  }

  Widget _inspector() {
    final t = c.strings.t;
    final cfg = _request().effective;
    final hasRefs = c.studioImages.active.any(
      (e) => e.purpose != ImagePurpose.base,
    );
    final style = StudioFonts.monoStyle();
    final roles = cfg.characters.length;
    final meta = widget.meta;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        spacing: 12,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.originalSize case (int width, int height))
            _hint(
              t(
                '原图 $width × $height，已等比缩至 ${_source.$1} × ${_source.$2} 进行处理。',
                'Resized $width × $height to ${_source.$1} × ${_source.$2} for processing.',
              ),
            ),
          if (!_tool.usesGenerator)
            ImageToolOptionsPanel(
              tool: _tool,
              value: _options,
              onChanged: (v) => setState(() => _options = v),
              zh: zh,
              width: _source.$1,
              height: _source.$2,
            )
          else ...[
            DropdownButtonFormField<NaiModel>(
              initialValue: _model,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: t('模型', 'Model'),
                isDense: true,
              ),
              items: [
                for (final model in NaiModel.values)
                  DropdownMenuItem(
                    value: model,
                    child: Text(
                      model.label,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _model = v;
                  if (!_scale.available(_source.$1, _source.$2, v)) {
                    _scale = EnhanceScale.original;
                  }
                  _error = null;
                });
              },
            ),
            if (_model != cfg.model)
              _hint(
                t(
                  'V5 Curated 的重绘和扩图使用 V4.5 Curated。',
                  'V5 Curated uses V4.5 Curated for inpainting and outpainting.',
                ),
              ),
            if (_tool == ImageTool.enhance)
              _enhanceOptions()
            else if (cfg.model.isV4Family)
              _slider(
                t('重绘强度', 'Inpaint strength'),
                _infill,
                (v) => _infill = v,
              ),
            PromptTagField(
              app: c,
              model: cfg.model,
              controller: _prompt,
              minLines: 3,
              maxLines: 6,
              style: style,
              decoration: InputDecoration(
                labelText: t('正向提示词', 'Prompt'),
                alignLabelWithHint: true,
              ),
            ),
            if (!cfg.isV5Medium)
              PromptTagField(
                app: c,
                model: cfg.model,
                controller: _negative,
                minLines: 2,
                maxLines: 5,
                style: style,
                decoration: InputDecoration(
                  labelText: t('反向提示词', 'Undesired content'),
                  alignLabelWithHint: true,
                ),
              ),
            if (meta != null && meta.prompt.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: StudioTopPill(
                  icon: Icons.history_rounded,
                  label: t('使用原图提示词', 'Use original prompt'),
                  onTap: () {
                    _prompt.text = meta.prompt;
                    _negative.text = meta.negative;
                    setState(() => _error = null);
                  },
                ),
              ),
            if (hasRefs)
              StudioSwitchRow(
                label: t('使用创作页参考图', 'Use Studio references'),
                value: _refs,
                onChanged: (v) => setState(() => _refs = v),
              ),
            _hint(
              t(
                '沿用创作页参数 · ${cfg.effectiveSteps} 步 · $roles 个角色\n编辑结果会显示在创作页，草稿保持不变。',
                'Studio settings · ${cfg.effectiveSteps} steps · $roles characters\nThis edit preserves the Studio draft.',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _canvas() => ColoredBox(
    key: _canvasKey,
    color: StudioPalette.of(context).canvasBg,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: IndexedStack(
        sizing: StackFit.expand,
        index: _tool.paints ? _tool.index : 2,
        children: [
          for (final tool in [ImageTool.inpaint, ImageTool.outpaint])
            if (_visited.contains(tool))
              InpaintEditor(
                bytes: widget.bytes,
                zh: zh,
                outpaint: tool == ImageTool.outpaint,
                controller: tool == ImageTool.outpaint ? _expand : _paint,
              )
            else
              const SizedBox.shrink(),
          if (_tool.paints)
            const SizedBox.shrink()
          else
            InteractiveViewer(
              maxScale: 8,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Image.memory(
                  widget.bytes,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _compactCanvas() => LayoutBuilder(
    builder: (_, box) {
      // The keyboard can still be closing when the preview becomes visible.
      // Leave room for the paint controls and a usable patch of canvas.
      final height = _tool.paints
          ? math.max(240.0, box.maxHeight)
          : box.maxHeight;
      return SingleChildScrollView(
        primary: false,
        child: SizedBox(height: height, child: _canvas()),
      );
    },
  );

  Widget _footer() => ListenableBuilder(
    listenable: _editor,
    builder: (_, _) {
      final subscription = c.subscription;
      final request = _request();
      final price = request.estimate(
        isOpus:
            subscription?.tier == SubscriptionTier.opus &&
            subscription?.active == true,
        usage: c.subscriptionStale ? null : subscription?.usage,
        newEncodings: c.vibeCache.pendingCount(
          request.inputs,
          request.effective.model,
          c.imageBaseUrl,
        ),
        maskSize: _tool.paints ? _editor.requestSize : null,
      );
      return Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: StudioPalette.of(context).hairline),
          ),
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (_error != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 58),
                child: SingleChildScrollView(
                  child: Text(
                    _error!,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
            StudioGenerateButton(
              shortcuts: c.workflow.shortcuts,
              label: _busy
                  ? c.strings.t('处理中', 'Processing')
                  : c.strings.t('开始处理', 'Apply'),
              costBadge: price == null
                  ? c.strings.t('费用待定', 'Cost varies')
                  : (price == 0
                        ? c.strings.t('Opus 免费', 'Free')
                        : '≈ $price Anlas'),
              loading: _busy,
              onTap: _run,
            ),
          ],
        ),
      );
    },
  );

  Widget _header(bool compact) {
    final p = StudioPalette.of(context);
    final t = c.strings.t;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_fix_high_outlined,
                size: 17,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 7),
              Text(
                t('图片工具', 'Image tools'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${_source.$1} × ${_source.$2}',
                  style: StudioFonts.monoStyle(size: 11, color: p.mutedText),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              StudioTopPill(
                icon: Icons.draw_outlined,
                label: compact ? null : t('画布', 'Canvas'),
                tooltip: t('在画布中编辑原图', 'Edit source on canvas'),
                onTap: () async {
                  final applied = await showCanvasEditor(
                    context,
                    c,
                    bytes: widget.bytes,
                  );
                  if (applied && mounted) Navigator.of(context).pop(true);
                },
              ),
              IconButton(
                tooltip: t('关闭', 'Close'),
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: _requestClose,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (compact)
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final tool in ImageTool.values)
                  StudioTopPill(
                    icon: tool.icon,
                    label: tool.title(zh),
                    active: tool == _tool,
                    accent: tool == _tool,
                    onTap: () {
                      if (tool == _tool) return;
                      _dialogFocus.requestFocus();
                      setState(() {
                        _tool = tool;
                        _visited.add(tool);
                        _error = null;
                      });
                    },
                  ),
              ],
            )
          else
            StudioSegment<ImageTool>(
              selected: _tool,
              compact: compact,
              items: [
                for (final tool in ImageTool.values)
                  (value: tool, label: tool.title(zh), icon: tool.icon),
              ],
              onChanged: (tool) {
                if (tool == _tool) return;
                _dialogFocus.requestFocus();
                setState(() {
                  _tool = tool;
                  _visited.add(tool);
                  _error = null;
                });
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = StudioPalette.of(context);
    final keys = ShortcutBindings(c.workflow.shortcuts);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) {
          unawaited(_requestClose());
        }
      },
      child: CallbackShortcuts(
        bindings: {keys.activator(ShortcutAction.submit): _run},
        child: Focus(
          focusNode: _dialogFocus,
          autofocus: true,
          child: Dialog(
            backgroundColor: p.panelBg,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 14,
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 1060,
              height: math.min(720.0, MediaQuery.sizeOf(context).height * 0.92),
              child: AbsorbPointer(
                absorbing: _busy,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final compact = box.maxWidth < 720;
                    final stacked = compact || box.maxHeight < 450;
                    if (stacked) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _header(compact),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                            child: StudioSegment<bool>(
                              items: [
                                (
                                  value: false,
                                  label: c.strings.t('画布预览', 'Canvas'),
                                  icon: Icons.brush_outlined,
                                ),
                                (
                                  value: true,
                                  label: c.strings.t('工具参数', 'Settings'),
                                  icon: Icons.tune_rounded,
                                ),
                              ],
                              selected: _mobileInspector,
                              onChanged: (v) {
                                if (v == _mobileInspector) return;
                                _dialogFocus.requestFocus();
                                setState(() => _mobileInspector = v);
                              },
                            ),
                          ),
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                // Both paint controllers render from the mounted
                                // editors, including when Apply is tapped here.
                                Visibility(
                                  visible: !_mobileInspector,
                                  maintainState: true,
                                  child: _compactCanvas(),
                                ),
                                if (_mobileInspector)
                                  SingleChildScrollView(
                                    key: ValueKey('mobile-$_tool'),
                                    child: _inspector(),
                                  ),
                              ],
                            ),
                          ),
                          _footer(),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _header(compact),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(child: _canvas()),
                              VerticalDivider(width: 1, color: p.hairline),
                              SizedBox(
                                width: 310,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: SingleChildScrollView(
                                        key: ValueKey(_tool),
                                        child: _inspector(),
                                      ),
                                    ),
                                    _footer(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
