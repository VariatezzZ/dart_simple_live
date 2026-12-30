import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:simple_live_core/src/common/playback_error.dart';

/// Returns true for JSON bool true or a non-zero number.
bool flagValue(dynamic value) {
  if (value == null) {
    return false;
  }
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final text = value.trim().toLowerCase();
    if (text == "true") {
      return true;
    }
    if (text == "false" || text.isEmpty) {
      return false;
    }
    final parsed = num.tryParse(text);
    return parsed != null && parsed != 0;
  }
  return false;
}

/// Parses a non-negative integer from JSON values used by playback APIs.
int? numberValue(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return value >= 0 ? value : null;
  }
  if (value is double) {
    if (!value.isFinite || value != value.truncateToDouble()) {
      return null;
    }
    final result = value.toInt();
    return result >= 0 ? result : null;
  }
  if (value is String) {
    final result = int.tryParse(value.trim());
    return result != null && result >= 0 ? result : null;
  }
  return null;
}

Map<dynamic, dynamic>? mapValue(dynamic value) {
  return value is Map ? value : null;
}

List<dynamic>? arrayValue(dynamic value) {
  return value is List ? value : null;
}

String textValue(dynamic value, {int limit = 64}) {
  if (value == null) {
    return "";
  }
  var text = value.toString().replaceAll(RegExp(r"[\x00-\x1f\x7f]"), "");
  text = text.trim();
  if (text.length > limit) {
    text = text.substring(0, limit);
  }
  return text;
}

bool lockedKeys(dynamic value, List<String> keys) {
  final map = mapValue(value);
  if (map == null) {
    return false;
  }
  for (final key in keys) {
    final item = map[key];
    if (item == null || item == false) {
      continue;
    }
    if (item is String) {
      final text = item.trim();
      if (text.isEmpty ||
          text.toLowerCase() == "false" ||
          text == "0") {
        continue;
      }
      return true;
    }
    if (numberValue(item) == 0) {
      continue;
    }
    return true;
  }
  return false;
}

const Set<String> playLockedKeys = {
  "drm",
  "drm_type",
  "is_drm",
  "encrypted",
  "is_encrypted",
  "need_sign",
  "is_paid",
  "diamondFan",
};

const Set<String> roomLockedKeys = {
  "is_password",
  "ban_display",
  "need_login",
  "ticket_required",
  "is_paid",
  "drm",
  "login_required",
  "is_secret",
  "mosaic_status",
  "enableEncryption",
};

/// Validates a media endpoint and optionally upgrades HTTP to the same HTTPS host.
Uri? parseMediaUri(
  String raw, {
  required List<String> hostSuffixes,
  bool upgradeHttp = false,
  bool allowHls = true,
  bool requireHls = false,
  bool requireFlv = false,
}) {
  if (raw.isEmpty ||
      raw.length > 8192 ||
      raw.contains('\\') ||
      raw.contains(RegExp(r"[\s\x00-\x1f\x7f]"))) {
    return null;
  }
  var value = raw;
  if (upgradeHttp && value.startsWith("http://")) {
    value = "https://${value.substring(7)}";
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != "https" ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (host.isEmpty ||
      host.split(".").any((part) => part.isEmpty) ||
      !hostSuffixes.any((suffix) => host.endsWith(suffix))) {
    return null;
  }
  final path = uri.path;
  final hls = path.endsWith(".m3u8");
  final flv = path.endsWith(".flv");
  if (requireHls && !hls) {
    return null;
  }
  if (requireFlv && !flv) {
    return null;
  }
  if (!allowHls && hls) {
    return null;
  }
  if (!hls && !flv) {
    return null;
  }
  return uri;
}

int? _minExpiry(int? current, int? value) {
  if (value == null) {
    return current;
  }
  if (current == null || value < current) {
    return value;
  }
  return current;
}

int? queryExpiry(
  Uri uri, {
  Set<String> numericKeys = const {"expires", "expire", "expire_time", "deadline"},
  Set<String> hexKeys = const {"wsTime", "txTime"},
}) {
  int? result;
  uri.queryParametersAll.forEach((key, values) {
    for (final value in values) {
      if (numericKeys.contains(key)) {
        final parsed = int.tryParse(value);
        if (parsed != null) {
          result = _minExpiry(result, parsed);
        }
      } else if (hexKeys.contains(key)) {
        final parsed = int.tryParse(value, radix: 16);
        if (parsed != null) {
          result = _minExpiry(result, parsed);
        }
      }
    }
  });
  return result;
}

bool isExpired(int? expiresAt, {int? now}) {
  if (expiresAt == null) {
    return false;
  }
  final current = now ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return expiresAt <= current;
}

String randomHex(int length) {
  final random = Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(random.nextInt(16).toRadixString(16));
  }
  return buffer.toString();
}

String md5Hex(String value) {
  return md5.convert(utf8.encode(value)).toString();
}

String encodeQueryPairs(List<MapEntry<String, String>> pairs) {
  return pairs
      .map((entry) =>
          "${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}")
      .join("&");
}

void checkPlaybackCancel(CancelToken? cancel) {
  if (cancel?.isCancelled ?? false) {
    throw PlaybackException(PlaybackErrorType.cancelled, "Request cancelled");
  }
}

int? videoCodecRank(dynamic name) {
  final text = name?.toString().toLowerCase();
  if (text == "h264" || text == "avc" || text == "avc1") {
    return 0;
  }
  if (text == "hevc" || text == "h265" || text == "hvc1" || text == "hev1") {
    return 1;
  }
  return null;
}

String videoCodecName(int? rank) {
  if (rank == 0) {
    return "avc";
  }
  if (rank == 1) {
    return "hevc";
  }
  return "unknown";
}

PlaybackException playbackErrorFromDio(Object error) {
  if (error is PlaybackException) {
    return error;
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.cancel) {
      return PlaybackException(PlaybackErrorType.cancelled, "Request cancelled");
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return PlaybackException(PlaybackErrorType.timeout, "Request timeout");
    }
    final status = error.response?.statusCode;
    if (status == 404) {
      return PlaybackException(PlaybackErrorType.notFound, "Not found");
    }
    if (status == 429) {
      return PlaybackException(PlaybackErrorType.rateLimited, "Rate limited");
    }
    if (status == 401 || status == 403 || status == 412) {
      return PlaybackException(PlaybackErrorType.forbidden, "Forbidden");
    }
    return PlaybackException(PlaybackErrorType.network, "Network error");
  }
  return PlaybackException(PlaybackErrorType.network, error.toString());
}
