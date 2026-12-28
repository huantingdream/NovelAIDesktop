import 'package:flutter/services.dart'
    show FontLoader, MethodChannel, rootBundle;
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
import 'package:novel_ai_desktop/core/platform/desktop_platform.dart';
import 'package:novel_ai_desktop/core/services/storage_service.dart';
import 'package:novel_ai_desktop/core/services/window_chrome.dart';
import 'package:novel_ai_desktop/core/theme/app_theme.dart';
import 'package:novel_ai_desktop/shared/widgets/studio_controls.dart';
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
  bool get subscriptionStale => false;

  @override
  AccountSubscription get subscription => const AccountSubscription(
    tier: SubscriptionTier.opus,
    active: true,
    fixedAnlas: 10000,
    purchasedAnlas: 23456,
    usage: OpusUsage(
      percent: 98,
      purchasedPercent: 0,
      isNegative: false,
      timeUntilNextPercent: 100,
    ),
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
    'Desktop title bar stays right-aligned across pages and window resizes',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = _ConnectedController();
      addTearDown(c.dispose);
      final windows = DesktopPlatform.isWindows;
      const channel = MethodChannel('novelai_desktop/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'isMaximized' || call.method == 'toggleMaximize'
            ? false
            : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final caption = find.byType(WindowsCaptionControls);
      final account = find.byType(TopBarAccountCapsule);
      final language = find.widgetWithIcon(
        StudioTopPill,
        Icons.translate_rounded,
      );
      final drag = find.byType(WindowDragArea);

      for (final (width, dpi, lang) in [
        (2560.0, 1.5, AppLanguage.zh),
        (1080.0, 1.25, AppLanguage.en),
        (960.0, 1.0, AppLanguage.zh),
      ]) {
        tester.view.devicePixelRatio = dpi;
        tester.view.physicalSize = Size(width, 880) * dpi;
        c.setLanguage(lang);
        c.selectDestination(AppDestination.studio);
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();
        final reference = tester.getRect(account);
        for (final dest in AppDestination.values) {
          c.selectDestination(dest);
          await tester.pumpAndSettle();
          final reason = '$dest at $width logical pixels, scale $dpi';
          expect(tester.takeException(), isNull, reason: reason);
          expect(
            tester.getTopRight(language).dx,
            closeTo(width - (windows ? 128 : 8), 0.01),
            reason: reason,
          );
          expect(tester.getRect(account), reference, reason: reason);
          if (windows) {
            expect(
              tester.getRect(caption),
              Rect.fromLTWH(width - 120, 0, 120, 42),
            );
          } else {
            expect(tester.getSize(caption), Size.zero);
            expect(
              tester.getRect(drag.first),
              const Rect.fromLTWH(0, 0, 72, 38),
            );
          }
          expect(tester.getSize(drag.last).width, greaterThanOrEqualTo(24));
          final sync = find.byKey(const ValueKey('drive-status-button'));
          if (dest != AppDestination.studio || width >= 1080) {
            final status = tester.getRect(sync.hitTestable());
            expect(
              status.left,
              closeTo(tester.getTopRight(drag.last).dx, 0.01),
            );
            expect(status.right, closeTo(reference.left - 6, 0.01));
          }
          if (dest != AppDestination.studio) {
            final subtitle = find.text(dest.subtitle(lang == AppLanguage.zh));
            expect(subtitle, width >= 1080 ? findsOneWidget : findsNothing);
            if (width >= 1080) {
              expect(
                tester.getTopRight(subtitle).dx,
                lessThan(tester.getTopLeft(sync).dx),
              );
            }
          }
        }
        if (width == 2560) {
          expect(find.textContaining('V5 98%'), findsOneWidget);
          final subtitle = find.text(AppDestination.settings.subtitle(true));
          await tester.drag(subtitle, const Offset(52, 0));
          await tester.pumpAndSettle();
          expect(calls, contains('startDragging'));
          await tester.tap(drag.last);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tap(drag.last);
          await tester.pumpAndSettle();
          expect(calls, contains('toggleMaximize'));
          await tester.tap(find.byKey(const ValueKey('drive-status-button')));
          await tester.pumpAndSettle();
          expect(find.text('Google Drive 同步状态'), findsOneWidget);
          await tester.tap(find.widgetWithText(TextButton, '关闭'));
          await tester.pumpAndSettle();
          expect(
            calls.where((method) => method == 'toggleMaximize'),
            hasLength(1),
          );
        }
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'English story toolbar preserves window controls with Undo and Redo',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final c = _ConnectedController()
        ..setLanguage(AppLanguage.en)
        ..setThemePreset(AppThemePreset.matcha)
        ..setStudioMode(StudioWorkspaceMode.story);
      addTearDown(c.dispose);
      for (final text in ['First revision', 'Second revision']) {
        c.updateActiveStory(
          c.editStoryText(c.activeStory, c.activeChapterId, text),
          rememberPreviousText: true,
        );
      }
      c.undoLastStoryContinuation();
      expect(c.canUndoStory && c.canRedoStory, isTrue);

      // Include a small high-DPI work area and the client width inside the
      // Windows resize borders of a 960px outer frame.
      for (final width in [854.0, 944.0, 960.0, 1040.0, 1180.0]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 780);
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(WindowDragArea).last).width,
          greaterThanOrEqualTo(24),
        );
        if (DesktopPlatform.isWindows) {
          expect(
            tester.getRect(find.byType(WindowsCaptionControls)),
            Rect.fromLTWH(width - 120, 0, 120, 42),
          );
        }
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );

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
    final pinned = find.byKey(const ValueKey('cat-sort-角色词'));
    void checkPinnedRow() {
      expect(pinned, findsOneWidget);
      for (final control in [
        find.byType(ReorderableDragStartListener),
        find.byTooltip('上移'),
        find.byTooltip('下移'),
        find.byTooltip('删除分类'),
      ]) {
        expect(find.descendant(of: pinned, matching: control), findsNothing);
      }
    }

    checkPinnedRow();
    final first = c.categories[1].name;
    final second = c.categories[2].name;
    final row = find.byKey(ValueKey('cat-sort-$first'));
    expect(
      find.descendant(
        of: row,
        matching: find.byType(ReorderableDragStartListener),
      ),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('下移')));
    await tester.pumpAndSettle();
    expect(c.categories.first.name, '角色词');
    expect(c.defaultSnippetCategoryName, second);
    expect(storage.saved!.categories.take(3).map((cat) => cat.name), [
      '角色词',
      second,
      first,
    ]);
    await tester.tap(find.text('完成排序'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<Text>(find.byType(Text))
          .map((label) => label.data)
          .where({'角色词', first, second}.contains),
      ['角色词', second, first],
    );
    await tester.tap(find.byTooltip('管理分类与子分组'));
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    checkPinnedRow();
    final toggle = find.descendant(
      of: pinned,
      matching: find.byTooltip('关闭角色单选'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(c.categories.first.singleCharacter, isFalse);
    checkPinnedRow();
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

  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  const landscape = FakeViewPadding(left: 44, right: 20, bottom: 21);

  void setViewport(WidgetTester tester, Size size, FakeViewPadding safe) {
    addTearDown(tester.view.reset);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewPadding = safe
      ..padding = safe;
  }

  for (final (size, safe, language) in const [
    (Size(390, 844), FakeViewPadding(top: 47, bottom: 34), AppLanguage.zh),
    (Size(844, 390), landscape, AppLanguage.en),
    (Size(1180, 820), FakeViewPadding(top: 24, bottom: 20), AppLanguage.en),
  ]) {
    testWidgets(
      'Mobile top bar stays aligned within safe edges across all tabs at $size',
      (tester) async {
        setViewport(tester, size, safe);
        final c = _ConnectedController()..setLanguage(language);
        addTearDown(c.dispose);
        await tester.pumpWidget(NovelAiDesktopApp(controller: c));
        await tester.pumpAndSettle();
        final capsule = find.byType(TopBarAccountCapsule);
        final bar = find.byKey(const ValueKey('mobile-top-bar'));
        final studioAccount = tester.getRect(capsule);
        for (final dest in AppDestination.values) {
          final label = dest.label(c.strings.zh);
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
          expect(c.destination, dest);
          final leading = tester.getRect(
            find.descendant(
              of: bar,
              matching: dest == AppDestination.studio
                  ? find.byIcon(Icons.palette_outlined)
                  : find.text(label),
            ),
          );
          final account = tester.getRect(capsule.hitTestable());
          final sync = tester.getRect(
            find.byKey(const ValueKey('drive-status-button')).hitTestable(),
          );
          expect(sync.left, greaterThan(leading.right));
          expect(sync.right, lessThanOrEqualTo(account.left + 0.01));
          expect(sync.width, size.width < 600 ? equals(44) : greaterThan(44));
          final help = tester.getRect(
            find
                .descendant(
                  of: bar,
                  matching: find.widgetWithIcon(
                    IconButton,
                    Icons.help_outline_rounded,
                  ),
                )
                .hitTestable(),
          );
          expect(
            leading.left - safe.left,
            inInclusiveRange(0, 24),
            reason: label,
          );
          expect(leading.right, lessThan(account.left), reason: label);
          expect(account.centerRight, studioAccount.centerRight, reason: label);
          expect(account.height, studioAccount.height, reason: label);
          expect(account.top, greaterThanOrEqualTo(safe.top), reason: label);
          expect(
            help.left - account.right,
            inInclusiveRange(0, 12),
            reason: label,
          );
          expect(
            size.width - safe.right - help.right,
            inInclusiveRange(0, 16),
            reason: label,
          );
        }
      },
      variant: mobile,
    );
  }

  testWidgets(
    'Mobile top bar prioritizes editing space and restores Drive after the keyboard closes',
    (tester) async {
      setViewport(tester, const Size(320, 720), const FakeViewPadding());
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final c = _ConnectedController()
        ..addPromptBlock(title: 'sky', content: 'sky');
      addTearDown(c.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      final sync = find.byKey(const ValueKey('drive-status-button'));
      expect(sync, findsNothing);
      expect(find.byType(TopBarAccountCapsule).hitTestable(), findsOneWidget);
      expect(
        find.byIcon(Icons.help_outline_rounded).hitTestable(),
        findsOneWidget,
      );
      c.selectDestination(AppDestination.settings);
      await tester.pumpAndSettle();
      expect(sync.hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(844, 390);
      tester.view.viewInsets = const FakeViewPadding(bottom: 184);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-top-bar')), findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(sync.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Google Drive 同步状态'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: mobile,
  );

  testWidgets(
    'Mobile landscape gallery keeps the Drive connection action reachable',
    (tester) async {
      setViewport(tester, const Size(844, 390), landscape);
      final c = AppController(storage: _MemStorage())
        ..setLanguage(AppLanguage.en)
        ..selectDestination(AppDestination.gallery);
      addTearDown(c.dispose);
      await tester.pumpWidget(NovelAiDesktopApp(controller: c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Drive (0)'));
      await tester.pumpAndSettle();
      final settings = find.text('Go to Settings');
      await tester.ensureVisible(settings);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(c.destination, AppDestination.settings);
    },
    variant: mobile,
  );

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
