import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import '../core/platform/desktop_platform.dart';
import '../core/services/network_proxy.dart';
import '../core/services/window_chrome.dart';
import '../core/services/state_journal.dart';
import '../core/services/storage_service.dart';
import 'app.dart';
import 'app_controller.dart';

Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Install global HttpOverrides BEFORE constructing AppController/services
  // so every HttpClient (NovelAI, Google Drive, AI, updates, thumbnails)
  // dynamically follows the active system or custom proxy configuration.
  NetworkProxyManager.installGlobalOverrides();
  await NetworkProxyManager.refreshSystemProxy();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (kDebugMode) {
      debugPrintStack(stackTrace: details.stack);
    }
  };

  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Sucrase and dependencies',
    ], await rootBundle.loadString('assets/scripts/LICENSES.txt'));
  });
  await _start(StorageService());
}

Future<void> _start(StorageService storage) async {
  final controller = AppController(
    storage: storage,
    decodedImages: PaintingBinding.instance.imageCache,
  );
  try {
    await controller.initialize();
    runApp(NovelAiDesktopApp(controller: controller));
  } on StateReadFailure catch (failure) {
    controller.dispose();
    runApp(_RecoveryApp(storage: storage, failure: failure, key: UniqueKey()));
    // A previous launch may have been configured to start in the tray.
    if (DesktopPlatform.isDesktop) await WindowChrome.showWindow();
  }
}

class _RecoveryApp extends StatefulWidget {
  const _RecoveryApp({required this.storage, required this.failure, super.key});
  final StorageService storage;
  final StateReadFailure failure;
  @override
  State<_RecoveryApp> createState() => _RecoveryAppState();
}

class _RecoveryAppState extends State<_RecoveryApp> {
  bool running = false;
  bool zh = true;
  bool failed = false;
  String t(String a, String b) => zh ? a : b;
  Future<void> resume({
    bool previous = false,
    bool resetLogin = false,
    bool fresh = false,
  }) async {
    if (running) return;
    setState(() => running = true);
    try {
      if (previous || resetLogin || fresh) {
        await widget.storage.recover(
          previous: previous,
          resetLogin: resetLogin,
        );
      }
      await _start(widget.storage);
    } catch (_) {
      if (mounted) {
        setState(() {
          running = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final failure = widget.failure;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextButton(
                      onPressed: () => setState(() => zh = !zh),
                      child: Text(zh ? 'English' : '简体中文'),
                    ),
                    Text(
                      t('已暂停写入，保护原存档', 'Saving paused to protect your files'),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      failure.newer
                          ? t(
                              '此存档需要更新的应用版本。请升级后重试。',
                              'This file requires a newer app version. Update and retry.',
                            )
                          : failure.locked
                          ? t(
                              '无法解锁此设备的凭据。请先解锁系统钥匙串后重试。换机后可以保留作品，重新登录。',
                              'Could not unlock credentials. Unlock the device keychain and retry, or keep your work and sign in again.',
                            )
                          : t(
                              '存档无法读取。请检查磁盘与权限后重试。',
                              'Check disk access and permissions, then retry.',
                            ),
                    ),
                    if (!failure.newer)
                      Text(
                        t(
                          '恢复或重新开始后需重新登录。原件保存在本机 Recovery 目录，旧文件可能含明文凭据，请勿分享。',
                          'Sign in again after recovery. Originals stay in the local Recovery folder. Older files may contain unencrypted credentials. Keep them private.',
                        ),
                      ),
                    if (failed)
                      Text(
                        t(
                          '操作未完成，原文件仍保留。',
                          'Could not recover. The original is preserved.',
                        ),
                      ),
                    const SizedBox(height: 16),
                    if (running)
                      const LinearProgressIndicator()
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => resume(),
                            child: Text(t('重新读取', 'Retry')),
                          ),
                          if (failure.locked)
                            OutlinedButton(
                              onPressed: () => resume(resetLogin: true),
                              child: Text(
                                t(
                                  '保留作品并重置凭据',
                                  'Keep work and reset credentials',
                                ),
                              ),
                            ),
                          if (failure.hasPrevious)
                            OutlinedButton(
                              onPressed: () => resume(previous: true),
                              child: Text(
                                t('恢复上一版', 'Restore previous version'),
                              ),
                            ),
                          if (!failure.locked && !failure.newer)
                            OutlinedButton(
                              onPressed: () => resume(fresh: true),
                              child: Text(
                                t('保留原件并重新开始', 'Keep original and start fresh'),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
