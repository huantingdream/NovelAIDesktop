import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/services/network_proxy.dart';

void main() {
  test(
    'Parses HTTP/HTTPS proxy URLs with optional credentials and rejects SOCKS',
    () {
      final plain = NetworkProxyManager.parseProxyEndpoint('127.0.0.1:7890');
      expect(plain.authority, '127.0.0.1:7890');
      expect(plain.hasCredentials, isFalse);

      final authed = NetworkProxyManager.parseProxyEndpoint(
        'http://alice:p%40ss@127.0.0.1:8080',
      );
      expect(authed.authority, '127.0.0.1:8080');
      expect(authed.username, 'alice');
      expect(authed.password, 'p@ss');

      expect(
        () =>
            NetworkProxyManager.parseProxyEndpoint('socks5://127.0.0.1:10808'),
        throwsFormatException,
      );
      expect(
        () => NetworkProxyManager.parseProxyEndpoint(''),
        throwsFormatException,
      );
    },
  );

  test('Parses Windows single-server and per-scheme WinHTTP proxy strings', () {
    final single = NetworkProxyManager.parseWindowsProxyString(
      '127.0.0.1:7890',
    );
    expect(single.httpProxy?.authority, '127.0.0.1:7890');
    expect(single.httpsProxy?.authority, '127.0.0.1:7890');

    final perScheme = NetworkProxyManager.parseWindowsProxyString(
      'http=127.0.0.1:7890;https=127.0.0.1:7891;socks=127.0.0.1:7892',
    );
    expect(perScheme.httpProxy?.authority, '127.0.0.1:7890');
    expect(perScheme.httpsProxy?.authority, '127.0.0.1:7891');
  });

  test('System, custom, and direct modes resolve directives and always bypass loopback', () {
    final sys = SystemProxySnapshot.fromNativeMap({
      'httpsProxy': '127.0.0.1:7890',
      'httpProxy': '127.0.0.1:7891',
      'bypass': 'localhost,*.internal.local,<local>',
    });
    const sysCfg = NetworkProxyConfig(mode: ProxyMode.system);
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('https://www.googleapis.com/drive/v3/files'),
        config: sysCfg,
        system: sys,
      ),
      'PROXY 127.0.0.1:7890',
    );
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('http://example.com'),
        config: sysCfg,
        system: sys,
      ),
      'PROXY 127.0.0.1:7891',
    );
    // Loopback (OAuth callback / local Ollama) is always DIRECT.
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('http://127.0.0.1:11434/v1/chat/completions'),
        config: sysCfg,
        system: sys,
      ),
      'DIRECT',
    );
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('https://app.internal.local/api'),
        config: sysCfg,
        system: sys,
      ),
      'DIRECT',
    );
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('http://intranet/status'),
        config: sysCfg,
        system: sys,
      ),
      'DIRECT',
    );

    const customCfg = NetworkProxyConfig(
      mode: ProxyMode.custom,
      customUrl: 'http://127.0.0.1:10809',
      bypassHosts: 'localhost,*.cn',
    );
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('https://image.novelai.net/user/data'),
        config: customCfg,
        system: sys,
      ),
      'PROXY 127.0.0.1:10809',
    );
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('https://mirror.example.cn/pkg'),
        config: customCfg,
        system: sys,
      ),
      'DIRECT',
    );

    const directCfg = NetworkProxyConfig(mode: ProxyMode.direct);
    expect(
      NetworkProxyManager.resolveProxyDirective(
        Uri.parse('https://www.googleapis.com'),
        config: directCfg,
        system: sys,
      ),
      'DIRECT',
    );
  });

  test('NetworkProxyConfig roundtrips JSON cleanly', () {
    const cfg = NetworkProxyConfig(
      mode: ProxyMode.custom,
      customUrl: 'http://127.0.0.1:7897',
      bypassHosts: 'localhost,127.0.0.1,*.local',
    );
    final decoded = NetworkProxyConfig.fromJson(cfg.toJson());
    expect(decoded.mode, ProxyMode.custom);
    expect(decoded.customUrl, 'http://127.0.0.1:7897');
    expect(decoded.bypassHosts, 'localhost,127.0.0.1,*.local');
    expect(NetworkProxyConfig.fromJson({}).mode, ProxyMode.system);
  });
}
