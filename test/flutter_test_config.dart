import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:novel_ai_desktop/core/services/credential_vault.dart';

/// Flutter unit-test engines have no native keychain. Keep a per-suite key in
/// memory, so disk fixtures exercise the same authenticated cipher as release.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final random = Random.secure();
  final key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
  CredentialVault.testReader = (_) async => key;
  await testMain();
}
