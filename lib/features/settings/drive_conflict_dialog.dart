import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/drive_models.dart';
import '../../core/models/prompt_models.dart';
import '../../core/theme/app_theme.dart';

class DriveConflictDialog extends StatefulWidget {
  const DriveConflictDialog({
    super.key,
    required this.details,
    required this.zh,
  });

  final List<DriveConflict> details;
  final bool zh;

  @override
  State<DriveConflictDialog> createState() => _DriveConflictDialogState();
}

class _DriveConflictDialogState extends State<DriveConflictDialog> {
  final _choices = <String, DriveConflictPolicy>{};
  bool get zh => widget.zh;
  bool get multiple => widget.details.length > 1;

  Widget _options([DriveConflict? item]) {
    final all = item == null;
    void choose(DriveConflictPolicy policy) {
      if (!multiple) {
        Navigator.pop(context, {widget.details.single.key: policy});
        return;
      }
      setState(() {
        if (item != null) {
          _choices[item.key] = policy;
        } else {
          for (final conflict in widget.details) {
            _choices[conflict.key] = policy;
          }
        }
      });
    }

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final (policy, label) in [
          (
            DriveConflictPolicy.local,
            all
                ? (zh ? '全部保留本地' : 'Keep all local')
                : (zh ? '保留本地' : 'Keep local'),
          ),
          (
            DriveConflictPolicy.remote,
            all
                ? (zh ? '全部接受远端' : 'Use all remote')
                : (zh ? '接受远端' : 'Use remote'),
          ),
          (
            DriveConflictPolicy.merge,
            all
                ? (zh ? '全部自动合并' : 'Auto-merge all')
                : (zh ? '自动合并' : 'Auto-merge'),
          ),
        ])
          if (item != null && _choices[item.key] == policy)
            FilledButton.icon(
              onPressed: () => choose(policy),
              icon: const Icon(Icons.check_rounded, size: 15),
              label: Text(label),
            )
          else
            OutlinedButton(onPressed: () => choose(policy), child: Text(label)),
      ],
    );
  }

  Widget _record(DriveConflict item) {
    final theme = Theme.of(context);
    Map<String, String> displayFields(Map<String, dynamic>? data) {
      if (item.kind == 'category' && data != null) {
        final cat = SnippetCategory.fromJson(data);
        final showDedicated =
            cat.dedicatedCharacterSlot ||
            (item.local?.containsKey('dedicatedCharacterSlot') ?? false) ||
            (item.remote?.containsKey('dedicatedCharacterSlot') ?? false);
        // Show effective values even when a legacy category omits the flags.
        data = {
          ...data,
          'singleCharacter': cat.singleCharacter,
          if (!cat.singleCharacter)
            'selectionMode': cat.selectionMode.label(zh),
          if (showDedicated)
            'dedicatedCharacterSlot': cat.dedicatedCharacterSlot,
        };
      }
      return _fields(data, zh);
    }

    final local = displayFields(item.local);
    final remote = displayFields(item.remote);
    final fields = {...local.keys, ...remote.keys}
      ..removeWhere((name) => local[name] == remote[name]);
    final kind = switch (item.kind) {
      'preset' => zh ? '预设' : 'Preset',
      'snippet' => zh ? '词块' : 'Snippet',
      'story' => zh ? '故事' : 'Story',
      'chapter' => zh ? '章节' : 'Chapter',
      'illustration' => zh ? '插图' : 'Illustration',
      'cover' => zh ? '封面' : 'Cover',
      'volume' => zh ? '卷' : 'Volume',
      'bookOrder' => zh ? '目录顺序' : 'Book order',
      'bookBody' => zh ? '整本正文' : 'Manuscript',
      'category' => zh ? '词块分类' : 'Category',
      'galleryCollection' => zh ? '画廊分类' : 'Gallery collection',
      'settings' => zh ? '生成默认值' : 'Generation defaults',
      'workflow' => zh ? '费用确认与快捷键' : 'Costs and shortcuts',
      'usage' => zh ? '生图用量' : 'Image usage',
      'storyUsage' => zh ? '写作用量' : 'Story usage',
      _ => zh ? '记录' : 'Record',
    };
    return Container(
      key: ValueKey(item.key),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudioPalette.of(context).elevatedBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: StudioPalette.of(context).hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                kind,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.kind == 'settings'
                      ? (zh ? '启动时使用的参数' : 'Startup settings')
                      : item.kind == 'workflow'
                      ? (zh ? '操作偏好' : 'Workflow')
                      : item.name,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          if (item.local == null || item.remote == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                item.local == null
                    ? (zh ? '本地已删除，远端有修改' : 'Deleted locally, edited remotely')
                    : (zh ? '远端已删除，本地有修改' : 'Deleted remotely, edited locally'),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          for (final field in fields)
            _FieldDiff(
              key: ValueKey(field),
              label: field,
              local: local[field],
              remote: remote[field],
              zh: zh,
            ),
          if (multiple) ...[const SizedBox(height: 12), _options(item)],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.details.length;
    final theme = Theme.of(context);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 860),
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
      title: Row(
        children: [
          Icon(
            Icons.merge_type_rounded,
            color: theme.colorScheme.primary,
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              zh
                  ? 'Drive 同步发现 $count 项冲突'
                  : 'Drive found $count conflict${multiple ? 's' : ''}',
              style: theme.textTheme.headlineSmall,
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
      content: SizedBox(
        width: 824,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.min(
              560.0,
              MediaQuery.sizeOf(context).height * 0.62,
            ),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: count + 1,
            itemBuilder: (_, index) {
              if (index > 0) return _record(widget.details[index - 1]);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh ? '仅显示不同的字段。每项选择适用于整条记录。自动合并优先保留较新版本，重复的用量记录保留本地版本。' : 'Only changed fields are shown. Each choice applies to the whole record. Auto-merge favors newer versions and keeps local usage records for duplicate IDs.',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (multiple) ...[const SizedBox(height: 10), _options()],
                ],
              );
            },
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(12, 4, 18, 12),
      actions: [
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (multiple)
              Text(
                zh
                    ? '已选 ${_choices.length} / $count'
                    : '${_choices.length} / $count selected',
                style: theme.textTheme.bodySmall,
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            if (multiple)
              FilledButton(
                onPressed: _choices.length == count
                    ? () => Navigator.pop(context, _choices)
                    : null,
                child: Text(zh ? '应用并同步' : 'Apply and sync'),
              )
            else
              _options(widget.details.single),
          ],
        ),
      ],
    );
  }
}

class _FieldDiff extends StatefulWidget {
  const _FieldDiff({
    super.key,
    required this.label,
    required this.local,
    required this.remote,
    required this.zh,
  });

  final String label;
  final String? local;
  final String? remote;
  final bool zh;

  @override
  State<_FieldDiff> createState() => _FieldDiffState();
}

class _FieldDiffState extends State<_FieldDiff> {
  bool expanded = false;
  static const _previewLength = 220;

  // Start near the first edit, even when it is deep inside a long story.
  late final int _start = _previewStart();

  int _previewStart() {
    final a = widget.local ?? '';
    final b = widget.remote ?? '';
    var index = 0;
    while (index < a.length &&
        index < b.length &&
        a.codeUnitAt(index) == b.codeUnitAt(index)) {
      index++;
    }
    return index > 64 ? index - 64 : 0;
  }

  String _preview(String value) {
    if (expanded || value.length <= _previewLength) return value;
    var first = _start;
    var last = first + _previewLength;
    if (first > 0 && (value.codeUnitAt(first) & 0xfc00) == 0xdc00) first--;
    if (last >= value.length) {
      last = value.length;
    } else if ((value.codeUnitAt(last) & 0xfc00) == 0xdc00) {
      last++;
    }
    return '${first > 0 ? '…' : ''}${value.substring(first, last)}${last < value.length ? '…' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final theme = Theme.of(context);
    final long =
        (widget.local?.length ?? 0) > _previewLength ||
        (widget.remote?.length ?? 0) > _previewLength;
    Widget side(bool local) {
      final value = local ? widget.local : widget.remote;
      final color = local
          ? theme.colorScheme.primary
          : theme.colorScheme.secondary;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              local ? (zh ? '本地' : 'Local') : (zh ? '远端' : 'Remote'),
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
            const SizedBox(height: 3),
            Text(
              value == null || value.isEmpty ? '—' : _preview(value),
              style: StudioFonts.monoStyle(color: theme.colorScheme.onSurface),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.label, style: theme.textTheme.labelLarge),
              ),
              if (long)
                TextButton(
                  onPressed: () => setState(() => expanded = !expanded),
                  child: Text(
                    expanded
                        ? (zh ? '收起' : 'Collapse')
                        : (zh ? '展开全文' : 'Show full text'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          LayoutBuilder(
            builder: (_, constraints) => constraints.maxWidth < 480
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      side(true),
                      const SizedBox(height: 5),
                      side(false),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: side(true)),
                      const SizedBox(width: 8),
                      Expanded(child: side(false)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// Flatten nested preset values, character slots and story entries before
// comparing so identical subfields stay hidden, even for separate JSON maps.
Map<String, String> _fields(Map<String, dynamic>? data, bool zh) {
  final result = <String, String>{};
  void visit(String path, String key, Object? value) {
    if (value == null) return;
    if (value is Map) {
      for (final entry in value.entries) {
        final field = entry.key.toString();
        if (path.isEmpty &&
            const {
              'id',
              'createdAt',
              'updatedAt',
              'createdAtMs',
              'updatedAtMs',
            }.contains(field)) {
          continue;
        }
        final label = _labels[field];
        final title = label == null
            ? field
            : zh
            ? label.$1
            : label.$2;
        final prefix = path.isEmpty ? '' : '$path · ';
        visit(field == 'values' ? path : '$prefix$title', field, entry.value);
      }
    } else if (value is List) {
      if (value.any((item) => item is Map)) {
        for (var i = 0; i < value.length; i++) {
          visit('$path #${i + 1}', key, value[i]);
        }
      } else if (value.isNotEmpty) {
        final items = key == 'clearWhenEmpty'
            ? value.map((item) {
                final label = _labels[item];
                return label == null
                    ? item
                    : zh
                    ? label.$1
                    : label.$2;
              })
            : value;
        result[path] = items.join(zh ? '、' : ', ');
      }
    } else if (key == 'target') {
      result[path] = SnippetTarget.fromString(value.toString()).label(zh);
    } else if (value is bool) {
      result[path] = value ? (zh ? '是' : 'Yes') : (zh ? '否' : 'No');
    } else if ((key == 'time' || key == 'createdAtMs') &&
        value is int &&
        value.abs() <= 8640000000000000) {
      result[path] = DateTime.fromMillisecondsSinceEpoch(value).toString();
    } else {
      result[path] = value.toString();
    }
  }

  visit('', '', data);
  return result;
}

const _labels = {
  'name': ('名称', 'Name'),
  'title': ('标题', 'Title'),
  'group': ('分组', 'Group'),
  'category': ('分类', 'Category'),
  'subgroups': ('子分组', 'Subgroups'),
  'subgroup': ('子分组', 'Subgroup'),
  'target': ('插入位置', 'Target'),
  'singleCharacter': ('角色单选', 'One character per slot'),
  'selectionMode': ('插入模式', 'Selection mode'),
  'dedicatedCharacterSlot': ('独立角色槽位', 'Dedicated character slot'),
  'content': ('内容', 'Content'),
  'book': ('书籍', 'Book'),
  'chapters': ('章节', 'Chapters'),
  'volumes': ('分卷', 'Volumes'),
  'volumeId': ('所属卷', 'Volume'),
  'text': ('章节正文', 'Chapter text'),
  'outline': ('全书大纲', 'Book outline'),
  'summary': ('章节摘要', 'Chapter summary'),
  'length': ('章节长度', 'Chapter length'),
  'pinned': ('置顶', 'Pinned'),
  'parentId': ('主词块', 'Parent snippet'),
  'branchGroup': ('分支组', 'Branch group'),
  'branchDefault': ('默认分支', 'Default branch'),
  'branchModes': ('分支模式', 'Branch modes'),
  'sortOrder': ('排序', 'Order'),
  'style': ('风格', 'Style'),
  'prompt': ('正向提示词', 'Prompt'),
  'originalPrompt': ('原始提示词', 'Original prompt'),
  'quality': ('质量词', 'Quality tags'),
  'negative': ('反向提示词', 'Negative prompt'),
  'model': ('模型', 'Model'),
  'confirmCost': ('费用确认', 'Confirm spending'),
  'threshold': ('确认阈值', 'Confirmation threshold'),
  'shortcuts': ('快捷键', 'Shortcuts'),
  'width': ('宽度', 'Width'),
  'height': ('高度', 'Height'),
  'steps': ('步数', 'Steps'),
  'guidance': ('引导强度', 'Guidance'),
  'sampler': ('采样器', 'Sampler'),
  'noiseSchedule': ('噪声调度', 'Noise schedule'),
  'cfgRescale': ('CFG 重缩放', 'CFG rescale'),
  'nSamples': ('单批张数', 'Batch size'),
  'batchMode': ('批量模式', 'Batch mode'),
  'v5Effort': ('V5 推理档位', 'V5 effort'),
  'v5Quality': ('V5 质量词档位', 'V5 quality'),
  'transparentBackground': ('透明背景', 'Transparent background'),
  'img2img': ('图生图', 'Image to image'),
  'strength': ('强度', 'Strength'),
  'noise': ('噪声', 'Noise'),
  'colorCorrect': ('色彩校正', 'Color correction'),
  'extraNoiseSeed': ('噪声种子', 'Noise seed'),
  'varietyPlus': ('多样性', 'Variety+'),
  'smea': ('SMEA', 'SMEA'),
  'smeaDyn': ('SMEA 动态模式', 'SMEA DYN'),
  'clearWhenEmpty': ('为空时清除的字段', 'Fields to reset when empty'),
  'seed': ('种子', 'Seed'),
  'qualityToggle': ('质量增强', 'Quality boost'),
  'ucPreset': ('反向预设', 'Negative preset'),
  'custom': ('自定义坐标', 'Custom coordinates'),
  'roles': ('角色', 'Character'),
  'archive': ('存图', 'Archive'),
  'dir': ('目录模板', 'Folder template'),
  'file': ('文件名模板', 'Filename template'),
  'memory': ('记忆', 'Memory'),
  'authorsNote': ('作者注', 'Author’s note'),
  'lorebook': ('世界书', 'Lorebook'),
  'keys': ('关键词', 'Keywords'),
  'enabled': ('启用', 'Enabled'),
  'alwaysActive': ('始终激活', 'Always active'),
  'adventureMode': ('冒险模式', 'Adventure mode'),
  'coverImagePath': ('封面', 'Cover'),
  'illustrations': ('插图', 'Illustrations'),
  'chapterId': ('所属章节', 'Chapter'),
  'offset': ('插图位置', 'Position'),
  'widthPercent': ('插图宽度 (%)', 'Image width (%)'),
  'alignment': ('插图对齐', 'Image alignment'),
  'coverOnly': ('仅作封面', 'Cover only'),
  'assetHash': ('图片标识', 'Image identifier'),
  'coverIllustrationId': ('封面', 'Cover'),
  'imagePath': ('图片路径', 'Image path'),
  'cloudFileId': ('云端文件', 'Cloud file'),
  'caption': ('图注', 'Caption'),
  'excerpt': ('摘录', 'Excerpt'),
  'snapshots': ('故事快照', 'Snapshot'),
  'label': ('标签', 'Label'),
  'createdAtMs': ('创建时间', 'Created'),
  'time': ('时间', 'Time'),
  'count': ('张数', 'Images'),
  'cost': ('消耗', 'Cost'),
  'storyId': ('故事', 'Story'),
  'chars': ('新增字数', 'Characters added'),
  'colorIndex': ('颜色', 'Color'),
  'iconKey': ('图标', 'Icon'),
};
