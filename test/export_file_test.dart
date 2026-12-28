import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_ai_desktop/core/services/export_file.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late File backup;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nai-export-');
    addTearDown(() => directory.delete(recursive: true));
    backup = await File(p.join(directory.path, '故事 备份.json'))
        .writeAsString('prior');
  });
  test(
    'concurrent app exports never replace the previous backup or each other',
    () async {
      final created = await Future.wait([
        for (var i = 0; i < 10; i++)
          ExportFile.create(backup.path, utf8.encode('data-$i')),
      ]);
      expect(await backup.readAsString(), 'prior');
      expect(created.map((f) => f.path).toSet(), hasLength(10));
      expect(await Future.wait(created.map((f) => f.readAsString())), [
        for (var i = 0; i < 10; i++) 'data-$i',
      ]);
      expect(await directory.list().length, 11);
    },
  );

  test('an explicit Save As replaces only a regular file and does not leave partial output', () async {
    await ExportFile.selected(backup.path, utf8.encode('new'));
    expect(await backup.readAsString(), 'new');
    final folder = await Directory(p.join(directory.path, 'nested')).create();
    await expectLater(
      ExportFile.selected(folder.path, utf8.encode('blocked')),
      throwsA(isA<FileSystemException>()),
    );
    expect(await backup.readAsString(), 'new');
    expect(await folder.exists(), isTrue);
    expect(await directory.list().length, 2);
  });
}
