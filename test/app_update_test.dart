import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:novel_ai_desktop/core/services/app_update_service.dart';

Map<String, dynamic> release(String tag, {bool mac = false}) {
  final name = mac
      ? 'NovelAI-Desktop-macOS.pkg'
      : 'NovelAI-Desktop-Windows-Setup.exe';
  return {
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'assets': [
      {
        'name': name,
        'state': 'uploaded',
        'size': 3,
        'digest': 'sha256:${sha256.convert([1, 2, 3])}',
        'browser_download_url': '${AppUpdate.releases}/download/$tag/$name',
      },
    ],
  };
}

void main() {
  test(
    'Update checks use the anonymous official latest release endpoint',
    () async {
      final client = MockClient((r) async {
        expect(
          r.url.toString(),
          'https://api.github.com/repos/huantingdream/NovelAIDesktop/releases/latest',
        );
        expect(r.headers.containsKey('Authorization'), isFalse);
        return http.Response(jsonEncode(release('v10.0.0', mac: true)), 200);
      });
      final update = await AppUpdate.check(client: client, macOS: true);
      expect(update!.name, endsWith('.pkg'));
    },
  );
  test(
    'Checks stable versions numerically and never accepts a foreign download',
    () {
      AppUpdate? parse(Map<String, dynamic> r) =>
          AppUpdate.parse(r, macOS: false, current: '1.0.9');
      expect(parse(release('v1.0.10'))!.version, '1.0.10');
      for (final tag in ['latest', 'v1.0.9', 'v1.0.8', 'v2.0.0-beta']) {
        expect(parse(release(tag)), isNull);
      }
      expect(parse(release('v2.0.0')..['prerelease'] = true), isNull);
      expect(parse(release('v2.0.0')..['draft'] = true), isNull);
      final bad = release('v2.0.0');
      bad['assets'][0]['browser_download_url'] = 'https://example.org/fake.exe';
      expect(() => parse(bad), throwsFormatException);
    },
  );
  test('Downloads are size and SHA-256 checked before use', () async {
    final update = AppUpdate.parse(
      release('v2.0.0'),
      macOS: false,
      current: '1.0.0',
    )!;
    MockClient client(List<int> bytes) =>
        MockClient((r) async => http.Response.bytes(bytes, 200));
    await expectLater(
      update.download(client([3, 2, 1])),
      throwsFormatException,
    );
    await expectLater(update.download(client([1, 2])), throwsException);
    final f = await update.download(client([1, 2, 3]));
    expect(await f.readAsBytes(), [1, 2, 3]);
    await f.delete();
    await f.parent.delete();
  });
}
