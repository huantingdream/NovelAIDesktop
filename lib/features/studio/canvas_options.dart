part of 'canvas_editor_dialog.dart';

extension _CanvasOptions on _CanvasEditorState {
  Future<bool> _optionDialog(
    String title,
    Widget Function(StateSetter) build, {
    bool Function()? valid,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, set) => AlertDialog(
              scrollable: true,
              title: Text(title),
              content: SizedBox(width: 310, child: build(set)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(t('取消', 'Cancel')),
                ),
                FilledButton(
                  onPressed: (valid?.call() ?? true)
                      ? () => Navigator.pop(ctx, true)
                      : null,
                  child: Text(t('确定', 'Apply')),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _rename(int i) async {
    var name = doc.layers[i].name;
    final ok = await _optionDialog(
      t('重命名图层', 'Rename layer'),
      (set) => TextFormField(
        initialValue: name,
        autofocus: true,
        maxLength: 80,
        onChanged: (v) => set(() => name = v.trim()),
      ),
      valid: () => name.isNotEmpty,
    );
    if (ok && mounted) {
      mutate(() {
        doc.select(i);
        doc.update(doc.active.copyWith(name: name));
      }, reset: true);
    }
  }

  Future<void> _palette(bool adjust) async {
    if (adjust && transform?.changed == true) {
      refresh(
        () => message = t('请先应用或取消变形。', 'Apply or cancel the transform first.'),
      );
      return;
    }
    final initial = HSVColor.fromColor(color);
    double h = adjust ? 0 : initial.hue,
        s = adjust ? 1 : initial.saturation,
        v = adjust ? 1 : initial.value;
    Color swatch() => HSVColor.fromAHSV(1, h, s, v).toColor();
    final ok = await _optionDialog(
      adjust ? t('调整图层 HSV', 'Adjust layer HSV') : t('调色板', 'Color palette'),
      (set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!adjust) ...[
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: swatch(),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '#${swatch().toARGB32().toRadixString(16).substring(2).toUpperCase()}',
              style: StudioFonts.monoStyle(size: 12),
            ),
          ] else
            _text(
              selection == null
                  ? t('调整当前图层的全部像素。', 'Adjust the active layer.')
                  : t('仅调整当前图层的选区。', 'Adjust only the selected region.'),
            ),
          _bar(
            t('色相', 'Hue'),
            h,
            adjust ? -180 : 0,
            adjust ? 180 : 360,
            (val) => set(() => h = val),
            suffix: '${h.round()}°',
          ),
          _bar(
            t('饱和度', 'Saturation'),
            s,
            0,
            adjust ? 2 : 1,
            (val) => set(() => s = val),
            suffix: '${(100 * s).round()}%',
          ),
          _bar(
            t('明度', 'Value'),
            v,
            0,
            adjust ? 2 : 1,
            (val) => set(() => v = val),
            suffix: '${(100 * v).round()}%',
          ),
        ],
      ),
    );
    if (!ok || !mounted) return;
    if (adjust) {
      await run(
        () => doc.editPixels(
          selection: selection,
          hue: h,
          saturation: s,
          brightness: v,
        ),
      );
    } else {
      refresh(() => color = swatch());
    }
  }

  Future<void> _resize() async {
    if (transform?.changed == true) {
      refresh(
        () => message = t('请先应用或取消变形。', 'Apply or cancel the transform first.'),
      );
      return;
    }
    var width = doc.width, height = doc.height;
    int? left, top;
    var generation = 0;
    bool valid() => CanvasDocument.canFit(width, height, doc.layers.length);
    final ok = await _optionDialog(t('画布尺寸', 'Resize canvas'), (set) {
      Widget field(String name, int? initial, ValueChanged<int?> change) =>
          Expanded(
            child: TextFormField(
              key: ValueKey((name, generation)),
              initialValue: initial?.toString(),
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              onChanged: (v) => set(() => change(int.tryParse(v.trim()))),
              decoration: InputDecoration(
                isDense: true,
                labelText: name,
                hintText: t('居中', 'Center'),
              ),
            ),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _text(
            t(
              '调整画布边界。正偏移向右或向下移动原图，留空居中。',
              'Resize the bounds. Positive offsets shift the artwork right or down. Leave blank to center.',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              field(t('宽度', 'Width'), width, (v) => width = v ?? 0),
              const SizedBox(width: 10),
              field(t('高度', 'Height'), height, (v) => height = v ?? 0),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              field(t('水平偏移', 'X offset'), left, (v) => left = v),
              const SizedBox(width: 10),
              field(t('垂直偏移', 'Y offset'), top, (v) => top = v),
            ],
          ),
          TextButton(
            onPressed: () => set(() {
              final ratio = math.min(
                1.0,
                math.min(
                  2048 / math.max(1, math.max(width, height)),
                  math.sqrt(3145728 / math.max(1, width * height)),
                ),
              );
              int snap(int n) =>
                  ((n * ratio / 64).round() * 64).clamp(64, 2048);
              width = snap(width);
              height = snap(height);
              if (width * height > 3145728) {
                height = 3145728 ~/ width ~/ 64 * 64;
              }
              left = top = null;
              generation++;
            }),
            child: Text(t('对齐生图尺寸', 'Snap to generation size')),
          ),
          if (!valid())
            _text(
              t(
                '每边最多 4096 像素。大画布可先合并图层。',
                'Limit each side to 4096 px. Merge layers first for larger sizes.',
              ),
            ),
        ],
      );
    }, valid: valid);
    if (!mounted || !ok) return;
    final shift = Offset(
      (left ?? (width - doc.width) ~/ 2).toDouble(),
      (top ?? (height - doc.height) ~/ 2).toDouble(),
    );
    await run(() async {
      await doc.resize(width, height, shift);
      clearSelection();
      resetView();
      showPanel = false;
    });
  }
}
