import 'package:material_ui/material_ui.dart';

enum AppDestination {
  studio(
    zhLabel: '创作',
    enLabel: 'Create',
    zhSubtitle: '一体化生图工作台：词块拼装、AI 转换、预设与画布同屏协作',
    enSubtitle: 'All-in-one Studio: Snippets, AI, Presets, Canvas & Parameters',
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
  ),
  library(
    zhLabel: '词库',
    enLabel: 'Library',
    zhSubtitle: '全屏词块与预设管理中心：分类树、二级子分组、换装分支与批量整理',
    enSubtitle: 'Dedicated Snippets & Presets Manager with category tree & branch editor',
    icon: Icons.inventory_2_outlined,
    selectedIcon: Icons.inventory_2_rounded,
  ),
  gallery(
    zhLabel: '画廊',
    enLabel: 'Gallery',
    zhSubtitle: '本地与 Google Drive 云端画廊、PNG 元数据检视与一键导参',
    enSubtitle:
        'Local & Google Drive gallery, PNG metadata inspector & 1-click import',
    icon: Icons.photo_library_outlined,
    selectedIcon: Icons.photo_library,
  ),
  account(
    zhLabel: '用量',
    enLabel: 'Account',
    zhSubtitle: 'NovelAI 账号登录、Anlas 余额预测与多维可视化统计图表',
    enSubtitle:
        'NovelAI account login, Anlas forecast & visual usage analytics',
    icon: Icons.bar_chart_rounded,
    selectedIcon: Icons.bar_chart_rounded,
  ),
  settings(
    zhLabel: '设置',
    enLabel: 'Settings',
    zhSubtitle: '主题外观、本地与 Google Drive 存图同步、AI 接口配置',
    enSubtitle: 'Themes, Local & Google Drive sync, AI providers & backup',
    icon: Icons.tune_rounded,
    selectedIcon: Icons.tune_rounded,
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
