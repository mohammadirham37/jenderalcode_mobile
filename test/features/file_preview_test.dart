import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:jenderalcode_mobile/core/rpc/rpc_client.dart';
import 'package:jenderalcode_mobile/features/project/file_preview.dart';

void main() {
  test('documents and images get a preview, other files the editor', () {
    expect(previewKindOf('docs/Laporan.DOCX'), PreviewKind.docx);
    expect(previewKindOf('a/b.xlsx'), PreviewKind.sheet);
    expect(previewKindOf('slides.pptx'), PreviewKind.pptx);
    expect(previewKindOf('x.pdf'), PreviewKind.pdf);
    expect(previewKindOf('logo.png'), PreviewKind.image);
    expect(previewKindOf('logo.svg'), PreviewKind.svg);
    expect(previewKindOf('rekaman.MP4'), PreviewKind.video);
    expect(previewKindOf('suara.mp3'), PreviewKind.audio);
    expect(previewKindOf('main.dart'), isNull);
    expect(previewKindOf('.png'), isNull);
    expect(previewKindOf('Makefile'), isNull);
  });

  test('bytes are fetched piece by piece until done', () async {
    final data = List<int>.generate(1000, (i) => i % 251);
    final offsets = <int>[];
    final got = await fetchFileBytes((offset) async {
      offsets.add(offset);
      final end = (offset + 400).clamp(0, data.length);
      return {'size': data.length, 'data': base64Encode(data.sublist(offset, end)), 'done': end >= data.length};
    });
    expect(got, data);
    expect(offsets, [0, 400, 800]);
  });

  test('an old desktop gets a clear message', () {
    expect(previewError(const RpcError('bad_request', 'unknown method fs.read_bytes')),
        contains('Update JenderalCode Desktop'));
  });
}
