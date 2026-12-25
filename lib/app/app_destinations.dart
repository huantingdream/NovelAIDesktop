import 'package:material_ui/material_ui.dart';

enum AppDestination {
  studio(
    zhLabel: '创作工坊',
    enLabel: 'Studio',
    zhSubtitle: '独立 NovelAI 生图工作台：提示词积木、多角色站位与实时预览',
    enSubtitle:
        'Standalone NovelAI generation workbench with blocks & multi-character',
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
  ),
  workshop(
    zhLabel: '词块与 AI',
    enLabel: 'Workshop',
    zhSubtitle: '主分结构词块拼装、多协议 AI 转提示词与整套预设管理',
    enSubtitle: 'Parent-branch snippets, multi-protocol AI converter & presets',
    icon: Icons.extension_outlined,
    selectedIcon: Icons.extension,
  ),
  gallery(
    zhLabel: '图片画廊',
    enLabel: 'Gallery',
    zhSubtitle: '自动本地存图库、PNG 元数据检视与一键读图导参',
    enSubtitle:
        'Local auto-saved image manager, metadata inspector & 1-click import',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
  ),
  account(
    zhLabel: '账号与用量',
    enLabel: 'Account',
    zhSubtitle: 'NovelAI 账号登录、Anlas 余额预测与近 14 天生图趋势',
    enSubtitle: 'NovelAI login, Anlas capacity forecast & 14-day usage chart',
    icon: Icons.account_circle_outlined,
    selectedIcon: Icons.account_circle,
  ),
  settings(
    zhLabel: '设置',
    enLabel: 'Settings',
    zhSubtitle: '主题外观、本地存图规则、AI 接口配置与数据备份迁移',
    enSubtitle: 'Themes, auto-save rules, AI providers & portable JSON backup',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  );

  const AppDestination({
    required this.zhLabel,
    required this.enLabel,
    required this.zhSubtitle,
    required this.enSubtitle,
    required this.icon,
    required this.selectedIcon,
  });

  final String zhLabel;
  final String enLabel;
  final String zhSubtitle;
  final String enSubtitle;
  final IconData icon;
  final IconData selectedIcon;

  String label(bool zh) => zh ? zhLabel : enLabel;
  String subtitle(bool zh) => zh ? zhSubtitle : enSubtitle;
}
