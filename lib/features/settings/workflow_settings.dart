import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/models/workflow_preferences.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/window_chrome.dart';
import '../../shared/widgets/studio_controls.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/responsive_pair.dart';
import 'draft_preferences.dart';
import 'shortcut_preferences.dart';

class WorkflowSettings extends StatefulWidget {
  const WorkflowSettings({super.key, required this.controller});
  final AppController controller;

  @override
  State<WorkflowSettings> createState() => _WorkflowSettingsState();
}

class _WorkflowSettingsState extends State<WorkflowSettings> {
  AppController get c => widget.controller;
  bool _busy = false;
  int? _disk;
  int _failed = 0;
  String _size(int? n) =>
      n == null ? '…' : '${(n / 1048576).toStringAsFixed(1)} MiB';

  late final _thresholdCtrl = TextEditingController(
    text: widget.controller.workflow.threshold.toString(),
  );
  final _thresholdFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void didUpdateWidget(covariant WorkflowSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller.workflow.threshold.toString();
    if (!_thresholdFocus.hasFocus && _thresholdCtrl.text != next) {
      _thresholdCtrl.text = next;
    }
  }

  @override
  void dispose() {
    _thresholdCtrl.dispose();
    _thresholdFocus.dispose();
    super.dispose();
  }

  Future<void> _scan({bool clear = false, bool trim = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await c.inspectCache(clear: clear, trim: trim);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _disk = result.bytes;
      _failed = result.failures;
    });
    if (clear) {
      showStudioFeedback(
        context,
        _failed == 0
            ? c.strings.t('已清理缓存', 'Caches cleared')
            : c.strings.t('部分缓存无法清理', 'Some cache files could not be removed'),
      );
    }
  }

  Widget _budget(
    String label,
    int value,
    List<int> values,
    ValueChanged<int> change,
  ) => DropdownButtonFormField<int>(
    key: ValueKey('budget-$label-$value'),
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      for (final n in values)
        DropdownMenuItem(
          value: n,
          child: Text(n == 0 ? c.strings.t('关闭', 'Off') : '$n MiB'),
        ),
    ],
    onChanged: _busy
        ? null
        : (n) {
            if (n != null) change(n);
          },
  );

  @override
  Widget build(BuildContext context) {
    final t = c.strings.t;
    final prefs = c.workflow;
    final local = c.localPreferences;
    final desktop = !DesktopPlatform.isMobile;
    final nextThreshold = prefs.threshold.toString();
    if (!_thresholdFocus.hasFocus && _thresholdCtrl.text != nextThreshold) {
      _thresholdCtrl.text = nextThreshold;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SectionCard(
          title: t('生图保护', 'Generation safeguards'),
          subtitle: t(
            '费用确认和快捷键随 Drive 配置同步。草稿、通知和缓存只保存在本机。',
            'Cost preferences and shortcuts sync with Drive configuration. Drafts, notifications and caches stay local.',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              StudioSwitchRow(
                label: t('超出费用阈值时确认', 'Confirm above the cost threshold'),
                subtitle: t(
                  '按整批估算，也适用于图片工具。无法估价时也会询问。设为 0 可确认每笔预计付费的请求。',
                  'Applies to each batch and image tool, including unknown prices. Set 0 to confirm all estimated charges.',
                ),
                value: prefs.confirmCost,
                onChanged: (v) =>
                    c.updateWorkflow(prefs.copyWith(confirmCost: v)),
              ),
              if (prefs.confirmCost)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: SizedBox(
                    width: 250,
                    child: TextField(
                      controller: _thresholdCtrl,
                      focusNode: _thresholdFocus,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(5),
                      ],
                      decoration: InputDecoration(
                        labelText: t('确认阈值', 'Threshold'),
                        suffixText: 'Anlas',
                      ),
                      onChanged: (text) => c.updateWorkflow(
                        c.workflow.copyWith(threshold: int.tryParse(text) ?? 0),
                      ),
                    ),
                  ),
                ),
              DraftPreferences(controller: c),
            ],
          ),
        ),
        if (DesktopPlatform.isWindows || DesktopPlatform.isMacOS)
          SectionCard(
            title: t('批量生图完成提醒', 'Batch completion'),
            subtitle: t(
              '整批完成后提醒一次，系统通知仅显示完成张数。',
              'One alert per completed batch. Notifications only show the image count.',
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StudioSwitchRow(
                  label: t('系统通知', 'System notifications'),
                  value: local.notifications,
                  onChanged: (v) => c.updateLocalPreferences(
                    local.copyWith(notifications: v),
                  ),
                ),
                StudioSwitchRow(
                  label: t('提示音', 'Play a sound'),
                  value: local.sound,
                  onChanged: (v) =>
                      c.updateLocalPreferences(local.copyWith(sound: v)),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  icon: const Icon(Icons.notifications_none_rounded, size: 16),
                  label: Text(t('测试提醒', 'Test alert')),
                  onPressed: !local.notifications && !local.sound
                      ? null
                      : () async {
                          final ok =
                              await WindowChrome.notifyGenerationComplete(
                                zh: c.strings.zh,
                                count: 2,
                                notify: local.notifications,
                                sound: local.sound,
                              );
                          if (context.mounted && !ok) {
                            showStudioFeedback(
                              context,
                              t(
                                '提醒未送达，请检查系统通知权限。',
                                'Alert unavailable. Check system notification permissions.',
                              ),
                            );
                          }
                        },
                ),
              ],
            ),
          ),
        SectionCard(
          title: t('本机缓存', 'Local cache'),
          subtitle: t(
            '磁盘缓存包含云端缩略图和风格编码，超出上限时清理最早的文件。清除风格编码后，再次生成可能收取编码费。原图、词库、草稿和同步历史会保留。',
            'Oldest thumbnails and Vibe encodings are evicted first. Re-encoding may cost Anlas. Originals, your library, drafts and sync history are kept.',
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              ResponsivePair(
                minRowWidth: 460,
                secondFlex: 1,
                spacing: 14,
                first: _budget(
                  t('解码图片内存上限', 'Decoded images'),
                  local.imageCacheMiB,
                  LocalPreferences.imageBudgets,
                  (v) {
                    c.updateLocalPreferences(local.copyWith(imageCacheMiB: v));
                  },
                ),
                second: _budget(
                  t('磁盘缓存上限', 'Disk cache'),
                  local.diskCacheMiB,
                  LocalPreferences.diskBudgets,
                  (v) {
                    c.updateLocalPreferences(local.copyWith(diskCacheMiB: v));
                    _scan(trim: true);
                  },
                ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text(
                    t(
                      '已用内存 ${_size(PaintingBinding.instance.imageCache.currentSizeBytes)} · 磁盘 ${_size(_disk)}',
                      'Decoded ${_size(PaintingBinding.instance.imageCache.currentSizeBytes)} · Disk ${_size(_disk)}',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || c.isGenerating
                        ? null
                        : () => _scan(clear: true),
                    icon: const Icon(
                      Icons.cleaning_services_outlined,
                      size: 16,
                    ),
                    label: Text(t('清理缓存', 'Clear cache')),
                  ),
                  IconButton(
                    onPressed: _busy ? null : _scan,
                    tooltip: t('刷新容量', 'Refresh usage'),
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                  ),
                ],
              ),
              if (_failed > 0)
                Text(t('部分缓存目录不可用。', 'Some cache locations are unavailable.')),
            ],
          ),
        ),
        if (desktop) ShortcutPreferences(controller: c),
      ],
    );
  }
}
