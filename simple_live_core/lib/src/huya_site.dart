import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/playback_utils.dart';

class HuyaSite implements LiveSite {
  final String kUserAgent =
      "Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/90.0.4430.91 Mobile Safari/537.36 Edg/117.0.0.0";

  static const String HYSDK_UA =
      "HYSDK(Windows, 30000002)_APP(pc_exe&7060000&official)_SDK(trans&2.32.3.5646)";
  static const String _desktopUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
  static const String _webUrl = "https://www.huya.com/";

  @override
  String id = "huya";

  @override
  String name = "虎牙直播";

  String cookie = "";

  @override
  LiveDanmaku getDanmaku() => HuyaDanmaku();

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [
      LiveCategory(id: "1", name: "网游", children: []),
      LiveCategory(id: "2", name: "单机", children: []),
      LiveCategory(id: "8", name: "娱乐", children: []),
      LiveCategory(id: "3", name: "手游", children: []),
    ];

    for (var item in categories) {
      var items = await getSubCategores(item.id);
      item.children.addAll(items);
    }
    return categories;
  }

  Future<List<LiveSubCategory>> getSubCategores(String id) async {
    var result = await HttpClient.instance.getJson(
      "https://live.cdn.huya.com/liveconfig/game/bussLive",
      queryParameters: {
        "bussType": id,
      },
    );

    List<LiveSubCategory> subs = [];
    for (var item in result["data"]) {
      var gid = "";

      if (item["gid"] is Map) {
        gid = item["gid"]["value"].toString().split(",").first;
      } else if (item["gid"] is double) {
        gid = item["gid"].toInt().toString();
      } else if (item["gid"] is int) {
        gid = item["gid"].toString();
      } else {
        gid = item["gid"].toString();
      }

      var subCategory = LiveSubCategory(
        id: gid,
        name: item["gameFullName"].toString(),
        parentId: id,
        pic: "https://huyaimg.msstatic.com/cdnimage/game/$gid-MS.jpg",
      );
      subs.add(subCategory);
    }

    return subs;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(LiveSubCategory category,
      {int page = 1}) async {
    var resultText = await HttpClient.instance.getJson(
      "https://www.huya.com/cache.php",
      queryParameters: {
        "m": "LiveList",
        "do": "getLiveListByPage",
        "tagAll": 0,
        "gameId": category.id,
        "page": page
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["datas"]) {
      var cover = item["screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }
      var title = item["introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["profileRoom"].toString(),
        title: title,
        cover: cover,
        userName: item["nick"].toString(),
        online: int.tryParse(item["totalCount"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["page"] < result["data"]["totalPage"];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites(
      {required LiveRoomDetail detail, CancelToken? cancel}) async {
    checkPlaybackCancel(cancel);
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final data = await _fetchHuyaPlaybackData(detail.roomId, cancel);
    _checkHuyaPlayable(data);
    final stream = data.stream;
    if (stream == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing Huya stream");
    }
    final qualities = _parseHuyaQualities(stream);
    return qualities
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
    final rate = numberValue(quality.data);
    if (rate == null || rate > 2147483647) {
      throw PlaybackException(
          PlaybackErrorType.invalidInput, "Invalid Huya quality");
    }
    final data = await _fetchHuyaPlaybackData(detail.roomId, cancel);
    _checkHuyaPlayable(data);
    final stream = data.stream;
    if (stream == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing Huya stream");
    }
    final menu = _parseHuyaQualities(stream);
    final ratio = rate.toString();
    if (!menu.any((item) => item.id == ratio)) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "Huya quality is not available");
    }
    final streamData = arrayValue(stream["data"]);
    final firstStream =
        streamData == null || streamData.isEmpty ? null : mapValue(streamData[0]);
    final rawLines = firstStream == null
        ? null
        : arrayValue(firstStream["gameStreamInfoList"]);
    if (rawLines == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing Huya lines");
    }
    final indexed = <_HuyaLineEntry>[];
    for (var i = 0; i < rawLines.length && i < 16; i++) {
      final line = mapValue(rawLines[i]);
      if (line != null) {
        indexed.add(_HuyaLineEntry(line: line, order: i));
      }
    }
    indexed.sort((a, b) {
      final aPriority = _huyaCdnPriority(a.line["sCdnType"]?.toString());
      final bPriority = _huyaCdnPriority(b.line["sCdnType"]?.toString());
      if (aPriority != bPriority) {
        return aPriority.compareTo(bPriority);
      }
      return a.order.compareTo(b.order);
    });
    final urls = <String>[];
    final sources = <LivePlaySource>[];
    final seen = <String>{};
    for (final entry in indexed) {
      checkPlaybackCancel(cancel);
      final url = _buildHuyaUrl(entry.line, ratio);
      if (url != null && seen.add(url)) {
        final uri = Uri.tryParse(url);
        if (uri == null) {
          continue;
        }
        final expiresAt = queryExpiry(
          uri,
          numericKeys: const {},
          hexKeys: const {"wsTime"},
        );
        final index = sources.length + 1;
        urls.add(url);
        sources.add(LivePlaySource(
          url: url,
          headers: {
            "user-agent": HYSDK_UA,
            "referer": _webUrl,
          },
          protocol: "http-flv",
          qualityId: ratio,
          lineId: index.toString(),
          expiresAt: expiresAt,
          videoCodec: "avc",
          label: "Line $index",
        ));
      }
    }
    if (urls.isEmpty) {
      throw PlaybackException(
        PlaybackErrorType.unsupported,
        "No available Huya playback urls",
      );
    }
    return LivePlayUrl(
      urls: urls,
      headers: {
        "user-agent": HYSDK_UA,
        "referer": _webUrl,
      },
      sources: sources,
    );
  }

  void _checkHuyaPlayable(_HuyaPlaybackData data) {
    if (_huyaForbidden(data.status)) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    if (!_huyaIsLive(data.status)) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
  }

  int _huyaCdnPriority(String? type) {
    if (type == "HS") {
      return 0;
    }
    if (type == "TX") {
      return 1;
    }
    if (type == "AL") {
      return 3;
    }
    return 2;
  }

  List<_HuyaQuality> _parseHuyaQualities(Map stream) {
    final result = <_HuyaQuality>[];
    final entries = arrayValue(stream["vMultiStreamInfo"]) ?? const [];
    for (final item in entries.take(32)) {
      final entry = mapValue(item);
      if (entry == null) {
        continue;
      }
      if (numberValue(entry["iCodecType"]) != 0) {
        continue;
      }
      final label = textValue(entry["sDisplayName"], limit: 32);
      if (label.isEmpty || label.toUpperCase().contains("HDR")) {
        continue;
      }
      final rate = numberValue(entry["iBitRate"]);
      if (rate == null || rate > 2147483647) {
        continue;
      }
      final id = rate.toString();
      if (!result.any((quality) => quality.id == id)) {
        result.add(_HuyaQuality(id: id, label: label));
      }
    }
    if (result.isEmpty) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "No available Huya qualities");
    }
    return result;
  }

  String? _buildHuyaUrl(Map line, String ratio) {
    final baseRaw = line["sFlvUrl"]?.toString() ?? "";
    final base = Uri.tryParse(baseRaw);
    if (base == null ||
        (base.scheme != "http" && base.scheme != "https") ||
        !base.host.endsWith(".huya.com") ||
        base.hasPort ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        line["sFlvUrlSuffix"]?.toString() != "flv") {
      return null;
    }
    final httpsBase = base.replace(scheme: "https");
    final name = line["sStreamName"]?.toString() ?? "";
    if (name.isEmpty ||
        name.length > 512 ||
        !RegExp(r"^[A-Za-z0-9._-]+$").hasMatch(name)) {
      return null;
    }
    var query = line["sFlvAntiCode"]?.toString() ?? "";
    if (query.isEmpty ||
        query.length > 6144 ||
        query.contains(RegExp(r"[\x00-\x1f\x7f]"))) {
      return null;
    }
    query = query.replaceAll("&amp;", "&");
    if (query.contains("#") || query.contains("?") || query.contains("&amp;")) {
      return null;
    }

    var fields = <String, String>{};
    try {
      fields = _parseHuyaQuery(query);
    } catch (_) {
      return null;
    }
    final wsSecret = fields["wsSecret"] ?? "";
    final wsTime = fields["wsTime"] ?? "";
    final expiry = int.tryParse(wsTime, radix: 16);
    if (wsSecret.isEmpty || expiry == null) {
      return null;
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (expiry <= now) {
      return null;
    }
    if (fields.containsKey("ratio")) {
      return null;
    }

    var finalQuery = query;
    if (fields.containsKey("fm") && !fields.containsKey("seqid")) {
      const allowed = {"wsSecret", "wsTime", "fm", "ctype", "fs", "t"};
      if (fields.keys.any((key) => !allowed.contains(key))) {
        return null;
      }
      if (fields.containsKey("t") && fields["t"] != "0") {
        return null;
      }
      final ctype = fields["ctype"] ?? "";
      final fs = fields["fs"] ?? "";
      final fm = fields["fm"] ?? "";
      final channel = numberValue(line["lChannelId"]);
      if (ctype.isEmpty ||
          fs.isEmpty ||
          fm.isEmpty ||
          channel == null ||
          channel == 0) {
        return null;
      }
      String prefix;
      try {
        final decoded = base64.decode(fm.replaceAll(" ", "+"));
        final decodedText = utf8.decode(decoded);
        const suffix = r"_$0_$1_$2_$3";
        if (!decodedText.endsWith(suffix)) {
          return null;
        }
        prefix = decodedText.substring(0, decodedText.length - suffix.length);
      } catch (_) {
        return null;
      }
      if (prefix.isEmpty ||
          prefix.length > 128 ||
          prefix.codeUnits.any((c) => c < 32 || c > 126)) {
        return null;
      }
      final nowMillis = DateTime.now().millisecondsSinceEpoch;
      final seq = nowMillis + channel;
      final low = channel & 0xFFFFFFFF;
      final high = channel - low;
      final rotatedLow = ((low << 8) & 0xFFFFFFFF) | (low >> 24);
      final rotated = high | rotatedLow;
      final tag = md5Hex("$seq|$ctype|0");
      final value = md5Hex("${prefix}_${rotated}_${name}_${tag}_$wsTime");
      final pairs = <MapEntry<String, String>>[
        MapEntry("wsSecret", value),
        MapEntry("wsTime", wsTime),
        MapEntry("seqid", seq.toString()),
        MapEntry("ctype", ctype),
        MapEntry("ver", "1"),
        MapEntry("fs", fs),
        MapEntry("fm", fm.replaceAll(" ", "+")),
        MapEntry("t", "0"),
        MapEntry("u", rotated.toString()),
        MapEntry("codec", "264"),
      ];
      if (ratio != "0") {
        pairs.add(MapEntry("ratio", ratio));
      }
      finalQuery = encodeQueryPairs(pairs);
    } else if (ratio != "0") {
      finalQuery = "$query&ratio=$ratio";
    }

    final baseText = httpsBase.toString().replaceAll(RegExp(r"/$"), "");
    final url = "$baseText/$name.flv?$finalQuery";
    final uri = parseMediaUri(
      url,
      hostSuffixes: const [".huya.com"],
      requireFlv: true,
      allowHls: false,
    );
    if (uri == null) {
      return null;
    }
    final finalExpiry = queryExpiry(
      uri,
      numericKeys: const {},
      hexKeys: const {"wsTime"},
    );
    if (isExpired(finalExpiry)) {
      return null;
    }
    return uri.toString();
  }

  Map<String, String> _parseHuyaQuery(String query) {
    final result = <String, String>{};
    final parts = query.split("&");
    if (parts.length > 33) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Too many query fields");
    }
    for (final part in parts) {
      if (part.isEmpty) {
        continue;
      }
      final index = part.indexOf("=");
      final rawKey = index == -1 ? part : part.substring(0, index);
      final rawValue = index == -1 ? "" : part.substring(index + 1);
      final key = Uri.decodeComponent(rawKey);
      final value = Uri.decodeComponent(rawValue);
      if (key.isEmpty || result.containsKey(key)) {
        throw Exception("Duplicate query key");
      }
      result[key] = value;
    }
    return result;
  }

  Future<String> _getDesktopPage(String roomId, CancelToken? cancel) async {
    checkPlaybackCancel(cancel);
    final headers = <String, String>{
      "user-agent": _desktopUserAgent,
      "referer": _webUrl,
    };
    if (cookie.isNotEmpty) {
      headers["cookie"] = cookie;
    }
    try {
      return await HttpClient.instance.getText(
        "$_webUrl$roomId",
        header: headers,
        cancel: cancel,
        timeout: const Duration(seconds: 8),
      );
    } catch (e) {
      throw playbackErrorFromDio(e);
    }
  }

  Future<_HuyaPlaybackData> _fetchHuyaPlaybackData(
      String roomId, CancelToken? cancel) async {
    final doc = await _getDesktopPage(roomId, cancel);
    return _parseHuyaPlaybackData(doc, roomId);
  }

  _HuyaPlaybackData _parseHuyaPlaybackData(String doc, String roomId) {
    final status = _extractObject(doc, "var TT_ROOM_DATA");
    final profile = _extractObject(doc, "var TT_PROFILE_INFO");
    if (status == null || profile == null) {
      throw Exception("Invalid Huya room page");
    }
    final id = numberValue(profile["profileRoom"]);
    final expected = numberValue(roomId);
    if (id != null && expected != null && id != expected) {
      throw Exception("Huya room id mismatch");
    }
    Map? stream;
    try {
      stream = _extractHuyaStream(doc);
    } catch (_) {
      stream = null;
    }
    if (stream != null) {
      final data = arrayValue(stream["data"]);
      final firstData = data == null || data.isEmpty ? null : mapValue(data[0]);
      final liveInfo = firstData == null ? null : mapValue(firstData["gameLiveInfo"]);
      final streamRoomId = liveInfo == null ? null : numberValue(liveInfo["profileRoom"]);
      if (streamRoomId == null || (id != null && streamRoomId != id)) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Huya stream room mismatch");
      }
    }
    final statusData = arrayValue(stream?["data"]);
    final firstStatus = statusData == null || statusData.isEmpty
        ? null
        : mapValue(statusData[0]);
    final streamInfo = firstStatus == null
        ? null
        : arrayValue(firstStatus["gameStreamInfoList"]);
    final firstInfo = streamInfo == null || streamInfo.isEmpty
        ? null
        : mapValue(streamInfo[0]);
    var channelId =
        firstInfo == null ? 0 : (numberValue(firstInfo["lChannelId"]) ?? 0);
    var subChannelId =
        firstInfo == null ? 0 : (numberValue(firstInfo["lSubChannelId"]) ?? 0);
    if (channelId == 0) {
      final match =
          RegExp(r'lChannelId"\s*:\s*([0-9]+)').firstMatch(doc);
      channelId = int.tryParse(match?.group(1) ?? "") ?? 0;
    }
    if (subChannelId == 0) {
      final match =
          RegExp(r'lSubChannelId"\s*:\s*([0-9]+)').firstMatch(doc);
      subChannelId = int.tryParse(match?.group(1) ?? "") ?? 0;
    }
    return _HuyaPlaybackData(
      roomId: id?.toString() ?? roomId,
      status: status,
      profile: profile,
      stream: stream,
      yyid: numberValue(profile["yyid"]) ?? 0,
      channelId: channelId,
      subChannelId: subChannelId,
    );
  }



  bool _huyaForbidden(Map status) {
    for (final key in const ["isPayRoom", "isSecret", "isRedirectHuya"]) {
      if (flagValue(status[key])) {
        return true;
      }
    }
    return false;
  }

  bool _huyaIsLive(Map status) {
    final replay = status["isReplay"];
    if (replay == true || numberValue(replay) == 1) {
      return false;
    }
    final on = status["isOn"];
    if (on is bool) {
      return on;
    }
    final value = numberValue(on);
    if (value != null) {
      return value == 1;
    }
    return false;
  }

  Map? _extractHuyaStream(String doc) {
    final configIndex = doc.indexOf("var hyPlayerConfig");
    if (configIndex == -1) {
      return null;
    }
    final marker = RegExp(r'''["']?stream["']?\s*:''');
    final match = marker.firstMatch(doc.substring(configIndex));
    if (match == null) {
      return null;
    }
    final startOffset = configIndex + match.end;
    final object = _extractObjectAt(doc, startOffset);
    if (object == null) {
      return null;
    }
    final data = arrayValue(object["data"]);
    final firstData = data == null || data.isEmpty ? null : mapValue(data[0]);
    final liveInfo =
        firstData == null ? null : mapValue(firstData["gameLiveInfo"]);
    if (liveInfo == null || liveInfo["profileRoom"] == null) {
      return null;
    }
    return object;
  }

  Map? _extractObject(String doc, String marker) {
    final index = doc.indexOf(marker);
    if (index == -1) {
      return null;
    }
    final start = doc.indexOf("{", index + marker.length);
    if (start == -1) {
      return null;
    }
    return _extractObjectAt(doc, start);
  }

  Map? _extractObjectAt(String doc, int start) {
    var foundStart = start;
    while (foundStart < doc.length && doc[foundStart] != "{") {
      if (doc[foundStart].trim().isNotEmpty) {
        return null;
      }
      foundStart++;
    }
    if (foundStart >= doc.length) {
      return null;
    }
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = foundStart; i < doc.length; i++) {
      final ch = doc.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C) {
          escaped = true;
        } else if (ch == 0x22) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22) {
        inString = true;
      } else if (ch == 0x7B) {
        depth++;
      } else if (ch == 0x7D) {
        depth--;
        if (depth == 0) {
          final decoded = json.decode(doc.substring(foundStart, i + 1));
          return decoded is Map ? decoded : null;
        }
      }
    }
    return null;
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var resultText = await HttpClient.instance.getJson(
      "https://www.huya.com/cache.php",
      queryParameters: {
        "m": "LiveList",
        "do": "getLiveListByPage",
        "tagAll": 0,
        "page": page
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["datas"]) {
      var cover = item["screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }
      var title = item["introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["profileRoom"].toString(),
        title: title,
        cover: cover,
        userName: item["nick"].toString(),
        online: int.tryParse(item["totalCount"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["data"]["page"] < result["data"]["totalPage"];
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    final id = roomId.trim();
    final doc = await _getDesktopPage(id, null);
    final data = _parseHuyaPlaybackData(doc, id);
    final status = data.status;
    final profile = data.profile;
    var title = textValue(status["introduction"], limit: 256);
    if (title.isEmpty) {
      title = "Huya room $id";
    }
    return LiveRoomDetail(
      cover: textValue(status["screenshot"], limit: 2048),
      online: numberValue(status["totalCount"]) ?? 0,
      roomId: data.roomId,
      title: title,
      userName: textValue(profile["nick"], limit: 64),
      userAvatar: textValue(profile["avatar"], limit: 2048),
      introduction: textValue(status["introduction"], limit: 1024),
      notice: "",
      status: _huyaIsLive(status),
      data: data,
      danmakuData: HuyaDanmakuArgs(
        ayyuid: data.yyid,
        topSid: data.channelId,
        subSid: data.subChannelId,
      ),
      url: "https://www.huya.com/$id",
    );
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(String keyword,
      {int page = 1}) async {
    var resultText = await HttpClient.instance.getJson(
      "https://search.cdn.huya.com/",
      queryParameters: {
        "m": "Search",
        "do": "getSearchContent",
        "q": keyword,
        "uid": 0,
        "v": 4,
        "typ": -5,
        "livestate": 0,
        "rows": 20,
        "start": (page - 1) * 20,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveRoomItem>[];
    for (var item in result["response"]["3"]["docs"]) {
      var cover = item["game_screenshot"].toString();
      if (!cover.contains("?")) {
        cover += "?x-oss-process=style/w338_h190&";
      }

      var title = item["game_introduction"]?.toString() ?? "";
      if (title.isEmpty) {
        title = item["game_roomName"]?.toString() ?? "";
      }

      var roomItem = LiveRoomItem(
        roomId: item["room_id"].toString(),
        title: title,
        cover: cover,
        userName: item["game_nick"].toString(),
        online: int.tryParse(item["game_total_count"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    var hasMore = result["response"]["3"]["numFound"] > (page * 20);
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(String keyword,
      {int page = 1}) async {
    var resultText = await HttpClient.instance.getJson(
      "https://search.cdn.huya.com/",
      queryParameters: {
        "m": "Search",
        "do": "getSearchContent",
        "q": keyword,
        "uid": 0,
        "v": 1,
        "typ": -5,
        "livestate": 0,
        "rows": 20,
        "start": (page - 1) * 20,
      },
    );
    var result = json.decode(resultText);
    var items = <LiveAnchorItem>[];
    for (var item in result["response"]["1"]["docs"]) {
      var anchorItem = LiveAnchorItem(
        roomId: item["room_id"].toString(),
        avatar: item["game_avatarUrl180"].toString(),
        userName: item["game_nick"].toString(),
        liveStatus: item["gameLiveOn"],
      );
      items.add(anchorItem);
    }
    var hasMore = result["response"]["1"]["numFound"] > (page * 20);
    return LiveSearchAnchorResult(hasMore: hasMore, items: items);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var info = await getLiveStatusInfo(roomId: roomId);
    return info.isLive;
  }

  @override
  Future<LiveStatusInfo> getLiveStatusInfo({required String roomId}) async {
    try {
      var result = await HttpClient.instance.getJson(
        "https://mp.huya.com/cache.php",
        queryParameters: {
          "m": "Live",
          "do": "profileRoom",
          "pid": roomId,
          "roomid": roomId,
        },
        header: {
          "user-agent": kUserAgent,
        },
        timeout: const Duration(seconds: 5),
      );
      var body = result is String ? json.decode(result) : result;
      if (body is! Map || body["status"] != 200) {
        throw Exception("虎牙状态接口返回异常");
      }
      var data = body["data"];
      if (data is! Map) {
        // 接口返回空数据说明房间不存在, 按未开播处理.
        return LiveStatusInfo(isLive: false);
      }
      var isLive = _parseHuyaLiveStatus(
        data["liveStatus"] ?? data["realLiveStatus"],
      );
      if (isLive == null) {
        throw Exception("虎牙状态字段缺失");
      }
      var startTime = data["startTime"]?.toString();
      return LiveStatusInfo(
        isLive: isLive,
        startTime: isLive && _isPositiveTimestamp(startTime) ? startTime : null,
      );
    } catch (e) {
      final data = await _fetchHuyaPlaybackData(roomId, null);
      return LiveStatusInfo(
        isLive: _huyaIsLive(data.status),
      );
    }
  }

  bool? _parseHuyaLiveStatus(dynamic value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value == 1 || value == 2;
    }
    if (value is String) {
      var text = value.trim().toUpperCase();
      if (text == "ON") {
        return true;
      }
      if (text == "OFF") {
        return false;
      }
    }
    return null;
  }

  bool _isPositiveTimestamp(String? value) {
    if (value == null || value.isEmpty) {
      return false;
    }
    var timestamp = int.tryParse(value);
    return timestamp != null && timestamp > 0;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage(
      {required String roomId}) {
    //尚不支持
    return Future.value([]);
  }
}

class _HuyaPlaybackData {
  final String roomId;
  final Map status;
  final Map profile;
  final Map? stream;
  final int yyid;
  final int channelId;
  final int subChannelId;

  _HuyaPlaybackData({
    required this.roomId,
    required this.status,
    required this.profile,
    required this.stream,
    required this.yyid,
    required this.channelId,
    required this.subChannelId,
  });
}

class _HuyaQuality {
  final String id;
  final String label;

  _HuyaQuality({required this.id, required this.label});
}

class _HuyaLineEntry {
  final Map line;
  final int order;

  _HuyaLineEntry({required this.line, required this.order});
}
