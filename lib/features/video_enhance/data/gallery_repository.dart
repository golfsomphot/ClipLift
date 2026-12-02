import 'package:share_plus/share_plus.dart';

import 'video_engine_repository.dart';

enum ShareOutcome { shared, dismissed, unavailable }

abstract interface class GalleryRepository {
  /// Completes only after the OS confirms the save.
  Future<void> save(String path);
  Future<ShareOutcome> share(String path);
}

class DeviceGalleryRepository implements GalleryRepository {
  DeviceGalleryRepository(this._engine);

  final VideoEngine _engine;

  @override
  Future<void> save(String path) => _engine.saveToGallery(path);

  @override
  Future<ShareOutcome> share(String path) async {
    final result = await Share.shareXFiles([XFile(path, mimeType: 'video/mp4')]);
    return switch (result.status) {
      ShareResultStatus.success => ShareOutcome.shared,
      ShareResultStatus.dismissed => ShareOutcome.dismissed,
      ShareResultStatus.unavailable => ShareOutcome.unavailable,
    };
  }
}
