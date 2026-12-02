/// Typed error codes shared with the native engine (spec §9).
enum EngineErrorCode {
  pickCancelled('PICK_CANCELLED'),
  unsupportedCodec('UNSUPPORTED_CODEC'),
  durationLimit('DURATION_LIMIT'),
  invalidMedia('INVALID_MEDIA'),
  hdrUnsupported('HDR_UNSUPPORTED'),
  hdrExportValidationFailed('HDR_EXPORT_VALIDATION_FAILED'),
  storageFull('STORAGE_FULL'),
  encoderUnavailable('ENCODER_UNAVAILABLE'),
  permissionDenied('PERMISSION_DENIED'),
  exportInterrupted('EXPORT_INTERRUPTED'),
  exportBusy('EXPORT_BUSY'),
  cancelled('CANCELLED'),
  exportFailed('EXPORT_FAILED'),
  unknown('UNKNOWN');

  const EngineErrorCode(this.wire);
  final String wire;

  static EngineErrorCode fromWire(String? code) {
    for (final value in values) {
      if (value.wire == code) return value;
    }
    return EngineErrorCode.unknown;
  }
}

class EngineException implements Exception {
  const EngineException(this.code, [this.message, this.details]);

  final EngineErrorCode code;

  /// Developer-facing message. Never shown verbatim to users and never
  /// contains file paths (privacy rule, spec §9).
  final String? message;
  final Map<String, Object?>? details;

  @override
  String toString() => 'EngineException(${code.wire}${message == null ? '' : ': $message'})';
}
