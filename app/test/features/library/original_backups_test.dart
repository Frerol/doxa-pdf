// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';

import 'package:doxa_pdf/features/library/original_backups.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('doxa-originals-');
  });
  tearDown(() => directory.delete(recursive: true));

  Future<String> source(String name, int bytes) async {
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(List.filled(bytes, 1));
    return file.path;
  }

  test('FR-SAVE-006 an original is kept once; a later copy does not replace '
      'it', () async {
    final backups = OriginalBackups(() async => '${directory.path}/kept');
    final first = await source('a.pdf', 10);
    await backups.keep(1, first);
    await File(first).writeAsBytes(List.filled(20, 2));
    await backups.keep(1, first);
    final kept = (await backups.backupOf(1))!;
    expect(kept.size, 10);
    expect(await File(kept.path).readAsBytes(), List.filled(10, 1));
  });

  test(
    'FR-SAVE-006 past the limit the oldest go, never the one just kept',
    () async {
      final backups = OriginalBackups(
        () async => '${directory.path}/kept',
        limitBytes: 250,
      );
      for (final id in [1, 2, 3]) {
        await backups.keep(id, await source('$id.pdf', 100));
        // Distinct times, so "oldest" is defined.
        final kept = (await backups.backupOf(id))!;
        await File(kept.path)
            .setLastModified(DateTime(2026, 11, 1).add(Duration(days: id)));
      }
      final ids = [for (final b in await backups.list()) b.documentId];
      // 300 bytes went past 250: the oldest (1) went; newest first.
      expect(ids, [3, 2]);

      // One original larger than the limit stays: it was just kept.
      await backups.keep(4, await source('4.pdf', 400));
      expect(await backups.backupOf(4), isNotNull);
      expect([
        for (final b in await backups.list()) b.documentId,
      ], isNot(contains(2)));

      await backups.delete(4);
      expect(await backups.backupOf(4), isNull);
    },
  );
}
