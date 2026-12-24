enum UpdateError {
  offline,
  rateLimited,
  invalidResponse,
  download,
  integrity,
  untrusted,
  blocked,
  incompatible,
  storage,
  aborted,
  cannotOpen,
  unknown,
}

class UpdateException implements Exception {
  final UpdateError error;

  /// For [UpdateError.rateLimited]: when GitHub allows another request.
  final DateTime? retryAt;

  const UpdateException(this.error, {this.retryAt});

  /// True when GitHub answered something, whatever it was. Only these count
  /// as a daily check; being offline must not burn the day.
  bool get gotResponse => error != UpdateError.offline;

  @override
  String toString() => 'UpdateException($error)';
}
