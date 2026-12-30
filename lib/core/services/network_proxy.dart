import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';

enum ProxyMode {
  system,
  custom,
  direct;

  static ProxyMode fromString(String? raw) {
    return ProxyMode.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => ProxyMode.system,
    );
  }
}

class NetworkProxyConfig {
  const NetworkProxyConfig({
    this.mode = ProxyMode.system,
    this.customUrl = '',
    this.bypassHosts = defaultBypassHosts,
  });

  static const String defaultBypassHosts = 'localhost,127.0.0.1,::1';

  final ProxyMode mode;
  final String customUrl;
  final String bypassHosts;

  NetworkProxyConfig copyWith({
    ProxyMode? mode,
    String? customUrl,
    String? bypassHosts,
  }) {
    return NetworkProxyConfig(
      mode: mode ?? this.mode,
      customUrl: customUrl ?? this.customUrl,
      bypassHosts: bypassHosts ?? this.bypassHosts,
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'customUrl': customUrl,
    'bypassHosts': bypassHosts,
  };

  factory NetworkProxyConfig.fromJson(Map<String, dynamic> json) {
    return NetworkProxyConfig(
      mode: ProxyMode.fromString(json['mode']?.toString()),
      customUrl: (json['customUrl'] ?? '').toString(),
      bypassHosts:
          (json['bypassHosts'] ?? defaultBypassHosts).toString().trim().isEmpty
          ? defaultBypassHosts
          : (json['bypassHosts'] ?? defaultBypassHosts).toString(),
    );
  }
}

class ParsedProxyEndpoint {
  const ParsedProxyEndpoint({
    required this.host,
    required this.port,
    this.username = '',
    this.password = '',
  });

  final String host;
  final int port;
  final String username;
  final String password;

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;

  String get authority {
    final formattedHost = host.contains(':') && !host.startsWith('[')
        ? '[$host]'
        : host;
    return '$formattedHost:$port';
  }
}

class SystemProxySnapshot {
  const SystemProxySnapshot({
    this.httpProxy,
    this.httpsProxy,
    this.bypassRules = const [],
  });

  final ParsedProxyEndpoint? httpProxy;
  final ParsedProxyEndpoint? httpsProxy;
  final List<String> bypassRules;

  bool get hasAnyProxy => httpProxy != null || httpsProxy != null;

  String describe({required bool zh}) {
    if (!hasAnyProxy) {
      return zh
          ? '未检测到系统 HTTP/HTTPS 代理（将直连）'
          : 'No OS HTTP/HTTPS proxy detected';
    }
    final httpsAuth = httpsProxy?.authority;
    final httpAuth = httpProxy?.authority;
    if (httpsAuth != null && httpAuth != null && httpsAuth != httpAuth) {
      return 'HTTP $httpAuth · HTTPS $httpsAuth';
    }
    return httpsAuth ?? httpAuth ?? '';
  }

  factory SystemProxySnapshot.fromNativeMap(Map<Object?, Object?> map) {
    final bypassRaw = (map['bypass'] ?? '').toString();
    final bypass = _splitBypassRules(bypassRaw);

    final rawProxy = (map['rawProxy'] ?? '').toString().trim();
    if (rawProxy.isNotEmpty) {
      final parsed = NetworkProxyManager.parseWindowsProxyString(rawProxy);
      return SystemProxySnapshot(
        httpProxy: parsed.httpProxy,
        httpsProxy: parsed.httpsProxy,
        bypassRules: bypass,
      );
    }

    final httpsRaw = ((map['httpsProxy'] ?? map['https']) ?? '')
        .toString()
        .trim();
    final httpRaw = ((map['httpProxy'] ?? map['http']) ?? '').toString().trim();
    return SystemProxySnapshot(
      httpProxy: NetworkProxyManager.tryParseProxyEndpoint(httpRaw),
      httpsProxy: NetworkProxyManager.tryParseProxyEndpoint(httpsRaw),
      bypassRules: bypass,
    );
  }

  factory SystemProxySnapshot.fromEnvironment(Map<String, String> env) {
    String pick(List<String> keys) {
      for (final k in keys) {
        final v = env[k]?.trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return '';
    }

    final httpsRaw = pick(const ['HTTPS_PROXY', 'https_proxy']);
    final httpRaw = pick(const ['HTTP_PROXY', 'http_proxy']);
    final noProxy = pick(const ['NO_PROXY', 'no_proxy']);
    return SystemProxySnapshot(
      httpProxy: NetworkProxyManager.tryParseProxyEndpoint(httpRaw),
      httpsProxy: NetworkProxyManager.tryParseProxyEndpoint(httpsRaw),
      bypassRules: _splitBypassRules(noProxy),
    );
  }
}

List<String> _splitBypassRules(String raw) {
  return raw
      .split(RegExp(r'[,;\s]+'))
      .map((s) => s.trim().toLowerCase())
      .where((s) => s.isNotEmpty)
      .toList();
}

abstract final class NetworkProxyManager {
  static const MethodChannel _channel = MethodChannel('novelai_desktop/window');

  static NetworkProxyConfig _config = const NetworkProxyConfig();
  static SystemProxySnapshot _systemSnapshot = const SystemProxySnapshot();
  static DateTime _lastSystemRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _refreshing = false;
  static bool _installed = false;

  static NetworkProxyConfig get config => _config;
  static SystemProxySnapshot get systemSnapshot => _systemSnapshot;

  static void installGlobalOverrides() {
    if (_installed) return;
    _installed = true;
    HttpOverrides.global = _NovelAiHttpOverrides();
  }

  static void applyConfig(NetworkProxyConfig next) {
    _config = next;
  }

  static Future<SystemProxySnapshot> refreshSystemProxy() async {
    if (_refreshing) return _systemSnapshot;
    _refreshing = true;
    try {
      SystemProxySnapshot? nativeSnap;
      if (Platform.isMacOS ||
          Platform.isWindows ||
          Platform.isAndroid ||
          Platform.isIOS) {
        try {
          final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
            'getSystemProxy',
          );
          if (raw != null) {
            nativeSnap = SystemProxySnapshot.fromNativeMap(raw);
          }
        } on MissingPluginException {
          nativeSnap = null;
        } catch (_) {
          nativeSnap = null;
        }
      }

      if (nativeSnap != null && nativeSnap.hasAnyProxy) {
        _systemSnapshot = nativeSnap;
      } else {
        final envSnap = SystemProxySnapshot.fromEnvironment(
          Platform.environment,
        );
        _systemSnapshot = envSnap.hasAnyProxy
            ? envSnap
            : (nativeSnap ?? const SystemProxySnapshot());
      }
      _lastSystemRefresh = DateTime.now();
      return _systemSnapshot;
    } finally {
      _refreshing = false;
    }
  }

  static void _maybeRefreshSystemProxyInBackground() {
    if (_config.mode != ProxyMode.system || _refreshing) return;
    if (DateTime.now().difference(_lastSystemRefresh) >
        const Duration(seconds: 8)) {
      unawaited(refreshSystemProxy());
    }
  }

  /// Parses an HTTP/HTTPS proxy string such as `http://127.0.0.1:7890`,
  /// `127.0.0.1:7890`, or `http://user:pass@127.0.0.1:7890`.
  /// Throws [FormatException] for invalid formats or unsupported `socks` schemes.
  static ParsedProxyEndpoint parseProxyEndpoint(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('代理地址不能为空');
    }
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('socks://') ||
        lower.startsWith('socks4://') ||
        lower.startsWith('socks5://') ||
        lower.startsWith('socks5h://')) {
      throw const FormatException(
        '暂不支持 SOCKS 协议，请填写 HTTP/混合代理端口（如 Clash 7890 或 v2rayN 10809）',
      );
    }
    final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('代理地址格式无效，示例：http://127.0.0.1:7890');
    }
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 8080);
    if (port <= 0 || port > 65535) {
      throw const FormatException('代理端口必须在 1~65535 之间');
    }
    var user = '';
    var pass = '';
    if (uri.userInfo.isNotEmpty) {
      final sep = uri.userInfo.indexOf(':');
      if (sep >= 0) {
        user = Uri.decodeComponent(uri.userInfo.substring(0, sep));
        pass = Uri.decodeComponent(uri.userInfo.substring(sep + 1));
      } else {
        user = Uri.decodeComponent(uri.userInfo);
      }
    }
    return ParsedProxyEndpoint(
      host: uri.host,
      port: port,
      username: user,
      password: pass,
    );
  }

  static ParsedProxyEndpoint? tryParseProxyEndpoint(String raw) {
    if (raw.trim().isEmpty) return null;
    try {
      return parseProxyEndpoint(raw);
    } catch (_) {
      return null;
    }
  }

  /// Parses Windows WinHTTP `lpszProxy` strings:
  /// - Single server: `127.0.0.1:7890` or `http://127.0.0.1:7890`
  /// - Per-scheme map: `http=127.0.0.1:7890;https=127.0.0.1:7891;socks=...`
  static ({ParsedProxyEndpoint? httpProxy, ParsedProxyEndpoint? httpsProxy})
  parseWindowsProxyString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return (httpProxy: null, httpsProxy: null);
    if (!trimmed.contains('=')) {
      final ep = tryParseProxyEndpoint(trimmed);
      return (httpProxy: ep, httpsProxy: ep);
    }
    ParsedProxyEndpoint? httpEp;
    ParsedProxyEndpoint? httpsEp;
    for (final part in trimmed.split(';')) {
      final entry = part.trim();
      final eq = entry.indexOf('=');
      if (eq <= 0) continue;
      final scheme = entry.substring(0, eq).trim().toLowerCase();
      final value = entry.substring(eq + 1).trim();
      if (scheme == 'http') {
        httpEp = tryParseProxyEndpoint(value);
      } else if (scheme == 'https') {
        httpsEp = tryParseProxyEndpoint(value);
      }
    }
    return (httpProxy: httpEp, httpsProxy: httpsEp);
  }

  static bool isLoopbackHost(String host) {
    final h = host.trim().toLowerCase();
    return h == 'localhost' ||
        h == '127.0.0.1' ||
        h == '::1' ||
        h == '[::1]' ||
        h.endsWith('.localhost');
  }

  static bool matchesBypass(String host, List<String> rules) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty || isLoopbackHost(h)) return true;
    for (final rawRule in rules) {
      final rule = rawRule.trim().toLowerCase();
      if (rule.isEmpty) continue;
      if (rule == '<local>' && !h.contains('.')) return true;
      if (rule == '*' || rule == h) return true;
      if (rule.startsWith('*.')) {
        final suffix = rule.substring(1); // `.example.com`
        if (h.endsWith(suffix) || h == rule.substring(2)) return true;
      } else if (rule.startsWith('.')) {
        if (h.endsWith(rule) || h == rule.substring(1)) return true;
      } else if (rule.contains('*')) {
        final escaped = RegExp.escape(rule).replaceAll(r'\*', '.*');
        if (RegExp('^$escaped\$').hasMatch(h)) return true;
      }
    }
    return false;
  }

  static ParsedProxyEndpoint? resolveEndpointForUri(
    Uri uri, {
    NetworkProxyConfig? config,
    SystemProxySnapshot? system,
  }) {
    final cfg = config ?? _config;
    final sys = system ?? _systemSnapshot;

    if (cfg.mode == ProxyMode.direct) return null;
    if (isLoopbackHost(uri.host)) return null;

    final userBypass = _splitBypassRules(cfg.bypassHosts);
    if (matchesBypass(uri.host, userBypass)) return null;

    if (cfg.mode == ProxyMode.custom) {
      return tryParseProxyEndpoint(cfg.customUrl);
    }

    // System mode: check OS bypass list too.
    if (matchesBypass(uri.host, sys.bypassRules)) return null;
    final isHttps = uri.scheme.toLowerCase() == 'https';
    return isHttps
        ? (sys.httpsProxy ?? sys.httpProxy)
        : (sys.httpProxy ?? sys.httpsProxy);
  }

  static String resolveProxyDirective(
    Uri uri, {
    NetworkProxyConfig? config,
    SystemProxySnapshot? system,
  }) {
    final ep = resolveEndpointForUri(uri, config: config, system: system);
    if (ep == null) return 'DIRECT';
    return 'PROXY ${ep.authority}';
  }

  /// Active summary string for UI display.
  static String activeRouteSummary({required bool zh}) {
    switch (_config.mode) {
      case ProxyMode.direct:
        return zh ? '直连模式（不使用代理）' : 'Direct connection (no proxy)';
      case ProxyMode.custom:
        final ep = tryParseProxyEndpoint(_config.customUrl);
        if (ep == null) {
          return zh ? '自定义代理未生效（地址格式无效或为空）' : 'Custom proxy invalid or empty';
        }
        return zh ? '自定义代理：${ep.authority}' : 'Custom proxy: ${ep.authority}';
      case ProxyMode.system:
        return _systemSnapshot.hasAnyProxy
            ? (zh
                  ? '跟随系统代理：${_systemSnapshot.describe(zh: zh)}'
                  : 'System proxy: ${_systemSnapshot.describe(zh: zh)}')
            : _systemSnapshot.describe(zh: zh);
    }
  }

  /// Tests connectivity to NovelAI and Google endpoints using the active proxy.
  static Future<({bool ok, int elapsedMs, String route, String detail})>
  testConnectivity({Uri? target}) async {
    final probeUri = target ?? Uri.parse('https://www.googleapis.com');
    if (_config.mode == ProxyMode.system) {
      await refreshSystemProxy();
    }
    final directive = resolveProxyDirective(probeUri);
    final sw = Stopwatch()..start();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client
          .headUrl(probeUri)
          .timeout(const Duration(seconds: 10));
      final resp = await req.close().timeout(const Duration(seconds: 10));
      await resp.drain<void>();
      sw.stop();
      return (
        ok: true,
        elapsedMs: sw.elapsedMilliseconds,
        route: directive,
        detail: 'HTTP ${resp.statusCode}',
      );
    } catch (e) {
      sw.stop();
      return (
        ok: false,
        elapsedMs: sw.elapsedMilliseconds,
        route: directive,
        detail: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }
}

class _NovelAiHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    final attemptedProxyCreds = <String>{};
    client.findProxy = (Uri uri) {
      NetworkProxyManager._maybeRefreshSystemProxyInBackground();
      return NetworkProxyManager.resolveProxyDirective(uri);
    };
    client
        .authenticateProxy = (String host, int port, String scheme, String? realm) async {
      final cfg = NetworkProxyManager.config;
      final candidates = <ParsedProxyEndpoint?>[
        if (cfg.mode == ProxyMode.custom)
          NetworkProxyManager.tryParseProxyEndpoint(cfg.customUrl),
        if (cfg.mode == ProxyMode.system)
          NetworkProxyManager.systemSnapshot.httpsProxy,
        if (cfg.mode == ProxyMode.system)
          NetworkProxyManager.systemSnapshot.httpProxy,
      ];
      for (final ep in candidates) {
        if (ep != null &&
            ep.hasCredentials &&
            ep.host.toLowerCase() == host.toLowerCase() &&
            ep.port == port) {
          final attemptKey = sha256
              .convert(
                utf8.encode(
                  '${host.toLowerCase()}:$port:${realm ?? ''}:${ep.username}:${ep.password}',
                ),
              )
              .toString();
          if (!attemptedProxyCreds.add(attemptKey)) {
            return false;
          }
          client.addProxyCredentials(
            host,
            port,
            realm ?? '',
            HttpClientBasicCredentials(ep.username, ep.password),
          );
          return true;
        }
      }
      return false;
    };
    return client;
  }
}
