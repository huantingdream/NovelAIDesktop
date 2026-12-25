import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:novel_ai_desktop/app/app.dart';
import 'package:novel_ai_desktop/app/app_controller.dart';
import 'package:novel_ai_desktop/app/app_destinations.dart';
import 'package:novel_ai_desktop/core/l10n/app_strings.dart';
import 'package:novel_ai_desktop/core/models/account_models.dart';
import 'package:novel_ai_desktop/core/models/drive_models.dart';
import 'package:novel_ai_desktop/core/models/prompt_models.dart';
import 'package:novel_ai_desktop/core/models/story_models.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/shared/widgets/tier_badge.dart';

class _MemStorage extends StorageService {
  AppPersistedState? saved;
  @override
  Future<void> save(AppPersistedState state) async {
    saved = state;
  }
}

class _ConnectedController extends AppController {
  _ConnectedController() : super(storage: _MemStorage());

  @override
  bool get isLoggedIn => true;

  @override
  AccountSubscription get subscription => const AccountSubscription(
    tier: SubscriptionTier.opus,
    active: true,
    fixedAnlas: 10000,
    purchasedAnlas: 23456,
  );

  @override
  GoogleDriveConfig get drive => const GoogleDriveConfig(
    accessToken: 'test',
    rootFolderId: 'folder',
    accountName: '移动端测试用户',
    accountEmail: 'long.account.name@example.com',
    syncConfig: true,
    lastSyncAtMs: 1700000000000,
  );

  @override
  List<UsageEvent> get usageEvents => [
    for (final cost in [0, 128])
      UsageEvent(
        id: 'batch-$cost',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        count: 12,
        cost: cost,
        modelId: 'nai-diffusion-4-5-full',
      ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final font in ['Inter', 'JetBrainsMono']) {
      await (FontLoader(
        font,
      )..addFont(rootBundle.load('assets/fonts/$font-Regular.ttf'))).load();
    }
  });

  testWidgets(
    'Desktop keeps membership and balance side by side, with Drive actions next to the account',
    (tester) async {
      tester.view.physicalSize = const Size(1366, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = _ConnectedController();
      addTearDown(c.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TopBarAccountCapsule));
      await tester.pumpAndSettle();
      final tier = tester.getRect(find.byType(MembershipTierCard));
      final balance = tester.getRect(find.text('33456'));
      expect(balance.left, greaterThan(tier.right));
      expect(balance.top, inInclusiveRange(tier.top, tier.bottom));
      c.selectDestination(AppDestination.settings);
      await tester.pumpAndSettle();
      await tester.tap(find.text('存图与 Drive'));
      await tester.pumpAndSettle();
      final email = tester.getRect(find.textContaining(c.drive.accountEmail));
      final scan = tester.getRect(find.text('检查旧目录'));
      expect(scan.left, greaterThan(email.right));
      expect(scan.center.dy, closeTo(email.center.dy, 25));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets('Sort categories independently, even with no visible snippets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = _MemStorage();
    final c = AppController(storage: storage);
    addTearDown(c.dispose);
    await tester.pumpWidget(NovelAiDesktopApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('词库 · 预设'));
    await tester.pumpAndSettle();
    expect(find.text('分类排序'), findsNothing);
    await tester.tap(find.text('排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分类排序'));
    await tester.pumpAndSettle();
    final first = c.categories.first.name;
    final second = c.categories[1].name;
    final row = find.byKey(ValueKey('cat-sort-$first'));
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('下移')));
    await tester.pumpAndSettle();
    expect(c.categories.first.name, second);
    expect(storage.saved!.categories[1].name, first);
    await tester.tap(find.text('完成排序'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text(second)).dx,
      lessThan(tester.getTopLeft(find.text(first)).dx),
    );
    await tester.tap(find.byTooltip('管理分类与子分组'));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    c.upsertSnippet(
      Snippet(
        id: 'm',
        name: '待归类词块',
        category: first,
        target: SnippetTarget.positive,
        content: 'test',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(first));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理分类与子分组'));
    await tester.pumpAndSettle();
    final remove = find.descendant(of: row, matching: find.byTooltip('删除分类'));
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(c.snippets.single.category, first);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除分类'));
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('待归类词块'), findsOneWidget);
    expect(c.snippets.single.category, isEmpty);
  });

  testWidgets('Deleting a snippet can be undone and the next undo expires', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = AppController(storage: _MemStorage())
      ..upsertSnippet(
        const Snippet(
          id: 'a',
          name: '光影',
          category: '画风',
          target: SnippetTarget.positive,
          content: 'soft light',
        ),
      )
      ..selectDestination(AppDestination.library);
    addTearDown(c.dispose);
    await tester.pumpWidget(NovelAiDesktopApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑详情'));
    await tester.pumpAndSettle();
    Future<void> remove() async {
      await tester.tap(find.byTooltip('删除词块'));
      await tester.pumpAndSettle();
      expect(c.snippets, isEmpty);
      expect(find.text('撤销'), findsOneWidget);
    }

    await remove();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(c.snippets.single.content, 'soft light');
    await remove();
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('撤销'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsNothing);
    expect(c.snippets, isEmpty);
  });

  for (final (width, scale, lang) in [
    (390.0, 1.0, AppLanguage.zh),
    (320.0, 1.3, AppLanguage.zh),
    (360.0, 1.5, AppLanguage.zh),
    (360.0, 1.3, AppLanguage.en),
  ]) {
    testWidgets(
      'Signed-in phone $width at $scale× ($lang)',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final controller = _ConnectedController()..setLanguage(lang);
        addTearDown(controller.dispose);
        await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
        await tester.pumpAndSettle();
        final capsule = find.byType(TopBarAccountCapsule);
        final label = find.descendant(
          of: capsule,
          matching: find.textContaining('33456'),
        );
        expect(label, findsOneWidget);
        expect(
          tester.getTopRight(label).dx,
          lessThanOrEqualTo(tester.getTopRight(capsule).dx),
        );
        controller.addPromptBlock(title: 'Sample', content: 'soft light');
        await tester.pumpAndSettle();
        await tester.tap(capsule);
        await tester.pumpAndSettle();
        expect(controller.destination, AppDestination.account);
        expect(find.text('33456'), findsOneWidget);

        controller.selectDestination(AppDestination.settings);
        await tester.pumpAndSettle();
        final driveTab = find.text(
          lang == AppLanguage.zh ? '存图与 Drive' : 'Save & Drive',
        );
        await tester.ensureVisible(driveTab);
        await tester.tap(driveTab);
        await tester.pumpAndSettle();
        final email = find.textContaining(controller.drive.accountEmail);
        final name = find.text(controller.drive.accountName);
        final scan = find.text(
          lang == AppLanguage.zh ? '检查旧目录' : 'Scan Legacy',
        );
        // At normal size the address fits one line. Even enlarged text should
        // fit two lines, with both actions below the account.
        final lines = scale == 1 ? 1 : 2;
        expect(
          tester.getSize(email).height,
          lessThanOrEqualTo(tester.getSize(name).height * lines + 1),
        );
        expect(
          tester.getBottomLeft(email).dy,
          lessThan(tester.getTopLeft(scan).dy),
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'Mobile 390x844 phone viewport renders all 5 tabs, Studio sub-tabs & Storyteller with zero overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = AppController(storage: _MemStorage());
      addTearDown(controller.dispose);
      controller.upsertSnippet(
        const Snippet(
          id: 'm1',
          name: '清透光影',
          category: '画风',
          target: SnippetTarget.positive,
          content: 'soft light, anime aesthetic',
        ),
      );

      await tester.pumpWidget(NovelAiDesktopApp(controller: controller));
      await tester.pumpAndSettle();

      // Studio mobile 3 sub-tabs: Canvas -> Library -> Params
      expect(find.text('创作台'), findsOneWidget);
      expect(find.text('词库 · 预设'), findsOneWidget);
      expect(find.text('参数设置'), findsOneWidget);

      await tester.tap(find.text('词库 · 预设'));
      await tester.pumpAndSettle();
      expect(find.text('清透光影'), findsOneWidget);

      await tester.tap(find.text('参数设置'));
      await tester.pumpAndSettle();
      expect(find.text('生图参数'), findsOneWidget);

      // Switch to Storyteller on phone
      await tester.tap(find.text('写文'));
      await tester.pumpAndSettle();
      expect(controller.studioMode, StudioWorkspaceMode.story);
      expect(find.text('续写故事'), findsOneWidget);

      // Switch Storyteller to Markdown Read mode on phone
      await tester.tap(find.text('阅读'));
      await tester.pumpAndSettle();
      expect(controller.storyConfig.viewMode, StoryViewMode.preview);

      // Navigate across bottom nav destinations: Library -> Gallery -> Account -> Settings
      await tester.tap(find.text('词库').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.library);

      await tester.tap(find.text('画廊').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.gallery);

      await tester.tap(find.text('用量').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.account);

      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      expect(controller.destination, AppDestination.settings);
    },
  );
}
