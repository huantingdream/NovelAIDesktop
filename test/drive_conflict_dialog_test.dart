import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/features/settings/drive_conflict_dialog.dart';

const _conflicts = [
  DriveConflict(
    key: 'preset/sky',
    kind: 'preset',
    name: '天空',
    local: {
      'values': {'prompt': 'blue sky', 'sampler': 'unchanged'},
      'updatedAt': 100,
    },
    remote: {
      'values': {'prompt': 'cloudy sky', 'sampler': 'unchanged'},
      'updatedAt': 200,
    },
  ),
  DriveConflict(
    key: 'snippet/tree',
    kind: 'snippet',
    name: '树',
    local: {'content': 'forest'},
    remote: null,
  ),
];

Future<void> _open(
  WidgetTester tester,
  ValueChanged<Map<String, DriveConflictPolicy>?> onResult, {
  List<DriveConflict> details = _conflicts,
  bool zh = true,
  Size size = const Size(1100, 720),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.build(
        zh ? AppThemePreset.obsidian : AppThemePreset.porcelain,
      ),
      home: const Scaffold(),
    ),
  );
  showDialog<Map<String, DriveConflictPolicy>>(
    context: tester.element(find.byType(Scaffold)),
    builder: (_) => DriveConflictDialog(details: details, zh: zh),
  ).then(onResult);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'only differences are shown and independent choices require confirmation',
    (tester) async {
      Map<String, DriveConflictPolicy>? choices;
      await _open(tester, (result) => choices = result);
      expect(find.text('Drive 同步发现 2 项冲突'), findsOneWidget);
      expect(find.text('正向提示词'), findsOneWidget);
      expect(find.text('unchanged'), findsNothing);
      expect(find.text('远端已删除，本地有修改'), findsOneWidget);
      expect(
        tester.getCenter(find.text('blue sky')).dx,
        lessThan(tester.getCenter(find.text('cloudy sky')).dx),
      );
      await tester.tap(find.text('接受远端').first);
      await tester.pumpAndSettle();
      expect(find.text('已选 1 / 2'), findsOneWidget);
      final submit = find.widgetWithText(FilledButton, '应用并同步');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      final local = find.text('保留本地').last;
      await tester.ensureVisible(local);
      await tester.pumpAndSettle();
      expect(local.hitTestable(), findsOneWidget);
      await tester.tap(local);
      await tester.pumpAndSettle();
      expect(choices, isNull);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(choices, {
        'preset/sky': DriveConflictPolicy.remote,
        'snippet/tree': DriveConflictPolicy.local,
      });
    },
  );

  testWidgets('bulk choices can be overridden on a narrow English dialog', (
    tester,
  ) async {
    Map<String, DriveConflictPolicy>? choices;
    await _open(
      tester,
      (result) => choices = result,
      zh: false,
      size: const Size(360, 640),
    );
    expect(
      tester.getCenter(find.text('blue sky')).dy,
      lessThan(tester.getCenter(find.text('cloudy sky')).dy),
    );
    await tester.tap(find.text('Auto-merge all'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 selected'), findsOneWidget);
    final local = find.text('Keep local').first;
    await tester.ensureVisible(local);
    await tester.pumpAndSettle();
    expect(local.hitTestable(), findsOneWidget);
    await tester.tap(local);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply and sync'));
    await tester.pumpAndSettle();
    expect(choices, {
      'preset/sky': DriveConflictPolicy.local,
      'snippet/tree': DriveConflictPolicy.merge,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a long story previews the first change and can be expanded or cancelled',
    (tester) async {
      final prefix = '一段相同的文字。' * 60;
      final local = '$prefix本地结尾';
      final remote = '$prefix远端结尾';
      var cancelled = false;
      await _open(
        tester,
        (result) => cancelled = result == null,
        details: [
          DriveConflict(
            key: 'story/one',
            kind: 'story',
            name: '第一章',
            local: {'content': local},
            remote: {'content': remote},
          ),
        ],
      );
      expect(find.textContaining('本地结尾'), findsOneWidget);
      expect(find.textContaining('远端结尾'), findsOneWidget);
      expect(find.text(local), findsNothing);
      await tester.tap(find.text('展开全文'));
      await tester.pumpAndSettle();
      expect(find.text(local), findsOneWidget);
      expect(find.text(remote), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(cancelled, isTrue);
    },
  );
}
