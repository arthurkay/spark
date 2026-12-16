import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/api/opencode_client.dart';
import 'package:spark/core/models/attachment.dart';

void main() {
  test('a prompt attachment is sent as a data: URI with its name', () {
    final a = Attachment(
      name: 'a.txt',
      path: '/x/a.txt',
      mime: 'text/plain',
      bytes: Uint8List.fromList(utf8.encode('hello')),
    );
    expect(promptFile(a), {
      'uri': 'data:text/plain;base64,${base64Encode(utf8.encode('hello'))}',
      'name': 'a.txt',
    });
  });
}
