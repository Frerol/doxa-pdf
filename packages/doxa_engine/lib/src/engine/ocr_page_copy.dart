// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const _prefix = '%DoxaPageRemoval ';
const _footer = '%DoxaPageRemovalLength ';

/// Records page correspondence in the private undo copy. PDF comments
/// before startxref leave all object offsets and encrypted streams intact.
/// Keeping it in the copy gives both exactly the same lifetime.
int writeOcrCopyMapping(File file, List<int> removed) {
  final length = file.lengthSync();
  final offset = math.max(0, length - 256);
  final reader = file.openSync();
  final String tail;
  try {
    reader.setPositionSync(offset);
    tail = latin1.decode(reader.readSync(length - offset));
  } finally {
    reader.closeSync();
  }
  final start = tail.lastIndexOf('startxref');
  if (start < 0) {
    throw FileSystemException('Missing undo PDF trailer', file.path);
  }
  final mapping = '$_prefix${removed.join(',')}\n';
  final bytes = latin1.encode(
    '$mapping$_footer${mapping.length}\n${tail.substring(start)}',
  );
  final writer = file.openSync(mode: FileMode.append);
  try {
    writer.setPositionSync(offset + start);
    writer.writeFromSync(bytes);
    writer.flushSync();
    return writer.lengthSync();
  } finally {
    writer.closeSync();
  }
}

Set<int>? readOcrCopyMapping(Uint8List bytes) {
  final offset = math.max(0, bytes.length - 256);
  final tail = latin1.decode(Uint8List.sublistView(bytes, offset));
  final start = tail.lastIndexOf(_footer);
  if (start < 0) return null;
  final end = tail.indexOf('\nstartxref', start);
  if (end < 0) return null;
  final length = int.tryParse(tail.substring(start + _footer.length, end));
  if (length == null || length <= _prefix.length || length > offset + start) {
    return null;
  }
  final data = latin1.decode(
    Uint8List.sublistView(bytes, offset + start - length, offset + start),
  );
  if (!data.startsWith(_prefix)) return null;
  final removed = <int>{};
  for (final part in data.substring(_prefix.length).trimRight().split(',')) {
    final index = int.tryParse(part);
    if (index == null || index < 0 || !removed.add(index)) return null;
  }
  return removed;
}
