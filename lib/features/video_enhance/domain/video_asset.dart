import 'dart:math' as math;

/// Source/output video metadata as reported by the native inspector.
/// Unknown fields are nullable (spec §6.1).
class VideoMetadata {
  const VideoMetadata({
    required this.localPath,
    required this.width,
    required this.height,
    required this.durationMs,
    this.assetId,
    this.displayRotation = 0,
    this.nominalFps,
    this.variableFrameRate,
    this.codec,
    this.codecProfile,
    this.audioPresent = false,
    this.audioCodec,
    this.colorPrimaries,
    this.transfer,
    this.matrix,
    this.bitDepth,
    this.colorRange,
    this.hdrType,
    this.isHdr = false,
    this.byteSize,
    this.videoBitrate,
  });

  final String? assetId;
  final String localPath;

  /// Encoded (storage) dimensions, before [displayRotation].
  final int width;
  final int height;

  /// Clockwise degrees: 0, 90, 180 or 270.
  final int displayRotation;
  final int durationMs;
  final double? nominalFps;
  final bool? variableFrameRate;
  final String? codec;
  final String? codecProfile;
  final bool audioPresent;
  final String? audioCodec;
  final String? colorPrimaries;
  final String? transfer;
  final String? matrix;
  final int? bitDepth;
  final String? colorRange;
  final String? hdrType;
  final bool isHdr;
  final int? byteSize;
  final int? videoBitrate;

  bool get _swapsAxes => displayRotation % 180 != 0;

  /// Dimensions as the viewer sees them.
  int get displayWidth => _swapsAxes ? height : width;
  int get displayHeight => _swapsAxes ? width : height;

  double get displayAspectRatio => displayHeight == 0 ? 1 : displayWidth / displayHeight;

  bool get isPortrait => displayHeight > displayWidth;

  int get shortEdge => math.min(displayWidth, displayHeight);

  factory VideoMetadata.fromMap(Map<String, Object?> map) {
    double? asDouble(Object? v) => v is num ? v.toDouble() : null;
    int? asInt(Object? v) => v is num ? v.round() : null;
    final rotation = (asInt(map['displayRotation']) ?? 0) % 360;
    return VideoMetadata(
      assetId: map['assetId'] as String?,
      localPath: map['localPath'] as String? ?? '',
      width: asInt(map['width']) ?? 0,
      height: asInt(map['height']) ?? 0,
      displayRotation: rotation < 0 ? rotation + 360 : rotation,
      durationMs: asInt(map['durationMs']) ?? 0,
      nominalFps: asDouble(map['nominalFps']),
      variableFrameRate: map['variableFrameRate'] as bool?,
      codec: map['codec'] as String?,
      codecProfile: map['codecProfile'] as String?,
      audioPresent: map['audioPresent'] as bool? ?? false,
      audioCodec: map['audioCodec'] as String?,
      colorPrimaries: map['colorPrimaries'] as String?,
      transfer: map['transfer'] as String?,
      matrix: map['matrix'] as String?,
      bitDepth: asInt(map['bitDepth']),
      colorRange: map['colorRange'] as String?,
      hdrType: map['hdrType'] as String?,
      isHdr: map['isHdr'] as bool? ?? false,
      byteSize: asInt(map['byteSize']),
      videoBitrate: asInt(map['videoBitrate']),
    );
  }

  Map<String, Object?> toMap() => {
        'assetId': assetId,
        'localPath': localPath,
        'width': width,
        'height': height,
        'displayRotation': displayRotation,
        'durationMs': durationMs,
        'nominalFps': nominalFps,
        'variableFrameRate': variableFrameRate,
        'codec': codec,
        'codecProfile': codecProfile,
        'audioPresent': audioPresent,
        'audioCodec': audioCodec,
        'colorPrimaries': colorPrimaries,
        'transfer': transfer,
        'matrix': matrix,
        'bitDepth': bitDepth,
        'colorRange': colorRange,
        'hdrType': hdrType,
        'isHdr': isHdr,
        'byteSize': byteSize,
        'videoBitrate': videoBitrate,
      };
}
