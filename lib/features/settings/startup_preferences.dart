import 'package:material_ui/material_ui.dart';

import '../../app/app_controller.dart';
import '../../core/platform/desktop_platform.dart';
import '../../core/services/window_chrome.dart';
import '../../shared/widgets/studio_controls.dart';

/// Login items are owned by the OS and can change outside the app.
class StartupPreferences extends StatefulWidget {
  const StartupPreferences({super.key, required this.controller});
  final AppController controller;

  @override
  State<StartupPreferences> createState() => _StartupPreferencesState();
}

class _StartupPreferencesState extends State<StartupPreferences>
    with WidgetsBindingObserver {
  StartupStatus? _status;
  bool _busy = false;
  bool _failed = false;

  bool get _supported => DesktopPlatform.isWindows || DesktopPlatform.isMacOS;

  @override
  void initState() {
    super.initState();
    if (_supported) {
      WidgetsBinding.instance.addObserver(this);
      _refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _refresh();
  }

  Future<void> _refresh([bool? enable]) async {
    if (_busy) return;
    setState(() => _busy = true);
    var state = await WindowChrome.startupStatus(enable: enable);
    final failed = enable != null && state == StartupStatus.unavailable;
    if (failed) state = await WindowChrome.startupStatus();
    if (!mounted) return;
    setState(() {
      _failed = failed;
      _status = state;
      _busy = false;
    });
  }

  Future<void> _openSettings() async {
    if (await WindowChrome.openStartupSettings() || !mounted) return;
    showStudioFeedback(
      context,
      widget.controller.strings.t(
        '请手动打开系统的登录项设置',
        'Open the startup settings in your system preferences.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) return const SizedBox.shrink();
    final c = widget.controller;
    final t = c.strings.t;
    final detail = switch (_status) {
      StartupStatus.enabled || StartupStatus.disabled => t(
        '登录当前系统账户时自动打开 NovelAI Desktop。',
        'Open NovelAI Desktop when you sign in to this device.',
      ),
      StartupStatus.moved => t(
        '登录项指向另一个安装位置。开启可改为当前应用。',
        'The login item points elsewhere. Enable to use this installation.',
      ),
      StartupStatus.blocked => t(
        '系统已禁用此登录项。请在系统设置中允许启动。',
        'The system blocked this login item. Allow it in system settings.',
      ),
      StartupStatus.unsupported => t(
        'macOS 12 请在“用户与群组”的登录项中手动添加应用。',
        'On macOS 12, add the app under Users & Groups in Login Items.',
      ),
      StartupStatus.development => t(
        '仅正式版可以设置开机自启动。',
        'Login items are available in release builds.',
      ),
      StartupStatus.unavailable => t(
        '无法读取系统登录项。',
        'Could not read the system login item.',
      ),
      null => t('正在检查系统设置…', 'Checking system settings…'),
    };
    final editable = switch (_status) {
      StartupStatus.enabled ||
      StartupStatus.disabled ||
      StartupStatus.moved => true,
      _ => false,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StudioSwitchRow(
          label: t('开机自启动', 'Launch at login'),
          subtitle: detail,
          value: _status == StartupStatus.enabled,
          enabled: !_busy && editable,
          onChanged: _busy || !editable ? null : _refresh,
        ),
        if (_failed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              t(
                '未能更新登录项，请检查系统权限后重试。',
                'Could not update the login item. Check system permissions and retry.',
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_status == StartupStatus.blocked ||
            _status == StartupStatus.unsupported ||
            _status == StartupStatus.unavailable ||
            _failed)
          Wrap(
            children: [
              TextButton(
                onPressed: _openSettings,
                child: Text(t('打开系统设置', 'System settings')),
              ),
              if (_status == StartupStatus.blocked)
                TextButton(
                  onPressed: _busy ? null : () => _refresh(false),
                  child: Text(t('移除登录项', 'Remove login item')),
                ),
              if (_status == StartupStatus.unavailable || _failed)
                TextButton(
                  onPressed: _busy ? null : _refresh,
                  child: Text(t('重试', 'Retry')),
                ),
            ],
          ),
        StudioSwitchRow(
          label: t('启动时最小化', 'Start minimized'),
          subtitle: DesktopPlatform.isMacOS
              ? t(
                  '下次启动时最小化到 Dock，点窗口图标恢复。',
                  'Restore the minimized window from the Dock.',
                )
              : t(
                  '下次启动时最小化到任务栏，点应用图标恢复。',
                  'Restore the minimized window from the taskbar.',
                ),
          value: c.startMinimized,
          onChanged: c.setStartMinimized,
        ),
      ],
    );
  }
}
