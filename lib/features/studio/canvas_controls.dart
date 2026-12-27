part of 'canvas_editor_dialog.dart';

const _toolKeys = {
  CanvasTool.draw: LogicalKeyboardKey.keyB,
  CanvasTool.erase: LogicalKeyboardKey.keyE,
  CanvasTool.fill: LogicalKeyboardKey.keyG,
  CanvasTool.select: LogicalKeyboardKey.keyS,
  CanvasTool.lasso: LogicalKeyboardKey.keyL,
  CanvasTool.picker: LogicalKeyboardKey.keyC,
  CanvasTool.blur: LogicalKeyboardKey.keyR,
  CanvasTool.clone: LogicalKeyboardKey.keyJ,
  CanvasTool.transform: LogicalKeyboardKey.keyT,
  CanvasTool.pan: LogicalKeyboardKey.keyH,
};

const _toolData = {
  CanvasTool.draw: (Icons.brush_outlined, '画笔', 'Draw'),
  CanvasTool.erase: (Icons.auto_fix_normal_outlined, '橡皮擦', 'Erase'),
  CanvasTool.fill: (Icons.format_color_fill_outlined, '填充', 'Fill'),
  CanvasTool.select: (Icons.crop_free_rounded, '矩形选区', 'Rectangle'),
  CanvasTool.lasso: (Icons.gesture_rounded, '套索', 'Lasso'),
  CanvasTool.picker: (Icons.colorize_rounded, '取色', 'Pick color'),
  CanvasTool.blur: (Icons.blur_on_rounded, '模糊', 'Blur'),
  CanvasTool.clone: (Icons.content_copy_rounded, '仿制图章', 'Clone stamp'),
  CanvasTool.transform: (
    Icons.open_with_rounded,
    '移动与变形',
    'Move and transform',
  ),
  CanvasTool.pan: (Icons.pan_tool_outlined, '平移画布', 'Pan'),
};
const _blends = {
  BlendMode.srcOver: ('正常', 'Normal'),
  BlendMode.multiply: ('正片叠底', 'Multiply'),
  BlendMode.screen: ('滤色', 'Screen'),
  BlendMode.overlay: ('叠加', 'Overlay'),
  BlendMode.darken: ('变暗', 'Darken'),
  BlendMode.lighten: ('变亮', 'Lighten'),
  BlendMode.softLight: ('柔光', 'Soft light'),
  BlendMode.hardLight: ('强光', 'Hard light'),
  BlendMode.colorDodge: ('颜色减淡', 'Color dodge'),
  BlendMode.colorBurn: ('颜色加深', 'Color burn'),
  BlendMode.difference: ('差值', 'Difference'),
  BlendMode.hue: ('色相', 'Hue'),
  BlendMode.saturation: ('饱和度', 'Saturation'),
  BlendMode.color: ('颜色', 'Color'),
  BlendMode.luminosity: ('明度', 'Luminosity'),
};

extension _CanvasControls on _CanvasEditorState {
  Widget _icon(
    IconData icon,
    String label,
    VoidCallback? action, {
    bool selected = false,
    Key? key,
  }) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: 34,
      child: IconButton(
        key: key,
        tooltip: label,
        onPressed: action,
        icon: Icon(icon, size: 18),
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
          foregroundColor: selected ? cs.primary : cs.onSurfaceVariant,
          backgroundColor: cs.primary.withValues(alpha: selected ? .16 : 0),
        ),
      ),
    );
  }

  Widget _text(String value, {bool title = false}) => Text(
    value,
    style: title
        ? Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w700)
        : Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: StudioPalette.of(context).mutedText),
  );

  Widget _bar(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> set, {
    String? suffix,
    ValueChanged<double>? end,
  }) {
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              onChanged: set,
              onChangeEnd: end,
            ),
          ),
          Text(
            suffix ?? value.round().toString(),
            style: StudioFonts.monoStyle(size: 11),
          ),
        ],
      ),
    );
  }

  Widget _colorButton() => Tooltip(
    message: t('调色板', 'Color palette'),
    child: InkWell(
      onTap: () => _palette(false),
      child: Container(
        width: 25,
        height: 25,
        margin: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: Theme.of(context).colorScheme.outline),
          borderRadius: BorderRadius.circular(7),
        ),
      ),
    ),
  );
  Widget _toolButtons() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _colorButton(),
      for (final entry in _toolData.entries)
        _icon(
          entry.value.$1,
          '${t(entry.value.$2, entry.value.$3)} · ${_toolKeys[entry.key]!.keyLabel}',
          () => choose(entry.key),
          selected: tool == entry.key,
          key: ValueKey('paint-${entry.key.name}'),
        ),
    ],
  );

  Widget _header(bool compact) {
    final apply = FilledButton(
      key: const ValueKey('canvas-apply'),
      onPressed: useForGeneration,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 34),
      ),
      child: FittedBox(child: Text(t('用于图生图', 'Use as base'))),
    );
    final undo = _icon(
      Icons.undo_rounded,
      t('撤销', 'Undo'),
      doc.canUndo || transform?.changed == true ? () => history(false) : null,
    );
    final redo = _icon(
      Icons.redo_rounded,
      t('重做', 'Redo'),
      doc.canRedo ? () => history(true) : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: Row(
        children: [
          _icon(Icons.close_rounded, t('关闭画布', 'Close canvas'), close),
          if (!compact) ...[
            const SizedBox(width: 5),
            _text(t('画布', 'Canvas'), title: true),
            const SizedBox(width: 10),
            _toolButtons(),
            const Spacer(),
          ],
          undo,
          redo,
          _icon(
            Icons.file_download_outlined,
            t('导出 PNG', 'Export PNG'),
            export,
          ),
          if (compact)
            _icon(
              Icons.layers_outlined,
              t('工具与图层', 'Tools and layers'),
              () => refresh(() => showPanel = !showPanel),
              selected: showPanel,
              key: const ValueKey('canvas-panel'),
            ),
          const SizedBox(width: 4),
          if (compact) Expanded(child: apply) else apply,
        ],
      ),
    );
  }

  Widget _footer(bool compact) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Row(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${doc.width} × ${doc.height}',
                  style: StudioFonts.monoStyle(size: 11),
                ),
                if (!compact || (selection == null && transform == null)) ...[
                  const SizedBox(width: 12),
                  _text(t(_toolData[tool]!.$2, _toolData[tool]!.$3)),
                ],
              ],
            ),
          ),
        ),
        if (transform != null) ...[
          _icon(
            Icons.close_rounded,
            t('取消变形', 'Cancel transform'),
            () => refresh(clearSelection),
          ),
          _icon(
            Icons.done_rounded,
            t('应用变形', 'Apply transform'),
            () => run(commitTransform),
            selected: true,
          ),
        ] else if (selection != null) ...[
          _icon(
            Icons.deselect_rounded,
            t('取消选区', 'Deselect'),
            () => refresh(clearSelection),
          ),
          _icon(
            Icons.open_with_rounded,
            t('变形选区', 'Transform selection'),
            () => choose(CanvasTool.transform),
          ),
        ],
        if (!compact)
          _icon(Icons.crop_rounded, t('画布尺寸', 'Resize canvas'), _resize),
        _icon(
          Icons.remove,
          t('缩小', 'Zoom out'),
          zoom <= 1 ? null : () => magnify(.8),
        ),
        TextButton(
          onPressed: () => refresh(resetView),
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 32),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            '${(zoom * 100).round()}%',
            style: StudioFonts.monoStyle(size: 11),
          ),
        ),
        _icon(
          Icons.add,
          t('放大', 'Zoom in'),
          zoom >= 24 ? null : () => magnify(1.25),
        ),
      ],
    ),
  );

  Widget workspace(BoxConstraints box) {
    final compact = box.maxWidth < 830;
    final panel = Material(
      color: StudioPalette.of(context).panelBg,
      child: ListView(
        primary: false,
        padding: const EdgeInsets.all(12),
        children: [
          Row(
            children: [
              Expanded(child: _text(t('工具属性', 'Tool settings'), title: true)),
              _icon(
                Icons.tune_rounded,
                t('调整图层 HSV', 'Adjust layer HSV'),
                () => _palette(true),
              ),
              _icon(Icons.crop_rounded, t('画布尺寸', 'Resize canvas'), _resize),
              if (compact)
                _icon(
                  Icons.done_rounded,
                  t('返回绘制', 'Back to canvas'),
                  () => refresh(() => showPanel = false),
                ),
            ],
          ),
          _properties(),
          const Divider(height: 20),
          _layers(),
        ],
      ),
    );
    return Column(
      children: [
        _header(compact),
        const Divider(height: 1),
        if (compact && box.maxHeight >= 180)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _toolButtons(),
          ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact || !showPanel)
                Expanded(
                  child: Column(
                    children: [
                      Expanded(child: paper()),
                      if (box.maxHeight >= 155) _footer(compact),
                    ],
                  ),
                ),
              if (!compact) ...[
                const VerticalDivider(width: 1),
                SizedBox(width: 268, child: panel),
              ] else if (showPanel)
                Expanded(child: panel),
            ],
          ),
        ),
      ],
    );
  }

  Widget _properties() {
    final tx = transform;
    if (tx != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _text(
            t(
              '拖动移动，右下角缩放。Shift 等比缩放，Alt 从中心缩放。',
              'Drag to move or use the corner to scale. Shift locks proportions. Alt scales from the center.',
            ),
          ),
          _bar(
            t('横向', 'Width'),
            tx.scaleX,
            .05,
            5,
            (v) => refresh(() => tx.scaleX = v),
            suffix: '${(100 * tx.scaleX).round()}%',
          ),
          _bar(
            t('纵向', 'Height'),
            tx.scaleY,
            .05,
            5,
            (v) => refresh(() => tx.scaleY = v),
            suffix: '${(100 * tx.scaleY).round()}%',
          ),
          _bar(
            t('旋转', 'Rotate'),
            tx.angle,
            -math.pi,
            math.pi,
            (v) => refresh(() => tx.angle = v),
            suffix: '${(tx.angle * 180 / math.pi).round()}°',
          ),
          Row(
            children: [
              TextButton(
                onPressed: () => refresh(clearSelection),
                child: Text(t('取消', 'Cancel')),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => run(commitTransform),
                child: Text(t('应用变形', 'Apply')),
              ),
            ],
          ),
        ],
      );
    }
    if (tool == CanvasTool.fill) {
      return _bar(
        t('容差', 'Tolerance'),
        tolerance,
        0,
        255,
        (v) => refresh(() => tolerance = v),
      );
    }
    if (tool == CanvasTool.select || tool == CanvasTool.lasso) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _text(
            t(
              '画出选区后可以局部绘制、填充或移动变形。',
              'Draw a selection to limit painting, fill or transform.',
            ),
          ),
          if (selection != null)
            Wrap(
              children: [
                TextButton(
                  onPressed: () => choose(CanvasTool.transform),
                  child: Text(t('变形', 'Transform')),
                ),
                TextButton(
                  onPressed: () => refresh(clearSelection),
                  child: Text(t('取消选区', 'Deselect')),
                ),
              ],
            ),
        ],
      );
    }
    if (tool == CanvasTool.picker) {
      return _text(t('点画面取色后会自动切回画笔。', 'Pick a color to return to the brush.'));
    }
    if (tool == CanvasTool.pan) {
      return _text(t('先放大画面，然后拖动平移。', 'Zoom in first, then drag to pan.'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (tool == CanvasTool.clone)
          cloneSource == null
              ? _text(
                  t(
                    '先点击取样，再绘制。Alt 点击可重新取样。',
                    'Tap to sample, then draw. Alt-click to resample.',
                  ),
                )
              : TextButton(
                  onPressed: () => refresh(() => cloneSource = null),
                  child: Text(t('重新取样', 'Reset source')),
                ),
        _bar(
          t('笔刷', 'Size'),
          diameter,
          1,
          384,
          (v) => refresh(() => diameter = v),
          suffix: '${diameter.round()} px',
        ),
        _bar(
          t('力度', 'Strength'),
          intensity,
          .01,
          1,
          (v) => refresh(() => intensity = v),
          suffix: '${(intensity * 100).round()}%',
        ),
        DropdownButtonFormField<BrushTip>(
          key: ValueKey('brush-tip-${tip.name}'),
          initialValue: tip,
          isExpanded: true,
          isDense: true,
          decoration: InputDecoration(labelText: t('笔刷形状', 'Brush Tip')),
          style: Theme.of(context).textTheme.bodyMedium,
          items: [
            for (final item in BrushTip.values)
              DropdownMenuItem(
                value: item,
                child: Text(switch (item) {
                  BrushTip.round => t('圆头', 'Round'),
                  BrushTip.soft => t('柔边', 'Soft'),
                  BrushTip.square => t('方头', 'Square'),
                }),
              ),
          ],
          onChanged: (v) {
            if (v != null) refresh(() => tip = v);
          },
        ),
        const SizedBox(height: 4),
        StudioSwitchRow(
          label: t('压感支持', 'Pressure sensitivity'),
          value: pressure,
          onChanged: (v) => refresh(() => pressure = v),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final hex in const [
              0xff222530,
              0xffffffff,
              0xffed6768,
              0xffffbb5e,
              0xff7acb83,
              0xff61b7ea,
              0xff9071dc,
              0xffe276bc,
            ])
              InkWell(
                onTap: () => refresh(() => color = Color(hex)),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Color(hex),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: color == Color(hex)
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.outline,
                      width: color == Color(hex) ? 3 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _layers() {
    final active = doc.active;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _text(t('图层', 'Layers'), title: true)),
            _icon(
              Icons.add_rounded,
              t('新建图层', 'New layer'),
              doc.canAdd
                  ? () => mutate(() {
                      doc.add(
                        t(
                          '图层 ${doc.layers.length + 1}',
                          'Layer ${doc.layers.length + 1}',
                        ),
                      );
                    }, reset: true)
                  : null,
              key: const ValueKey('canvas-add-layer'),
            ),
            _icon(
              Icons.add_photo_alternate_outlined,
              t('导入图片图层', 'Add image layer'),
              doc.canAdd ? () => importLayer(false) : null,
            ),
            Tooltip(
              message: t('添加 3D 投影', 'Add 3D projection'),
              child: _icon(
                Icons.view_in_ar_outlined,
                t('添加 3D 投影', 'Add 3D projection'),
                doc.canAdd ? () => importLayer(true) : null,
              ),
            ),
          ],
        ),
        if (!doc.canAdd)
          _text(t('已达当前画幅的图层上限。', 'Layer limit reached for this size.')),
        const SizedBox(height: 6),
        DropdownButtonFormField<BlendMode>(
          key: ValueKey('layer-blend-${doc.index}-${active.mode.name}'),
          initialValue: active.mode,
          isExpanded: true,
          isDense: true,
          decoration: InputDecoration(labelText: t('混合模式', 'Blend Mode')),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontFamily: zh
                ? (DesktopPlatform.isMacOS || DesktopPlatform.isIOS
                      ? 'PingFang SC'
                      : 'Microsoft YaHei UI')
                : StudioFonts.ui,
            fontFamilyFallback: StudioFonts.cjkFallback,
          ),
          items: [
            for (final item in _blends.entries)
              DropdownMenuItem(
                value: item.key,
                child: Text(t(item.value.$1, item.value.$2)),
              ),
          ],
          onChanged: (v) {
            if (v != null) mutate(() => doc.update(active.copyWith(mode: v)));
          },
        ),
        _bar(
          t('不透明度', 'Opacity'),
          layerOpacity ?? active.opacity,
          0,
          1,
          (v) => refresh(() => layerOpacity = v),
          suffix: '${((layerOpacity ?? active.opacity) * 100).round()}%',
          end: (v) {
            layerOpacity = null;
            mutate(() => doc.update(active.copyWith(opacity: v)));
          },
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            _icon(
              Icons.arrow_upward_rounded,
              t('图层上移', 'Raise layer'),
              doc.index < doc.layers.length - 1
                  ? () => mutate(() => doc.reorder(1))
                  : null,
            ),
            _icon(
              Icons.arrow_downward_rounded,
              t('图层下移', 'Lower layer'),
              doc.index > 0 ? () => mutate(() => doc.reorder(-1)) : null,
            ),
            _icon(
              Icons.copy_outlined,
              t('复制图层', 'Duplicate layer'),
              doc.canAdd
                  ? () => mutate(
                      () => doc.add('${active.name} +', duplicate: true),
                      reset: true,
                    )
                  : null,
            ),
            _icon(
              Icons.merge_rounded,
              t('向下合并', 'Merge down'),
              doc.index > 0 &&
                      active.visible &&
                      doc.layers[doc.index - 1].visible
                  ? () => mutate(() => run(doc.mergeDown), reset: true)
                  : null,
            ),
            _icon(
              Icons.layers_clear_outlined,
              t('清空图层', 'Clear layer'),
              () => mutate(
                () => doc.update(active.copyWith(clear: true)),
                reset: true,
              ),
            ),
            _icon(
              Icons.delete_outline_rounded,
              t('删除图层', 'Delete layer'),
              doc.layers.length > 1
                  ? () => mutate(doc.delete, reset: true)
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (var i = doc.layers.length - 1; i >= 0; i--) _layer(i),
      ],
    );
  }

  Widget _layer(int i) {
    final layer = doc.layers[i];
    final palette = StudioPalette.of(context);
    return Material(
      color: i == doc.index ? palette.accentSoft : palette.panelBg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => mutate(() => doc.select(i), reset: true),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Row(
            children: [
              _icon(
                layer.visible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                layer.visible
                    ? t('隐藏图层', 'Hide layer')
                    : t('显示图层', 'Show layer'),
                () => mutate(() {
                  doc.select(i);
                  doc.update(layer.copyWith(visible: !layer.visible));
                }, reset: true),
              ),
              SizedBox.square(
                dimension: 32,
                child: ColoredBox(
                  color: palette.canvasBg,
                  child: RawImage(
                    image: layer.image,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  layer.name,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              _icon(
                Icons.edit_outlined,
                t('重命名图层', 'Rename layer'),
                () => _rename(i),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
