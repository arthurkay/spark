import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/file_node.dart';

Uint8List _utf8(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('FileContent.decodedBytes', () {
    test('decodes base64 content', () {
      final content = FileContent.fromJson({
        'content': base64Encode(utf8.encode('%PDF-1.4')),
        'encoding': 'base64',
      });
      expect(content.isBase64Encoded, isTrue);
      expect(content.decodedBytes, Uint8List.fromList(utf8.encode('%PDF-1.4')));
    });

    test('passes plain text through as utf8 bytes', () {
      const content = FileContent(content: 'hello');
      expect(content.decodedBytes, Uint8List.fromList(utf8.encode('hello')));
    });

    test('returns null for invalid base64', () {
      const content = FileContent(
        content: '!!!not-base64!!!',
        encoding: 'base64',
      );
      expect(content.decodedBytes, isNull);
    });
  });

  group('FileContent.fromBytes', () {
    test('source files with non-text MIME types are text', () {
      for (final mime in [
        'video/mp2t',
        'application/vnd.dart',
        'application/x-sh',
        'application/toml',
        'application/sql',
        'application/octet-stream',
        null,
      ]) {
        final c = FileContent.fromBytes(_utf8('x = "ü"\n'), mimeType: mime);
        expect(c.isBinary, isFalse, reason: '$mime');
        expect(c.content, 'x = "ü"\n');
      }
    });

    test('NUL bytes or invalid UTF-8 are binary', () {
      expect(
        FileContent.fromBytes(Uint8List.fromList([65, 0, 66])).isBinary,
        isTrue,
      );
      expect(
        FileContent.fromBytes(Uint8List.fromList([0xC3, 0x28])).isBinary,
        isTrue,
      );
    });

    test('images, audio and PDFs stay binary for their viewers', () {
      for (final mime in ['image/png', 'audio/mpeg', 'application/pdf']) {
        final c = FileContent.fromBytes(_utf8('%PDF-1.4'), mimeType: mime);
        expect(c.isBinary, isTrue, reason: mime);
        expect(c.mimeType, mime);
      }
    });

    test('SVG is text', () {
      final c = FileContent.fromBytes(
        _utf8('<svg/>'),
        mimeType: 'image/svg+xml',
      );
      expect(c.isBinary, isFalse);
    });
  });
}
