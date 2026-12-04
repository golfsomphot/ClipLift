import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

/// Per-session workspace in the app cache (spec §9):
/// `<cache>/ve_sessions/<id>/{input,preview,output}`.
class SessionWorkspace {
  SessionWorkspace(this.id, this.root);

  final String id;
  final Directory root;

  Directory get input => Directory('${root.path}/input');
  Directory get preview => Directory('${root.path}/preview');
  Directory get output => Directory('${root.path}/output');

  String previewPath(String name) => '${preview.path}/$name.jpg';
  String partialOutputPath(String jobId) => '${output.path}/$jobId.partial.mp4';
  String finalOutputPath(String jobId) => '${output.path}/enhanced_$jobId.mp4';
}

class WorkspaceStore {
  WorkspaceStore({Future<Directory> Function()? baseDir}) : _baseDir = baseDir ?? getTemporaryDirectory;

  final Future<Directory> Function() _baseDir;
  final _random = Random.secure();

  Future<Directory> _sessionsRoot() async => Directory('${(await _baseDir()).path}/ve_sessions');

  String _newId() =>
      '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 32).toRadixString(36)}';

  Future<SessionWorkspace> create() async {
    final id = _newId();
    final dir = Directory('${(await _sessionsRoot()).path}/$id');
    final ws = SessionWorkspace(id, dir);
    await ws.input.create(recursive: true);
    await ws.preview.create(recursive: true);
    await ws.output.create(recursive: true);
    return ws;
  }

  Future<void> delete(SessionWorkspace ws) async {
    if (await ws.root.exists()) await ws.root.delete(recursive: true);
  }

  /// Current bytes used by temporary ClipLift sessions, excluding gallery saves.
  Future<int> storageBytes() async {
    final root = await _sessionsRoot();
    if (!await root.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          total += await entity.length();
        } on FileSystemException {
          // An active export or cleanup may remove a file while scanning.
        }
      }
    } on FileSystemException {
      // The session directory may disappear while cleanup is running.
    }
    return total;
  }

  /// Called on launch: removes previous sessions (orphan partials, previews,
  /// unsaved results). Gallery files live outside the cache and are never
  /// touched.
  Future<int> cleanupOrphans({String? keepId}) async {
    final root = await _sessionsRoot();
    if (!await root.exists()) return 0;
    var removed = 0;
    await for (final entity in root.list()) {
      if (entity is Directory && !entity.path.endsWith('/$keepId')) {
        try {
          await entity.delete(recursive: true);
          removed++;
        } on FileSystemException {
          // A file may still be in use (e.g. share sheet); retry next launch.
        }
      }
    }
    return removed;
  }
}
