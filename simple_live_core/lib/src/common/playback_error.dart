enum PlaybackErrorType {
  offline,
  forbidden,
  expired,
  verificationRequired,
  rateLimited,
  unsupported,
  malformed,
  invalidInput,
  notFound,
  network,
  timeout,
  cancelled,
}

class PlaybackException implements Exception {
  final PlaybackErrorType type;
  final String message;

  PlaybackException(this.type, [this.message = ""]);

  @override
  String toString() {
    return message.isEmpty ? type.name : "${type.name}: $message";
  }
}
