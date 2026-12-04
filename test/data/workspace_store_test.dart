import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/features/video_enhance/data/workspace_store.dart';

void main() {
  test('storageBytes counts only temporary session files', () async {
    final base = await Directory.systemTemp.createTemp('cliplift-storage-test-');
    addTearDown(() => base.delete(recursive: true));
    final store = WorkspaceStore(baseDir: () async => base);
    final workspace = await store.create();

    await File('${workspace.input.path}/source.mov').writeAsBytes(List.filled(10, 1));
    await File('${workspace.preview.path}/frame.jpg').writeAsBytes(List.filled(5, 2));
    await File('${base.path}/other.txt').writeAsBytes(List.filled(99, 3));

    expect(await store.storageBytes(), 15);
    await store.delete(workspace);
    expect(await store.storageBytes(), 0);
  });
}
