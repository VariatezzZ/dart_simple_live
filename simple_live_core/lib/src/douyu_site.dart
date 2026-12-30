import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/playback_error.dart';
import 'package:simple_live_core/src/common/playback_utils.dart';
import 'package:simple_live_core/src/danmaku/douyu_danmaku.dart';
import 'package:simple_live_core/src/interface/live_danmaku.dart';
import 'package:simple_live_core/src/interface/live_site.dart';
import 'package:simple_live_core/src/model/live_anchor_item.dart';
import 'package:simple_live_core/src/model/live_category.dart';
import 'package:simple_live_core/src/model/live_message.dart';
import 'package:simple_live_core/src/model/live_play_url.dart';
import 'package:simple_live_core/src/model/live_room_item.dart';
import 'package:simple_live_core/src/model/live_search_result.dart';
import 'package:simple_live_core/src/model/live_room_detail.dart';
import 'package:simple_live_core/src/model/live_status_info.dart';
import 'package:simple_live_core/src/model/live_play_quality.dart';
import 'package:simple_live_core/src/model/live_category_result.dart';

class DouyuSite implements LiveSite {
  @override
  String id = "douyu";

  @override
  String name = "斗鱼直播";

  String cookie = "";

  @override
  LiveDanmaku getDanmaku() => DouyuDanmaku();

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getJson(
      "https://m.douyu.com/api/cate/list",
    );
    var subCateList = result["data"]["cate2Info"] as List;
    for (var item in result["data"]["cate1Info"]) {
      var cate1Id = item["cate1Id"];
      var cate1Name = item["cate1Name"];
      List<LiveSubCategory> subCategories = [];
      subCateList.where((x) => x["cate1Id"] == cate1Id).forEach((element) {
        subCategories.add(
          LiveSubCategory(
            pic: element["icon"],
            id: element["cate2Id"].toString(),
            parentId: cate1Id.toString(),
            name: element["cate2Name"].toString(),
          ),
        );
      });
      categories.add(
        LiveCategory(
          id: cate1Id.toString(),
          name: cate1Name.toString(),
          children: subCategories,
        ),
      );
    }
    // 根据ID排序
    categories.sort((a, b) => int.parse(a.id).compareTo(int.parse(b.id)));

    return categories;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/gapi/rkc/directory/mixList/2_${category.id}/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (item["type"] != 1) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: item['rn'].toString(),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    var hasMore = page < result['data']['pgcnt'];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  static const String _webUserAgent =
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
  static const String _encryptionUrl =
      "https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption";
  static const String _playUrl = "https://www.douyu.com/lapi/live/getH5PlayV1/";

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
    CancelToken? cancel,
  }) async {
    checkPlaybackCancel(cancel);
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final roomId = detail.roomId;
    _validateDouyuRoomId(roomId);
    try {
      final response = await _fetchRoomResponse(roomId, cancel);
      final tracks = _douyuDirectTracks(response, roomId);
      return tracks
          .map((item) =>
              LivePlayQuality(quality: item.label, data: item.id))
          .toList();
    } catch (e) {
      final playbackError = _asPlaybackError(e);
      if (playbackError.type != PlaybackErrorType.verificationRequired) {
        throw playbackError;
      }
    }
    final visitor = _douyuVisitor();
    final first =
        await _fetchPlayBody(roomId, visitor, "0", "", null, cancel);
    final menu = _parseQualities(first);
    return menu
        .map((item) => LivePlayQuality(quality: item.label, data: item.id))
        .toList();
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
    CancelToken? cancel,
  }) async {
    checkPlaybackCancel(cancel);
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final roomId = detail.roomId;
    _validateDouyuRoomId(roomId);
    final selected = quality.data.toString();
    try {
      final response = await _fetchRoomResponse(roomId, cancel);
      final tracks = _douyuDirectTracks(response, roomId);
      _DouyuTrack? track;
      for (final item in tracks) {
        if (item.id == selected) {
          track = item;
          break;
        }
      }
      if (track == null) {
        throw PlaybackException(
          PlaybackErrorType.unsupported,
          "Selected quality is not available",
        );
      }
      final urls = track.sources.map((e) => e.url).toList();
      if (urls.isEmpty) {
        throw PlaybackException(
          PlaybackErrorType.unsupported,
          "No available playback urls",
        );
      }
      return LivePlayUrl(
        urls: urls,
        headers: {
          "user-agent": _webUserAgent,
          "referer": "https://www.douyu.com/",
        },
        sources: track.sources,
      );
    } catch (e) {
      final playbackError = _asPlaybackError(e);
      if (playbackError.type != PlaybackErrorType.verificationRequired) {
        throw playbackError;
      }
    }

    final visitor = _douyuVisitor();
    final started = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final first = await _fetchPlayBody(
        roomId, visitor, "0", "", started, cancel);
    final menu = _parseQualities(first);
    if (menu.isEmpty) {
      throw PlaybackException(
        PlaybackErrorType.unsupported,
        "Unable to read qualities",
      );
    }
    final defaultQuality = menu.first.id;
    final body = selected == defaultQuality
        ? first
        : await _fetchPlayBody(
            roomId, visitor, selected, "", started, cancel);
    final refreshed = _parseQualities(body);
    if (!refreshed.any((item) => item.id == selected)) {
      throw PlaybackException(
        PlaybackErrorType.unsupported,
        "Selected quality is not available",
      );
    }
    final urls = <String>[];
    final sources = <LivePlaySource>[];
    final seen = <String>{};
    PlaybackException? failure;
    void addLine(Map bodyMap) {
      try {
        final uri = _parsePlayAddress(bodyMap, selected, started);
        final codec = _douyuDeclaredCodec(bodyMap, false);
        if (!codec.valid) {
          throw PlaybackException(
              PlaybackErrorType.unsupported, "Unsupported codec");
        }
        if (uri != null && seen.add(uri.toString())) {
          final source = _douyuSource(
            uri,
            selected,
            sources.length + 1,
            started,
            codec.rank,
          );
          urls.add(source.url);
          sources.add(source);
        }
      } catch (e) {
        failure = _asPlaybackError(e);
      }
    }

    addLine(body);
    final deadline = DateTime.now().add(const Duration(milliseconds: 1500));
    for (final cdn in _parseAlternativeCdns(body)) {
      checkPlaybackCancel(cancel);
      if (urls.length >= 4) {
        break;
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        failure ??= PlaybackException(
            PlaybackErrorType.timeout, "Alternative CDN timeout");
        break;
      }
      try {
        final alternative = await _fetchPlayBody(
          roomId,
          visitor,
          selected,
          cdn,
          started,
          cancel,
        ).timeout(remaining);
        _parseQualities(alternative);
        addLine(alternative);
      } catch (e) {
        failure = _asPlaybackError(e);
      }
    }
    if (urls.isEmpty) {
      throw failure ??
          PlaybackException(
            PlaybackErrorType.unsupported,
            "Unable to read playback urls",
          );
    }
    return LivePlayUrl(
      urls: urls,
      headers: {
        "user-agent": _webUserAgent,
        "referer": "https://www.douyu.com/",
      },
      sources: sources,
    );
  }

  void _validateDouyuRoomId(String roomId) {
    final value = numberValue(roomId);
    if (value == null || value == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid room id");
    }
  }

  PlaybackException _asPlaybackError(Object error) {
    if (error is PlaybackException) {
      return error;
    }
    return playbackErrorFromDio(error);
  }

  String _douyuVisitor() {
    if (cookie.isNotEmpty) {
      final parts = cookie.split(";");
      for (final part in parts) {
        final index = part.indexOf("=");
        if (index <= 0) {
          continue;
        }
        final key = part.substring(0, index).trim();
        final value = part.substring(index + 1).trim();
        if (const ["dy_did", "acf_did", "m_did"].contains(key) &&
            value.isNotEmpty &&
            value.length <= 36 &&
            RegExp(r"^[A-Za-z0-9]+$").hasMatch(value)) {
          return value;
        }
      }
    }
    return randomHex(32);
  }

  Map<String, String> _douyuHeaders(String roomId) {
    final headers = <String, String>{
      "referer": "https://www.douyu.com/$roomId",
      "user-agent": _webUserAgent,
      "accept": "application/json, text/plain, */*",
      "accept-language": "zh-CN,zh;q=0.9",
    };
    if (cookie.isNotEmpty) {
      headers["cookie"] = cookie;
    }
    return headers;
  }

  Future<Map> _fetchRoomResponse(String roomId, CancelToken? cancel) async {
    checkPlaybackCancel(cancel);
    try {
      final response = await HttpClient.instance.dio.get(
        "https://www.douyu.com/betard/$roomId",
        options: Options(
          responseType: ResponseType.json,
          headers: {
            "referer": "https://www.douyu.com/$roomId",
            "user-agent": _webUserAgent,
          },
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          followRedirects: false,
        ),
        cancelToken: cancel,
      );
      final value = response.data;
      final map = value is Map
          ? value
          : value is String
              ? json.decode(value)
              : null;
      if (map is! Map) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid room response");
      }
      final errorCode = numberValue(map["error"]);
      if (errorCode != null && errorCode != 0) {
        throw _douyuStatusError(errorCode);
      }
      final code = numberValue(map["code"]);
      if (code != null && code != 0) {
        throw _douyuStatusError(code);
      }
      return map;
    } on PlaybackException {
      rethrow;
    } catch (e) {
      throw playbackErrorFromDio(e);
    }
  }

  PlaybackException _douyuStatusError(int code) {
    switch (code.abs()) {
      case 404:
        return PlaybackException(PlaybackErrorType.notFound, "Not found");
      case 429:
        return PlaybackException(PlaybackErrorType.rateLimited, "Rate limited");
      case 401:
      case 403:
      case 412:
        return PlaybackException(PlaybackErrorType.forbidden, "Forbidden");
      default:
        return PlaybackException(PlaybackErrorType.malformed, "Request failed");
    }
  }

  Map _douyuRoomEntry(Map response, String requested) {
    final entry = mapValue(response["room"]);
    if (entry == null) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room not found");
    }
    final id = numberValue(entry["room_id"]);
    if (id == null || id == 0) {
      throw PlaybackException(PlaybackErrorType.malformed, "Missing room id");
    }
    final requestedId = numberValue(requested);
    if (requestedId != null && requestedId != id) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room id mismatch");
    }
    if (lockedKeys(entry, [...roomLockedKeys, ...playLockedKeys]) ||
        lockedKeys(entry["room_biz_all"],
            [...roomLockedKeys, ...playLockedKeys])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    return entry;
  }

  bool _douyuLive(Map entry) {
    final status = numberValue(entry["show_status"]);
    if (status == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing live status");
    }
    final replay = flagValue(entry["videoLoop"]) ||
        flagValue(mapValue(entry["room_biz_all"])?["videoLoop"]);
    return status == 1 && !replay;
  }

  List<_DouyuTrack> _douyuDirectTracks(Map response, String requested) {
    final room = _douyuRoomEntry(response, requested);
    final args = mapValue(response["room_args"]);
    final biz = mapValue(room["room_biz_all"]);
    if (lockedKeys(response, [...roomLockedKeys, ...playLockedKeys]) ||
        lockedKeys(room, [...roomLockedKeys, ...playLockedKeys]) ||
        lockedKeys(biz, [...roomLockedKeys, ...playLockedKeys]) ||
        lockedKeys(args, [...roomLockedKeys, ...playLockedKeys])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    if (!_douyuLive(room)) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final rawRates = room["multirates"];
    final rates = arrayValue(rawRates) ?? const [];
    if (rawRates != null && rawRates is! List) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Invalid rates");
    }
    if (rates.length > 32) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Too many rates");
    }
    final roomId = numberValue(room["room_id"]);
    for (final row in [args, ...rates]) {
      final map = mapValue(row);
      final rowRoomId = map == null ? null : map["room_id"];
      if (rowRoomId != null && numberValue(rowRoomId) != roomId) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Room id mismatch");
      }
    }
    final denied = <int>{};
    PlaybackException? reason;
    for (final item in rates) {
      final row = mapValue(item);
      if (row == null) {
        continue;
      }
      if (lockedKeys(row, [...roomLockedKeys, ...playLockedKeys])) {
        reason = PlaybackException(
            PlaybackErrorType.forbidden, "Quality is restricted");
        final rate = numberValue(row["rate"]);
        if (rate == null) {
          throw PlaybackException(
              PlaybackErrorType.forbidden, "Restricted quality rate missing");
        }
        denied.add(rate);
      }
    }
    final candidates = <_DouyuRowCandidate>[];
    var order = 0;
    for (final row in [room, if (args != null) args, ...rates]) {
      final map = mapValue(row);
      if (map == null) {
        continue;
      }
      final rate = numberValue(map["rate"]);
      if (rate == null || denied.contains(rate)) {
        continue;
      }
      final rateOrder = rates.indexWhere(
          (item) => mapValue(item)?["rate"] == map["rate"]);
      final cdn = map["cdn"]?.toString() ?? "";
      candidates.add(_DouyuRowCandidate(
        row: map,
        rate: rate,
        order: rateOrder == -1 ? rates.length : rateOrder,
        secondary: cdn.startsWith("scdn"),
        sequence: order++,
      ));
    }
    candidates.sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      if (byOrder != 0) {
        return byOrder;
      }
      if (a.secondary != b.secondary) {
        return a.secondary ? 1 : -1;
      }
      return a.sequence.compareTo(b.sequence);
    });

    final direct = <_DouyuDirectCandidate>[];
    for (final candidate in candidates) {
      final row = candidate.row;
      final items = <_DouyuRawCandidate>[];
      final liveUrl = row["live_url"]?.toString();
      if (liveUrl != null &&
          liveUrl.isNotEmpty &&
          liveUrl != "0" &&
          liveUrl.toLowerCase() != "false") {
        items.add(_DouyuRawCandidate(_decodeSeparators(liveUrl), null));
      }
      final split = _splitFlv(row);
      if (split != null) {
        items.add(_DouyuRawCandidate(split, false));
      }
      for (final key in const ["hls_url", "m3u8_url", "hls", "m3u8"]) {
        final value = row[key]?.toString();
        if (value != null && value.isNotEmpty) {
          items.add(_DouyuRawCandidate(_decodeSeparators(value), true));
        }
      }
      for (final item in items) {
        final uri = _douyuEndpoint(item.raw);
        if (uri == null) {
          reason = PlaybackException(
              PlaybackErrorType.unsupported, "Unsupported stream url");
          continue;
        }
        final playlist = uri.path.endsWith(".m3u8");
        if (item.requiredHls != null && item.requiredHls != playlist) {
          reason = PlaybackException(
              PlaybackErrorType.unsupported, "Protocol mismatch");
          continue;
        }
        final codec = _douyuDeclaredCodec(row, playlist);
        if (!codec.valid) {
          reason = PlaybackException(
              PlaybackErrorType.unsupported, "Unsupported codec");
          continue;
        }
        direct.add(_DouyuDirectCandidate(
          playlist: playlist,
          rate: candidate.rate,
          uri: uri,
          codecRank: codec.rank,
        ));
      }
    }
    direct.sort((a, b) {
      if (a.playlist == b.playlist) {
        return 0;
      }
      return a.playlist ? 1 : -1;
    });

    final tracks = <_DouyuTrack>[];
    final seen = <String>{};
    for (final candidate in direct) {
      if (seen.contains(candidate.uri.toString())) {
        continue;
      }
      final id = candidate.rate.toString();
      _DouyuTrack? existing;
      for (final track in tracks) {
        if (track.id == id) {
          existing = track;
          break;
        }
      }
      final index = existing == null ? 1 : existing.sources.length + 1;
      try {
        final source = _douyuSource(
          candidate.uri,
          id,
          index,
          null,
          candidate.codecRank,
        );
        seen.add(candidate.uri.toString());
        if (existing != null) {
          existing.sources.add(source);
        } else {
          var label = "Quality ${candidate.rate}";
          for (final item in rates) {
            final row = mapValue(item);
            if (row != null &&
                numberValue(row["rate"]) == candidate.rate) {
              final name = textValue(row["name"], limit: 24);
              if (name.isNotEmpty &&
                  !name.contains("/") &&
                  !name.contains("?") &&
                  !name.contains("=") &&
                  !name.contains("&")) {
                label = name;
              }
              break;
            }
          }
          tracks.add(_DouyuTrack(
            id: id,
            label: label,
            sources: [source],
          ));
        }
      } catch (e) {
        reason = _asPlaybackError(e);
      }
    }
    if (tracks.isEmpty) {
      throw reason ??
          PlaybackException(
            PlaybackErrorType.verificationRequired,
            "Douyu verification required",
          );
    }
    return tracks;
  }

  Uri? _douyuEndpoint(String raw) {
    return parseMediaUri(
      raw,
      hostSuffixes: const [".douyucdn.cn", ".douyucdn2.cn"],
      upgradeHttp: true,
      allowHls: true,
    );
  }

  _DouyuCodecResult _douyuDeclaredCodec(Map row, bool playlist) {
    int? declared;
    for (final key in const ["video_codec", "codec"]) {
      final value = row[key];
      if (value == null) {
        continue;
      }
      final codec = videoCodecRank(value);
      if (codec == null) {
        return _DouyuCodecResult(valid: false);
      }
      if (declared != null && declared != codec) {
        return _DouyuCodecResult(valid: false);
      }
      declared = codec;
    }
    if (playlist && declared == null) {
      return _DouyuCodecResult(valid: false);
    }
    return _DouyuCodecResult(valid: true, rank: declared);
  }

  LivePlaySource _douyuSource(
    Uri uri,
    String id,
    int index,
    int? issuedAt,
    int? codecRank,
  ) {
    final expiresAt = _douyuExpiry(uri, issuedAt);
    if (isExpired(expiresAt)) {
      throw PlaybackException(PlaybackErrorType.expired, "Stream expired");
    }
    final hls = uri.path.endsWith(".m3u8");
    return LivePlaySource(
      url: uri.toString(),
      headers: {
        "user-agent": _webUserAgent,
        "referer": "https://www.douyu.com/",
      },
      protocol: hls ? "hls" : "http-flv",
      qualityId: id,
      lineId: index.toString(),
      expiresAt: expiresAt,
      videoCodec: videoCodecName(codecRank),
      label: hls ? "Line $index HLS" : "Line $index",
    );
  }

  Future<Map> _fetchPlayBody(
    String roomId,
    String visitor,
    String rate,
    String cdn,
    int? started,
    CancelToken? cancel, {
    Duration? timeout,
  }) async {
    checkPlaybackCancel(cancel);
    final referer = "https://www.douyu.com/$roomId";
    final headers = _douyuHeaders(roomId);
    final requestTimeout = timeout ?? const Duration(seconds: 8);
    try {
      final paramsResponse = await HttpClient.instance.dio.get(
        _encryptionUrl,
        queryParameters: {"did": visitor},
        options: Options(
          responseType: ResponseType.json,
          headers: headers,
          sendTimeout: requestTimeout,
          receiveTimeout: requestTimeout,
          followRedirects: false,
        ),
        cancelToken: cancel,
      );
      final paramsValue = paramsResponse.data;
      final paramsMap = paramsValue is Map
          ? paramsValue
          : paramsValue is String
              ? json.decode(paramsValue)
              : null;
      if (paramsMap is! Map) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid encryption response");
      }
      final time = _douyuTimestamp(paramsResponse.headers.value("date"));
      final params = _unwrapDouyuData(paramsMap, roomId);
      final rounds = numberValue(params["enc_time"]);
      if (rounds == null || rounds > 32) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid encryption rounds");
      }
      final special = numberValue(params["is_special"]);
      final String suffix;
      if (special == 0) {
        suffix = "$roomId$time";
      } else if (special == 1) {
        suffix = "";
      } else {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid encryption mode");
      }
      final key = params["key"]?.toString() ?? "";
      final rand = params["rand_str"]?.toString() ?? "";
      if (key.isEmpty ||
          key.length > 1024 ||
          rand.isEmpty ||
          rand.length > 1024) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid encryption fields");
      }
      var value = rand;
      for (var i = 0; i < rounds; i++) {
        value = md5Hex("$value$key");
      }
      final auth = md5Hex("$value$key$suffix");
      final encData = params["enc_data"]?.toString() ?? "";
      if (encData.isEmpty || encData.length > 8192) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid enc_data");
      }
      final response = await HttpClient.instance.dio.post(
        "$_playUrl$roomId",
        data: {
          "enc_data": encData,
          "auth": auth,
          "did": visitor,
          "tt": time.toString(),
          "cdn": cdn,
          "ver": "Douyu_new",
          "rate": rate,
          "hevc": "0",
          "iar": "0",
          "fa": "0",
          "ive": "0",
          "sov": "0",
        },
        options: Options(
          responseType: ResponseType.json,
          headers: {
            ...headers,
            Headers.contentTypeHeader: Headers.formUrlEncodedContentType,
          },
          sendTimeout: requestTimeout,
          receiveTimeout: requestTimeout,
          followRedirects: false,
        ),
        cancelToken: cancel,
      );
      final responseValue = response.data;
      final responseMap = responseValue is Map
          ? responseValue
          : responseValue is String
              ? json.decode(responseValue)
              : null;
      if (responseMap is! Map) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid play response");
      }
      return _unwrapDouyuData(responseMap, roomId);
    } on PlaybackException {
      rethrow;
    } catch (e) {
      throw playbackErrorFromDio(e);
    }
  }

  int _douyuTimestamp(String? header) {
    if (header != null) {
      final match = RegExp(
        r"(\d{1,2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT",
      ).firstMatch(header);
      if (match != null) {
        const months = {
          "Jan": 1,
          "Feb": 2,
          "Mar": 3,
          "Apr": 4,
          "May": 5,
          "Jun": 6,
          "Jul": 7,
          "Aug": 8,
          "Sep": 9,
          "Oct": 10,
          "Nov": 11,
          "Dec": 12,
        };
        final month = months[match.group(2)];
        if (month != null) {
          final date = DateTime.utc(
            int.parse(match.group(3)!),
            month,
            int.parse(match.group(1)!),
            int.parse(match.group(4)!),
            int.parse(match.group(5)!),
            int.parse(match.group(6)!),
          );
          return date.millisecondsSinceEpoch ~/ 1000;
        }
      }
    }
    return DateTime.now().millisecondsSinceEpoch ~/ 1000;
  }

  Map _unwrapDouyuData(Map response, String roomId) {
    final errorCode = numberValue(response["error"]);
    if (errorCode != null && errorCode != 0) {
      throw _douyuStatusError(errorCode);
    }
    final code = numberValue(response["code"]);
    if (code != null && code != 0) {
      throw _douyuStatusError(code);
    }
    final body = mapValue(response["data"]);
    if (body == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing Douyu data");
    }
    if (lockedKeys(response, playLockedKeys.toList()) ||
        lockedKeys(body, [...roomLockedKeys, ...playLockedKeys])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    final returnedRoomId = numberValue(body["room_id"]);
    final expected = numberValue(roomId);
    if (returnedRoomId != null &&
        expected != null &&
        returnedRoomId != expected) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Room id mismatch");
    }
    return body;
  }

  List<_DouyuQuality> _parseQualities(Map body) {
    final actual = numberValue(body["rate"]);
    if (actual == null) {
      throw PlaybackException(PlaybackErrorType.malformed, "Missing Douyu rate");
    }
    final rows = arrayValue(body["multirates"]);
    if (rows != null && rows.length > 32) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Too many Douyu rates");
    }
    final lockedRates = <int>{};
    for (final item in rows ?? const []) {
      final row = mapValue(item);
      if (row == null) {
        continue;
      }
      if (lockedKeys(row, [...roomLockedKeys, ...playLockedKeys])) {
        final rate = numberValue(row["rate"]);
        if (rate == null) {
          throw PlaybackException(
              PlaybackErrorType.forbidden, "Restricted quality rate missing");
        }
        lockedRates.add(rate);
      }
    }
    if (lockedRates.contains(actual)) {
      throw PlaybackException(
          PlaybackErrorType.forbidden, "Quality is restricted");
    }
    final result = <_DouyuQuality>[];
    final seen = <int>{};
    var startIndex = -1;
    if (rows != null) {
      for (var i = 0; i < rows.length; i++) {
        final row = mapValue(rows[i]);
        if (row != null && numberValue(row["rate"]) == actual) {
          startIndex = i;
          break;
        }
      }
    }
    if (startIndex == -1) {
      result.add(_DouyuQuality(id: actual.toString(), label: "Default"));
      startIndex = 0;
    }
    if (rows != null) {
      for (var i = startIndex; i < rows.length; i++) {
        final row = mapValue(rows[i]);
        if (row == null) {
          continue;
        }
        final id = numberValue(row["rate"]);
        if (id == null) {
          continue;
        }
        if (id == 0 && actual != 0) {
          continue;
        }
        if (!seen.add(id)) {
          continue;
        }
        var name = textValue(row["name"], limit: 24);
        if (name.isEmpty ||
            name.contains("/") ||
            name.contains("?") ||
            name.contains("=") ||
            name.contains("&")) {
          name = "Quality $id";
        }
        result.add(_DouyuQuality(id: id.toString(), label: name));
      }
    }
    return result;
  }

  List<String> _parseAlternativeCdns(Map body) {
    final rows = arrayValue(body["cdnsWithName"]);
    if (rows == null || rows.length > 32) {
      return const [];
    }
    final seen = <String>{body["rtmp_cdn"]?.toString() ?? ""};
    for (final item in rows) {
      final row = mapValue(item);
      if (row == null) {
        continue;
      }
      if (lockedKeys(row, [...roomLockedKeys, ...playLockedKeys])) {
        final cdn = row["cdn"]?.toString();
        if (cdn != null) {
          seen.add(cdn);
        }
      }
    }
    final names = <String>[];
    for (final item in rows) {
      final row = mapValue(item);
      if (row == null) {
        continue;
      }
      final cdn = row["cdn"]?.toString() ?? "";
      if (cdn.isEmpty ||
          cdn.length > 64 ||
          !RegExp(r"^[A-Za-z0-9_-]+$").hasMatch(cdn)) {
        continue;
      }
      if (seen.add(cdn)) {
        names.add(cdn);
      }
    }
    names.sort((a, b) {
      final aScdn = a.startsWith("scdn");
      final bScdn = b.startsWith("scdn");
      if (aScdn == bScdn) {
        return 0;
      }
      return aScdn ? 1 : -1;
    });
    return names.take(3).toList();
  }

  Uri? _parsePlayAddress(Map body, String selected, int started) {
    final rate = numberValue(body["rate"]);
    if (rate == null || rate.toString() != selected) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "Douyu rate mismatch");
    }
    if (body["rtmp_url"] == null && body["rtmp_live"] == null) {
      throw PlaybackException(
          PlaybackErrorType.verificationRequired, "Douyu verification required");
    }
    final raw = _splitFlv(body);
    if (raw == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Invalid Douyu stream");
    }
    final uri = parseMediaUri(
      raw,
      hostSuffixes: const [".douyucdn.cn", ".douyucdn2.cn"],
      upgradeHttp: true,
      allowHls: false,
      requireFlv: true,
    );
    if (uri == null) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "Unsupported Douyu stream");
    }
    final expiresAt = _douyuExpiry(uri, started);
    if (isExpired(expiresAt)) {
      throw PlaybackException(PlaybackErrorType.expired, "Douyu stream expired");
    }
    return uri;
  }

  String? _splitFlv(Map body) {
    final base = body["rtmp_url"]?.toString() ?? "";
    final path = body["rtmp_live"]?.toString() ?? "";
    if (base.isEmpty ||
        path.isEmpty ||
        base.contains("?") ||
        base.contains("#") ||
        path.startsWith("/") ||
        path.contains("://")) {
      return null;
    }
    final trimmed = base.endsWith("/")
        ? base.substring(0, base.length - 1)
        : base;
    return "$trimmed/${_decodeSeparators(path)}";
  }

  String _decodeSeparators(String input) {
    final parts = input.split("&");
    if (parts.isEmpty) {
      return input;
    }
    final output = <String>[parts.first];
    for (final part in parts.skip(1)) {
      var value = part;
      for (final prefix in const ["amp;", "#38;", "#x26;", "#X26;"]) {
        if (value.startsWith(prefix)) {
          value = value.substring(prefix.length);
          break;
        }
      }
      output.add("&$value");
    }
    return output.join();
  }

  int? _douyuExpiry(Uri uri, int? issuedAt) {
    int? result;
    uri.queryParametersAll.forEach((key, values) {
      for (final value in values) {
        int? parsed;
        if (const ["expires", "expire", "deadline", "expire_time"]
            .contains(key)) {
          parsed = int.tryParse(value);
          if (parsed != null && key == "expire" && issuedAt != null) {
            if (parsed == 0) {
              continue;
            }
            if (parsed >= 1 && parsed <= 86400) {
              parsed = issuedAt + parsed;
            }
          }
        } else if (const ["wsTime", "txTime"].contains(key)) {
          parsed = int.tryParse(value, radix: 16);
        }
        if (parsed != null && (result == null || parsed < result!)) {
          result = parsed;
        }
      }
    });
    return result;
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/weblist/apinc/allpage/6/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (item["type"] != 1) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: item['rn'].toString(),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    var hasMore = page < result['data']['pgcnt'];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    Map roomInfo = await _getRoomInfo(roomId);

    Map h5RoomInfo = await HttpClient.instance.getJson(
      "https://www.douyu.com/swf_api/h5room/$roomId",
      queryParameters: {},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
      },
    );
    String? showTime = h5RoomInfo["data"]?["show_time"]?.toString();

    if (showTime != null && showTime.isNotEmpty) {
      try {
        int startTimeStamp = int.parse(showTime);
        int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        int durationInSeconds = currentTimeStamp - startTimeStamp;

        int hours = durationInSeconds ~/ 3600;
        int minutes = (durationInSeconds % 3600) ~/ 60;
        int seconds = durationInSeconds % 60;

        String formattedDuration =
            '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
        print('斗鱼直播间 $roomId 开播时长: $formattedDuration');
      } catch (e) {
        print('计算开播时长出错: $e');
      }
    }

    return LiveRoomDetail(
      cover: roomInfo["room_pic"].toString(),
      online: int.tryParse(roomInfo["room_biz_all"]["hot"].toString()) ?? 0,
      roomId: roomInfo["room_id"].toString(),
      title: roomInfo["room_name"].toString(),
      userName: roomInfo["owner_name"].toString(),
      userAvatar: roomInfo["owner_avatar"].toString(),
      introduction: roomInfo["show_details"].toString(),
      notice: "",
      status: roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1,
      danmakuData: roomInfo["room_id"].toString(),
      data: null,
      url: "https://www.douyu.com/$roomId",
      isRecord: roomInfo["videoLoop"] == 1,
      showTime: showTime,
    );
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    var did = generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchShow",
      queryParameters: {"kw": keyword, "page": page, "pageSize": 20},
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did',
      },
    );
    if (result['error'] != 0) {
      throw Exception(result['msg']);
    }
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["relateShow"]) {
      var roomItem = LiveRoomItem(
        roomId: item["rid"].toString(),
        title: item["roomName"].toString(),
        cover: item["roomSrc"].toString(),
        userName: item["nickName"].toString(),
        online: parseHotNum(item["hot"].toString()),
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["relateShow"].isNotEmpty;
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  Future<Map> _getRoomInfo(String roomId) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/betard/$roomId",
      queryParameters: {},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
      },
    );
    Map roomInfo;
    if (result is String) {
      roomInfo = json.decode(result)["room"];
    } else {
      roomInfo = result["room"];
    }
    return roomInfo;
  }

  //生成指定长度的16进制随机字符串
  String generateRandomString(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    var did = generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchUser",
      queryParameters: {
        "kw": keyword,
        "page": page,
        "pageSize": 20,
        "filterType": 1,
      },
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did',
      },
    );

    var items = <LiveAnchorItem>[];
    for (var item in result["data"]["relateUser"]) {
      var liveStatus =
          (int.tryParse(item["anchorInfo"]["isLive"].toString()) ?? 0) == 1;
      var roomType =
          (int.tryParse(item["anchorInfo"]["roomType"].toString()) ?? 0);
      var roomItem = LiveAnchorItem(
        roomId: item["anchorInfo"]["rid"].toString(),
        avatar: item["anchorInfo"]["avatar"].toString(),
        userName: item["anchorInfo"]["nickName"].toString(),
        liveStatus: liveStatus && roomType == 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["relateUser"].isNotEmpty;
    return LiveSearchAnchorResult(hasMore: hasMore, items: items);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var info = await getLiveStatusInfo(roomId: roomId);
    return info.isLive;
  }

  @override
  Future<LiveStatusInfo> getLiveStatusInfo({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    var isLive = roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1;
    var showTime = roomInfo["show_time"]?.toString();
    return LiveStatusInfo(
      isLive: isLive,
      startTime: isLive && _isPositiveTimestamp(showTime) ? showTime : null,
    );
  }

  bool _isPositiveTimestamp(String? value) {
    if (value == null || value.isEmpty) {
      return false;
    }
    var timestamp = int.tryParse(value);
    return timestamp != null && timestamp > 0;
  }

  int parseHotNum(String hn) {
    try {
      var num = double.parse(hn.replaceAll("万", ""));
      if (hn.contains("万")) {
        num *= 10000;
      }
      return num.round();
    } catch (_) {
      return -999;
    }
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) {
    //尚不支持
    return Future.value([]);
  }
}

class _DouyuQuality {
  final String id;
  final String label;

  _DouyuQuality({required this.id, required this.label});
}

class _DouyuTrack {
  final String id;
  final String label;
  final List<LivePlaySource> sources;

  _DouyuTrack({
    required this.id,
    required this.label,
    required this.sources,
  });
}

class _DouyuRowCandidate {
  final Map row;
  final int rate;
  final int order;
  final bool secondary;
  final int sequence;

  _DouyuRowCandidate({
    required this.row,
    required this.rate,
    required this.order,
    required this.secondary,
    required this.sequence,
  });
}

class _DouyuRawCandidate {
  final String raw;
  final bool? requiredHls;

  _DouyuRawCandidate(this.raw, this.requiredHls);
}

class _DouyuDirectCandidate {
  final bool playlist;
  final int rate;
  final Uri uri;
  final int? codecRank;

  _DouyuDirectCandidate({
    required this.playlist,
    required this.rate,
    required this.uri,
    required this.codecRank,
  });
}

class _DouyuCodecResult {
  final bool valid;
  final int? rank;

  _DouyuCodecResult({required this.valid, this.rank});
}
