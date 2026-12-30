/// Lightweight live room status returned by status-only queries.
class LiveStatusInfo {
  const LiveStatusInfo({
    required this.isLive,
    this.startTime,
    this.anchorUid,
  });

  /// Whether the room is broadcasting right now.
  final bool isLive;

  /// Live start time in seconds since epoch, as a string.
  final String? startTime;

  /// Anchor uid when the platform exposes it, used for batch queries.
  final String? anchorUid;
}
