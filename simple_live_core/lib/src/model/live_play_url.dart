import 'dart:convert';

class LivePlaySource {
  final String url;
  final Map<String, String> headers;
  final String protocol;
  final String? qualityId;
  final String? lineId;
  final int? expiresAt;
  final String? videoCodec;
  final String? label;

  LivePlaySource({
    required this.url,
    required this.headers,
    required this.protocol,
    this.qualityId,
    this.lineId,
    this.expiresAt,
    this.videoCodec,
    this.label,
  });

  @override
  String toString() {
    return json.encode({
      "url": url,
      "headers": headers,
      "protocol": protocol,
      "qualityId": qualityId,
      "lineId": lineId,
      "expiresAt": expiresAt,
      "videoCodec": videoCodec,
      "label": label,
    });
  }
}

class LivePlayUrl {
  /// 播放地址
  final List<String> urls;

  /// 请求头
  final Map<String, String>? headers;

  /// Structured playback sources aligned with the Rust implementation.
  final List<LivePlaySource>? sources;

  LivePlayUrl({
    required this.urls,
    this.headers,
    this.sources,
  });

  @override
  String toString() {
    return json.encode({
      "urls": urls,
      "headers": headers.toString(),
      "sources": sources?.map((e) => e.toString()).toList(),
    });
  }
}
