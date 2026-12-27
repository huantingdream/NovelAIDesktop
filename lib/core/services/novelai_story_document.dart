import 'dart:convert';
import 'dart:typed_data';

/// NovelAI Editor V2 stores its document as a MessagePack value inside an
/// exported JSON story. This reader accepts data only, never scripts or
/// object constructors. Unknown edits must fail instead of showing old text.
abstract final class NovelAiStoryDocument {
  static String decode(String encoded) {
    try {
      if (encoded.length > 32 * 1024 * 1024) throw const FormatException();
      final reader = _DocumentReader(base64Decode(encoded));
      final doc = reader.document();
      final sections = doc['sections'];
      final ids = doc['order'];
      final dirty = doc['dirtySections'];
      if (sections is! Map ||
          ids is! List ||
          ids.length > 100000 ||
          ids.toSet().length != ids.length ||
          ids.length != sections.length ||
          !ids.every(sections.containsKey)) {
        throw const FormatException();
      }
      if (dirty != null) {
        if (dirty is! Map) throw const FormatException();
        _applyEdits(sections, ids, dirty);
      }
      final lines = <String>[];
      for (final id in ids) {
        final section = sections[id];
        if (section is! Map) throw const FormatException();
        switch (section['type']) {
          case 0 || 2: // Empty or non-text sections.
            lines.add('');
          case 1:
            lines.add(section['text'] as String);
          default:
            throw const FormatException();
        }
      }
      return lines.join('\n');
    } catch (_) {
      // Never forward an invalid base64/UTF-8 value or any text in an error.
      throw const FormatException('Unsupported story document');
    }
  }

  static void _applyEdits(Map sections, List ids, Map edits) {
    final additions = <Object?, List<Object>>{};
    for (final MapEntry(:key, :value) in edits.entries) {
      if (value is! Map || key == null) throw const FormatException();
      switch (value['type']) {
        case 0:
          if (sections.containsKey(key)) throw const FormatException();
          sections[key] = value['section'];
          (additions[value['after'] ?? 0] ??= []).add(key);
        case 1:
          if (!sections.containsKey(key)) throw const FormatException();
          final raw = value['diff'] as Map;
          final diff = (raw['diff'] ?? raw) as Map;
          if (diff.containsKey('to')) {
            sections[key] = diff['to'];
            continue;
          }
          final section = sections[key] as Map;
          final original = section['text'] as String;
          final text = StringBuffer();
          var position = 0;
          for (final part in diff['parts'] as List) {
            final offset = part['from'] as int;
            final removed = part['delete'] as String;
            final at = position + offset;
            if (offset < 0 || !original.startsWith(removed, at)) {
              throw const FormatException();
            }
            text.write(original.substring(position, at));
            text.write(part['insert'] as String);
            position = at + removed.length;
          }
          section['text'] = '$text${original.substring(position)}';
        case 2:
          if (sections.remove(key) == null) throw const FormatException();
        default:
          throw const FormatException();
      }
    }
    if (edits.isEmpty) return;
    final stack = <Object?>[...ids.reversed, 0];
    ids.clear();
    while (stack.isNotEmpty) {
      final id = stack.removeLast();
      if (id != 0 && sections.containsKey(id)) ids.add(id);
      final children = additions.remove(id);
      if (children != null) stack.addAll(children.reversed);
    }
    if (ids.length != sections.length || additions.isNotEmpty) {
      throw const FormatException();
    }
  }

  /// Emit one neutral section per line without exporting undo history.
  static String encode(String text) {
    final writer = _DocumentWriter();
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    if (lines.length > 100000) throw const FormatException();
    final ids = [for (var i = 1; i <= lines.length; i++) i];
    writer.extension(20, {
      'sections': <int, Object>{
        for (final id in ids)
          id: <String, Object?>{
            'type': 1,
            'text': lines[id - 1],
            'meta': <int, Object>{},
            'source': null,
            'origin': const [],
            'formatting': const [],
          },
      },
      'order': ids,
      'history': const _History(),
      'dirtySections': <int, Object>{},
      'step': 1,
    });
    return base64Encode(writer.bytes.takeBytes());
  }
}

class _DocumentReader {
  _DocumentReader(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  int _position = 0;
  int _budget = 1500000;
  final _records = <int, List<String>>{};
  final _strings = ['', ''];
  final _offsets = [0, 0];
  int _bundleEnd = 0;
  int _nextBundle = 0;

  Map document() {
    if (_byte() != 0xd4 || _byte() != 20 || _byte() != 0) {
      throw const FormatException();
    }
    final result = _read(0) as Map;
    if (_bundleEnd == 0
        ? _position != bytes.length
        : (_position != _nextBundle || _bundleEnd != bytes.length)) {
      throw const FormatException();
    }
    return result;
  }

  int _take(int count) {
    final start = _position;
    _position += count;
    if (count < 0 || _position > bytes.length) throw const FormatException();
    return start;
  }

  int _byte() => bytes[_take(1)];
  int _short() => data.getUint16(_take(2));
  int _long() => data.getUint32(_take(4));
  String _string(int length) =>
      utf8.decode(Uint8List.sublistView(bytes, _take(length), _position));

  Object? _read(int depth) {
    if (depth > 64 || --_budget < 0) throw const FormatException();
    final tag = _byte();
    if (tag < 0x80) {
      final keys = _records[tag];
      return keys == null ? tag : _record(keys, depth);
    }
    if (tag < 0x90) return _map(tag & 15, depth);
    if (tag < 0xa0) return _array(tag & 15, depth);
    if (tag < 0xc0) return _string(tag & 31);
    if (tag >= 0xe0) return tag - 256;
    switch (tag) {
      case 0xc0:
        return null;
      case 0xc1:
        final size = _read(depth + 1) as int;
        final index = size < 0 ? 0 : 1;
        final start = _offsets[index];
        final end = start + size.abs();
        _offsets[index] = end;
        return _strings[index].substring(start, end);
      case 0xc2:
        return false;
      case 0xc3:
        return true;
      case 0xc4 || 0xc5 || 0xc6:
        _take(_length(tag - 0xc4));
        return null;
      case 0xca:
        return data.getFloat32(_take(4));
      case 0xcb:
        return data.getFloat64(_take(8));
      case 0xcc:
        return _byte();
      case 0xcd:
        return _short();
      case 0xce:
        return _long();
      case 0xcf:
        return data.getUint64(_take(8));
      case 0xd0:
        return data.getInt8(_take(1));
      case 0xd1:
        return data.getInt16(_take(2));
      case 0xd2:
        return data.getInt32(_take(4));
      case 0xd3:
        return data.getInt64(_take(8));
      case 0xd9 || 0xda || 0xdb:
        return _string(_length(tag - 0xd9));
      case 0xdc || 0xdd:
        return _array(tag == 0xdc ? _short() : _long(), depth);
      case 0xde || 0xdf:
        return _map(tag == 0xde ? _short() : _long(), depth);
      default:
        final length = tag < 0xca ? _length(tag - 0xc7) : 1 << (tag - 0xd4);
        final type = _byte();
        final at = _take(length);
        if (type == 0x72 && length == 1) {
          final id = 0x40 | (bytes[at] & 63);
          final fields = _read(depth + 1) as List;
          if (fields.length > 256) throw const FormatException();
          final keys = fields.cast<String>();
          _records[id] = keys;
          return _record(keys, depth);
        }
        if (type == 0x62 && length >= 4) {
          final resume = _position;
          _nextBundle = at + data.getUint32(at);
          if (_nextBundle < resume || _nextBundle < _bundleEnd) {
            throw const FormatException();
          }
          _position = _nextBundle;
          for (var i = 0; i < 2; i++) {
            final marker = _byte();
            if (marker >= 0xa0 && marker < 0xc0) {
              _strings[i] = _string(marker & 31);
            } else if (marker >= 0xd9 && marker <= 0xdb) {
              _strings[i] = _string(_length(marker - 0xd9));
            } else {
              throw const FormatException();
            }
            _offsets[i] = 0;
          }
          _bundleEnd = _position;
          _position = resume;
          return _read(depth + 1);
        }
        if (type == 0 || type == 0xff || type == 0x74) return null;
        if (length == 1 &&
            const {20, 30, 31, 40, 41, 42, 0x73}.contains(type)) {
          return _read(depth + 1);
        }
        throw const FormatException();
    }
  }

  int _length(int kind) => switch (kind) {
    0 => _byte(),
    1 => _short(),
    _ => _long(),
  };
  List<Object?> _array(int n, int depth) {
    if (n > _budget) throw const FormatException();
    return [for (var i = 0; i < n; i++) _read(depth + 1)];
  }

  Map<String, Object?> _record(List<String> fields, int depth) => {
    for (final field in fields) field: _read(depth + 1),
  };

  Map<Object, Object?> _map(int n, int depth) {
    if (n > _budget ~/ 2) throw const FormatException();
    final map = <Object, Object?>{};
    for (var i = 0; i < n; i++) {
      final key = _read(depth + 1);
      if (key == null || map.containsKey(key)) throw const FormatException();
      map[key] = _read(depth + 1);
    }
    return map;
  }
}

class _History {
  const _History();
}

class _DocumentWriter {
  final bytes = BytesBuilder(copy: false);
  final _records = <String, int>{};

  void extension(int kind, Map<String, Object?> value) {
    bytes.add([0xd4, kind, 0]);
    _write(value);
  }

  void _number(int tag, int n) {
    final buf = ByteData(5)
      ..setUint8(0, tag)
      ..setUint32(1, n);
    bytes.add(buf.buffer.asUint8List());
  }

  void _write(Object? value) {
    switch (value) {
      case null:
        bytes.add(const [0xd4, 0, 0]); // msgpackr undefined
      case int n:
        if (n < 64) {
          bytes.addByte(n);
        } else {
          _number(0xce, n);
        }
      case String text:
        final data = utf8.encode(text);
        _number(0xdb, data.length);
        bytes.add(data);
      case List list:
        _number(0xdd, list.length);
        for (final item in list) {
          _write(item);
        }
      case Map<String, Object?> record:
        final shape = record.keys.join('|');
        final id = _records[shape];
        if (id != null) {
          bytes.addByte(id);
        } else {
          final index = 0x40 + _records.length;
          _records[shape] = index;
          bytes.add([0xd4, 0x72, index]);
          _write(record.keys.toList());
        }
        for (final field in record.values) {
          _write(field);
        }
      case Map map:
        _number(0xdf, map.length);
        for (final item in map.entries) {
          _write(item.key);
          _write(item.value);
        }
      case _History():
        extension(30, {'root': 0, 'current': 0, 'nodes': const []});
      default:
        throw const FormatException();
    }
  }
}
