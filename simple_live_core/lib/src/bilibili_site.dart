import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/playback_error.dart';
import 'package:simple_live_core/src/common/playback_utils.dart';
import 'package:simple_live_core/src/danmaku/bilibili_danmaku.dart';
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

class BiliBiliSite implements LiveSite {
  @override
  String id = "bilibili";

  @override
  String name = "哔哩哔哩直播";

  String cookie = "";
  int userId = 0;

  @override
  LiveDanmaku getDanmaku() => BiliBiliDanmaku();

  static const String kDefaultUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0";
  static const String kDefaultReferer = "https://live.bilibili.com/";

  String buvid3 = "";
  String buvid4 = "";
  String accessId = "";
  Future<Map>? _buvidRequest;
  Future<Map<String, String>> getHeader() async {
    if (buvid3.isEmpty) {
      var buvidInfo = await getBuvid();
      buvid3 = buvidInfo["b_3"] ?? "";
      buvid4 = buvidInfo["b_4"] ?? "";
    }
    return cookie.isEmpty
        ? {
            "user-agent": kDefaultUserAgent,
            "referer": kDefaultReferer,
            "cookie": 'buvid3=$buvid3;buvid4=$buvid4;',
          }
        : {
            "cookie": cookie.contains("buvid3")
                ? cookie
                : "$cookie;buvid3=$buvid3;buvid4=$buvid4;",
            "user-agent": kDefaultUserAgent,
            "referer": kDefaultReferer,
          };
  }

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getJson(
      "https://api.live.bilibili.com/room/v1/Area/getList",
      queryParameters: {
        "need_entrance": 1,
        "parent_id": 0,
      },
      header: await getHeader(),
    );
    for (var item in result["data"]) {
      List<LiveSubCategory> subs = [];
      for (var subItem in item["list"]) {
        var subCategory = LiveSubCategory(
          id: subItem["id"].toString(),
          name: asT<String?>(subItem["name"]) ?? "",
          parentId: asT<String?>(subItem["parent_id"]) ?? "",
          pic: "${asT<String?>(subItem["pic"]) ?? ""}@100w.png",
        );
        subs.add(subCategory);
      }
      var category = LiveCategory(
        children: subs,
        id: item["id"].toString(),
        name: asT<String?>(item["name"]) ?? "",
      );
      categories.add(category);
    }
    return categories;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(LiveSubCategory category,
      {int page = 1}) async {
    const baseUrl =
        "https://api.live.bilibili.com/xlive/web-interface/v1/second/getList";

    var url =
        "$baseUrl?platform=web&parent_area_id=${category.parentId}&area_id=${category.id}&sort_type=&page=$page&w_webid=${await getAccessId()}";

    var queryParams = await getWbiSign(url);

    var result = await HttpClient.instance.getJson(
      baseUrl,
      queryParameters: queryParams,
      header: await getHeader(),
    );

    var hasMore = result["data"]["has_more"] == 1;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["list"]) {
      var roomItem = LiveRoomItem(
        roomId: item["roomid"].toString(),
        title: item["title"].toString(),
        cover: "${item["cover"]}@400w.jpg",
        userName: item["uname"].toString(),
        online: int.tryParse(item["online"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites(
      {required LiveRoomDetail detail, CancelToken? cancel}) async {
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    checkPlaybackCancel(cancel);
    final result = await _getPlayInfo(detail.roomId, "10000", cancel);
    final selection = _selectPlayback(result, null);
    return selection.qualities;
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
    CancelToken? cancel,
  }) async {
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final qn = numberValue(quality.data);
    if (qn == null || qn == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid quality");
    }
    checkPlaybackCancel(cancel);
    final result = await _getPlayInfo(detail.roomId, qn.toString(), cancel);
    final selection = _selectPlayback(result, qn);
    if (selection.urls.isEmpty) {
      throw PlaybackException(
        PlaybackErrorType.unsupported,
        "Unable to read playback urls",
      );
    }
    return LivePlayUrl(
      urls: selection.urls,
      headers: {
        "referer": kDefaultReferer,
        "user-agent": kDefaultUserAgent,
      },
      sources: selection.sources,
    );
  }

  Future<Map<String, String>> _getPlayHeader() async {
    if (cookie.isNotEmpty) {
      return getHeader();
    }
    return {
      "user-agent": kDefaultUserAgent,
      "referer": kDefaultReferer,
    };
  }

  Future<Map> _getPlayInfo(
      String roomId, String qn, CancelToken? cancel) async {
    checkPlaybackCancel(cancel);
    final expectedRoomId = numberValue(roomId);
    if (expectedRoomId == null || expectedRoomId == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid room id");
    }
    Map? map;
    try {
      final result = await HttpClient.instance.getJson(
        "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo",
        queryParameters: {
          "room_id": roomId,
          "protocol": "0,1",
          "format": "0,1,2",
          "codec": "0,1",
          "platform": "web",
          "qn": qn,
        },
        header: await _getPlayHeader(),
        cancel: cancel,
        timeout: const Duration(seconds: 8),
      );
      map = result is Map
          ? result
          : result is String
              ? json.decode(result)
              : null;
    } catch (e) {
      throw playbackErrorFromDio(e);
    }
    if (map == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Invalid play info response");
    }
    final code = numberValue(map["code"]);
    if (code != null && code != 0) {
      if (code == 404 || code == 1 || code == 60004) {
        throw PlaybackException(PlaybackErrorType.notFound, "Room not found");
      }
      if (const [-101, -102, -104, -111, -352, -403, -412, -5090]
          .contains(code)) {
        throw PlaybackException(PlaybackErrorType.forbidden, "Forbidden");
      }
      if (code == -509 || code == -429) {
        throw PlaybackException(PlaybackErrorType.rateLimited, "Rate limited");
      }
      if (code == -400) {
        throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid request");
      }
      if (const [-500, -502, -503].contains(code)) {
        throw PlaybackException(PlaybackErrorType.network, "Server error");
      }
      throw PlaybackException(PlaybackErrorType.malformed, "Request failed");
    }
    final data = mapValue(map["data"]);
    if (data == null) {
      throw PlaybackException(PlaybackErrorType.malformed, "Missing play info");
    }
    final returnedRoomId = numberValue(data["room_id"]);
    if (returnedRoomId == null || returnedRoomId != expectedRoomId) {
      throw PlaybackException(PlaybackErrorType.malformed, "Room id mismatch");
    }
    return map;
  }

  _BiliSelection _selectPlayback(Map response, int? requestedQn) {
    final data = mapValue(response["data"]);
    if (data == null) {
      throw PlaybackException(PlaybackErrorType.malformed, "Missing play info");
    }
    if (lockedKeys(data, const [
      "is_hidden",
      "is_locked",
    ])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    if (flagValue(data["encrypted"]) && !flagValue(data["pwd_verified"])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Room is restricted");
    }
    final liveStatus = numberValue(data["live_status"]);
    if (liveStatus == null || liveStatus != 1) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final playInfo = mapValue(data["playurl_info"]);
    if (playInfo == null) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Play info unavailable");
    }
    final playurl = mapValue(playInfo["playurl"]);
    if (playurl == null) {
      throw PlaybackException(PlaybackErrorType.malformed, "Invalid play info");
    }
    final descriptions = <int, String>{};
    for (final item in arrayValue(playurl["g_qn_desc"]) ?? const []) {
      final entry = mapValue(item);
      if (entry == null) {
        continue;
      }
      final qn = numberValue(entry["qn"]);
      if (qn != null) {
        descriptions[qn] = textValue(entry["desc"], limit: 24);
      }
    }

    final candidates = <_BiliCandidate>[];
    final streams = arrayValue(playurl["stream"]) ?? const [];
    for (final streamItem in streams.take(16)) {
      final stream = mapValue(streamItem);
      if (stream == null) {
        continue;
      }
      final protocol = stream["protocol_name"];
      final bool hls;
      if (protocol == "http_stream") {
        hls = false;
      } else if (protocol == "http_hls") {
        hls = true;
      } else {
        continue;
      }
      final formats = arrayValue(stream["format"]) ?? const [];
      for (final formatItem in formats.take(16)) {
        final format = mapValue(formatItem);
        if (format == null) {
          continue;
        }
        final formatName = format["format_name"];
        if (!hls && formatName != "flv") {
          continue;
        }
        if (hls && formatName != "ts" && formatName != "fmp4") {
          continue;
        }
        final codecs = arrayValue(format["codec"]) ?? const [];
        for (final codecItem in codecs.take(16)) {
          final codec = mapValue(codecItem);
          if (codec == null) {
            continue;
          }
          final codecRank = videoCodecRank(codec["codec_name"]);
          if (codecRank == null) {
            continue;
          }
          if (flagValue(codec["drm"])) {
            continue;
          }
          if (codec["current_qn"] == null && codec["url_info"] == null) {
            continue;
          }
          final qn = numberValue(codec["current_qn"]);
          if (qn == null || qn == 0) {
            continue;
          }
          if (requestedQn != null && requestedQn != qn) {
            continue;
          }
          final basePath = codec["base_url"]?.toString() ?? "";
          if (basePath.isEmpty || !basePath.startsWith("/")) {
            continue;
          }
          final lines = arrayValue(codec["url_info"]) ?? const [];
          for (var i = 0; i < lines.length && i < 16; i++) {
            final line = mapValue(lines[i]);
            if (line == null) {
              continue;
            }
            if (candidates.length >= 256) {
              throw PlaybackException(
                PlaybackErrorType.malformed,
                "Too many playback candidates",
              );
            }
            candidates.add(_BiliCandidate(
              line: line,
              basePath: basePath,
              qn: qn,
              hls: hls,
              codecRank: codecRank,
              order: candidates.length,
              acceptQn: numberList(codec["accept_qn"]),
            ));
          }
        }
      }
    }
    candidates.sort((a, b) {
      final aHost = a.line["host"]?.toString() ?? "";
      final bHost = b.line["host"]?.toString() ?? "";
      final aMcdn = aHost.contains("mcdn");
      final bMcdn = bHost.contains("mcdn");
      if (aMcdn != bMcdn) {
        return aMcdn ? 1 : -1;
      }
      if (a.hls != b.hls) {
        return a.hls ? 1 : -1;
      }
      if (a.codecRank != b.codecRank) {
        return a.codecRank.compareTo(b.codecRank);
      }
      return a.order.compareTo(b.order);
    });

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final tiers = <int>{};
    int? selectedQn;
    final urls = <String>[];
    final sources = <LivePlaySource>[];
    final seen = <String>{};
    const mediaHeaders = {
      "referer": kDefaultReferer,
      "user-agent": kDefaultUserAgent,
    };
    for (final candidate in candidates) {
      final line = candidate.line;
      final host = line["host"]?.toString() ?? "";
      final extra = line["extra"]?.toString() ?? "";
      final raw = "$host${candidate.basePath}$extra";
      final uri = parseMediaUri(
        raw,
        hostSuffixes: const [".bilivideo.com", ".bilivideo.cn"],
        requireHls: candidate.hls,
        requireFlv: !candidate.hls,
      );
      if (uri == null) {
        continue;
      }
      int? expiresAt = queryExpiry(
        uri,
        numericKeys: const {"expires", "deadline"},
        hexKeys: const {},
      );
      final ttl = numberValue(line["stream_ttl"]);
      if (ttl != null && ttl != 0) {
        final ttlExpiry = now + ttl;
        if (expiresAt == null || ttlExpiry < expiresAt) {
          expiresAt = ttlExpiry;
        }
      }
      if (isExpired(expiresAt, now: now)) {
        continue;
      }
      tiers.add(candidate.qn);
      for (final lower in candidate.acceptQn) {
        if (lower > 0 && lower < candidate.qn) {
          tiers.add(lower);
        }
      }
      if ((selectedQn ??= candidate.qn) == candidate.qn &&
          urls.length < 16 &&
          seen.add(uri.toString())) {
        final lineId = candidate.hls
            ? "hls-${sources.length + 1}"
            : "${sources.length + 1}";
        urls.add(uri.toString());
        sources.add(LivePlaySource(
          url: uri.toString(),
          headers: Map<String, String>.from(mediaHeaders),
          protocol: candidate.hls ? "hls" : "http-flv",
          qualityId: candidate.qn.toString(),
          lineId: lineId,
          expiresAt: expiresAt,
          videoCodec: videoCodecName(candidate.codecRank),
          label: candidate.hls
              ? "HLS line ${sources.length + 1}"
              : "Line ${sources.length + 1}",
        ));
      }
    }
    if (selectedQn == null) {
      throw PlaybackException(
        PlaybackErrorType.unsupported,
        "No available playback urls",
      );
    }
    tiers.remove(selectedQn);
    final ids = <int>[selectedQn];
    final lower = tiers.toList()..sort((a, b) => b.compareTo(a));
    ids.addAll(lower.take(31));
    final qualities = ids
        .map((id) => LivePlayQuality(
              quality: descriptions[id] ?? "Quality $id",
              data: id,
            ))
        .toList();
    return _BiliSelection(
      qualities: qualities,
      urls: urls,
      sources: sources,
    );
  }

  List<int> numberList(dynamic value) {
    final list = arrayValue(value);
    if (list == null) {
      return const [];
    }
    return list.map(numberValue).whereType<int>().toList();
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    const baseUrl =
        "https://api.live.bilibili.com/xlive/web-interface/v1/second/getListByArea";
    var url = "$baseUrl?platform=web&sort=online&page_size=30&page=$page";

    var queryParams = await getWbiSign(url);

    var result = await HttpClient.instance.getJson(
      baseUrl,
      queryParameters: queryParams,
      header: await getHeader(),
    );

    var hasMore = (result["data"]["list"] as List).isNotEmpty;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["list"]) {
      var roomItem = LiveRoomItem(
        roomId: item["roomid"].toString(),
        title: item["title"].toString(),
        cover: "${item["cover"]}@400w.jpg",
        userName: item["uname"].toString(),
        online: int.tryParse(item["online"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    var roomInfo = await getRoomInfo(roomId: roomId);
    var realRoomId = roomInfo["room_info"]["room_id"].toString();

    const danmuInfoBaseUrl =
        "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo";
    var danmuInfoUrl = "$danmuInfoBaseUrl?id=$realRoomId";
    var queryParams = await getWbiSign(danmuInfoUrl);
    var roomDanmakuResult = await HttpClient.instance.getJson(
      danmuInfoBaseUrl,
      queryParameters: queryParams,
      header: await getHeader(),
    );
    List<String> serverHosts = (roomDanmakuResult["data"]["host_list"] as List)
        .map<String>((e) => e["host"].toString())
        .toList();

    //var buvid = await getBuvid();
    // 从 roomInfo 中提取 live_start_time
    String? liveStartTime =
        roomInfo["room_info"]?["live_start_time"]?.toString();

    // 计算开播时长并打印到控制台 (参考斗鱼的实现)
    if (liveStartTime != null &&
        liveStartTime.isNotEmpty &&
        liveStartTime != "0") {
      // 检查是否为0，0可能表示未开播或无此信息
      try {
        int startTimeStamp = int.parse(liveStartTime);
        int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        int durationInSeconds = currentTimeStamp - startTimeStamp;

        int hours = durationInSeconds ~/ 3600;
        int minutes = (durationInSeconds % 3600) ~/ 60;
        int seconds = durationInSeconds % 60;

        String formattedDuration =
            '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
        print('Bilibili直播间 $roomId 开播时长: $formattedDuration');
      } catch (e) {
        print('计算 Bilibili 开播时长出错: $e');
      }
    }

    return LiveRoomDetail(
      roomId: realRoomId,
      title: roomInfo["room_info"]["title"].toString(),
      cover: roomInfo["room_info"]["cover"].toString(),
      userName: roomInfo["anchor_info"]["base_info"]["uname"].toString(),
      userAvatar: "${roomInfo["anchor_info"]["base_info"]["face"]}@100w.jpg",
      online: asT<int?>(roomInfo["room_info"]["online"]) ?? 0,
      status: (asT<int?>(roomInfo["room_info"]["live_status"]) ?? 0) == 1,
      url: "https://live.bilibili.com/$roomId",
      introduction: roomInfo["room_info"]["description"].toString(),
      notice: "",
      danmakuData: BiliBiliDanmakuArgs(
        roomId: int.tryParse(realRoomId) ?? 0,
        uid: userId,
        token: roomDanmakuResult["data"]["token"].toString(),
        serverHost: serverHosts.isNotEmpty
            ? serverHosts.first
            : "broadcastlv.chat.bilibili.com",
        buvid: buvid3,
        cookie: cookie,
      ),
      showTime: liveStartTime, // 将 liveStartTime 赋值给 showTime 字段
    );
  }

  Future<Map<String, dynamic>> getRoomInfo({required String roomId}) async {
    var url =
        "https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom?room_id=$roomId";
    var queryParams = await getWbiSign(url);
    var result = await HttpClient.instance.getJson(
      "https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom",
      queryParameters: queryParams,
      header: await getHeader(),
    );
    print("【B站接口返回】roomId=$roomId, result=$result");
    return result["data"];
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(String keyword,
      {int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://api.bilibili.com/x/web-interface/search/type?context=&search_type=live&cover_type=user_cover",
      queryParameters: {
        "order": "",
        "keyword": keyword,
        "category_id": "",
        "__refresh__": "",
        "_extra": "",
        "highlight": 0,
        "single_column": 0,
        "page": page
      },
      header: await getHeader(),
    );

    var items = <LiveRoomItem>[];
    for (var item in result["data"]["result"]["live_room"] ?? []) {
      var title = item["title"].toString();
      //移除title中的<em></em>标签
      title = title.replaceAll(RegExp(r"<.*?em.*?>"), "");
      var roomItem = LiveRoomItem(
        roomId: item["roomid"].toString(),
        title: title,
        cover: "https:${item["cover"]}@400w.jpg",
        userName: item["uname"].toString(),
        online: int.tryParse(item["online"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveSearchRoomResult(hasMore: items.length >= 40, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(String keyword,
      {int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://api.bilibili.com/x/web-interface/search/type?context=&search_type=live_user&cover_type=user_cover",
      queryParameters: {
        "order": "",
        "keyword": keyword,
        "category_id": "",
        "__refresh__": "",
        "_extra": "",
        "highlight": 0,
        "single_column": 0,
        "page": page
      },
      header: await getHeader(),
    );

    var items = <LiveAnchorItem>[];
    for (var item in result["data"]["result"] ?? []) {
      var uname = item["uname"].toString();
      //移除title中的<em></em>标签
      uname = uname.replaceAll(RegExp(r"<.*?em.*?>"), "");
      var anchorItem = LiveAnchorItem(
        roomId: item["roomid"].toString(),
        avatar: "https:${item["uface"]}@400w.jpg",
        userName: uname,
        liveStatus: item["is_live"],
      );
      items.add(anchorItem);
    }
    return LiveSearchAnchorResult(hasMore: items.length >= 40, items: items);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var info = await getLiveStatusInfo(roomId: roomId);
    return info.isLive;
  }

  @override
  Future<LiveStatusInfo> getLiveStatusInfo({required String roomId}) async {
    var result = await HttpClient.instance.getJson(
      "https://api.live.bilibili.com/room/v1/Room/get_info",
      queryParameters: {
        "room_id": roomId,
      },
      header: await getHeader(),
    );
    var data = result["data"];
    var isLive = (asT<int?>(data["live_status"]) ?? 0) == 1;
    return LiveStatusInfo(
      isLive: isLive,
      startTime: isLive ? _parseLiveStartTime(data["live_time"]) : null,
      anchorUid: data["uid"]?.toString(),
    );
  }

  /// Query live status for multiple anchors in one request.
  /// Key of the result is the anchor uid.
  Future<Map<String, LiveStatusInfo>> getLiveStatusInfoByUids(
    List<String> uids,
  ) async {
    if (uids.isEmpty) {
      return {};
    }
    // The endpoint accepts at most 99 uids per request.
    var statusMap = <String, LiveStatusInfo>{};
    for (var start = 0; start < uids.length; start += 99) {
      var end = start + 99 > uids.length ? uids.length : start + 99;
      var chunk = uids.sublist(start, end);
      statusMap.addAll(await _getLiveStatusInfoByUidsChunk(chunk));
    }
    return statusMap;
  }

  Future<Map<String, LiveStatusInfo>> _getLiveStatusInfoByUidsChunk(
    List<String> uids,
  ) async {
    var result = await HttpClient.instance.getJson(
      "https://api.live.bilibili.com/room/v1/Room/get_status_info_by_uids",
      queryParameters: {
        "uids[]": uids,
      },
      header: await getHeader(),
    );
    var data = result["data"];
    Iterable items;
    if (data is List) {
      items = data;
    } else if (data is Map) {
      items = data.values;
    } else {
      return {};
    }
    var statusMap = <String, LiveStatusInfo>{};
    for (var item in items) {
      if (item is! Map) {
        continue;
      }
      var uid = item["uid"]?.toString();
      if (uid == null || uid.isEmpty) {
        continue;
      }
      var isLive = (asT<int?>(item["live_status"]) ?? 0) == 1;
      statusMap[uid] = LiveStatusInfo(
        isLive: isLive,
        startTime: isLive ? _parseLiveStartTime(item["live_time"]) : null,
        anchorUid: uid,
      );
    }
    return statusMap;
  }

  String? _parseLiveStartTime(dynamic value) {
    if (value == null) {
      return null;
    }
    if (value is int) {
      return value > 0 ? value.toString() : null;
    }
    var text = value.toString().trim();
    if (text.isEmpty || text == "0") {
      return null;
    }
    var timestamp = int.tryParse(text);
    if (timestamp != null) {
      return timestamp > 0 ? timestamp.toString() : null;
    }
    var date = DateTime.tryParse(text.replaceFirst(" ", "T"));
    if (date == null) {
      return null;
    }
    // Bilibili returns Beijing time, convert the fields as UTC+8.
    var utcMillis = DateTime.utc(
      date.year,
      date.month,
      date.day,
      date.hour,
      date.minute,
      date.second,
    ).millisecondsSinceEpoch;
    var seconds = utcMillis ~/ 1000 - 8 * 3600;
    return seconds > 0 ? seconds.toString() : null;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage(
      {required String roomId}) async {
    var result = await HttpClient.instance.getJson(
      "https://api.live.bilibili.com/av/v1/SuperChat/getMessageList",
      queryParameters: {
        "room_id": roomId,
      },
      header: await getHeader(),
    );
    List<LiveSuperChatMessage> ls = [];
    for (var item in result["data"]?["list"] ?? []) {
      var message = LiveSuperChatMessage(
        backgroundBottomColor: item["background_bottom_color"].toString(),
        backgroundColor: item["background_color"].toString(),
        endTime: DateTime.fromMillisecondsSinceEpoch(
          item["end_time"] * 1000,
        ),
        face: "${item["user_info"]["face"]}@200w.jpg",
        message: item["message"].toString(),
        price: item["price"],
        startTime: DateTime.fromMillisecondsSinceEpoch(
          item["start_time"] * 1000,
        ),
        userName: item["user_info"]["uname"].toString(),
      );
      ls.add(message);
    }
    return ls;
  }

  /// 获取 buvid3 和 buvid4
  /// 返回buvid3和buvid4
  /// ``` json
  /// {
  ///   "b_3": "buvid3",
  ///   "b_4": "buvid4",
  /// }
  /// ```
  Future<Map> getBuvid() {
    if (cookie.contains("buvid3")) {
      return Future.value({
        "b_3": RegExp(r"buvid3=(.*?);").firstMatch(cookie)?.group(1) ?? "",
        "b_4": RegExp(r"buvid4=(.*?);").firstMatch(cookie)?.group(1) ?? "",
      });
    }

    var pending = _buvidRequest;
    if (pending != null) {
      return pending;
    }

    var request = _fetchBuvid();
    _buvidRequest = request;
    return request.whenComplete(() {
      if (identical(_buvidRequest, request)) {
        _buvidRequest = null;
      }
    });
  }

  Future<Map> _fetchBuvid() async {
    try {
      var result = await HttpClient.instance.getJson(
        "https://api.bilibili.com/x/frontend/finger/spi",
        queryParameters: {},
        header: {
          "user-agent": kDefaultUserAgent,
          "referer": kDefaultReferer,
          "cookie": cookie,
        },
        timeout: const Duration(seconds: 5),
      );
      return result["data"];
    } catch (e) {
      return {
        "b_3": "",
        "b_4": "",
      };
    }
  }

  static String kImgKey = '';
  static String kSubKey = '';
  static const List<int> mixinKeyEncTab = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
    37,
    48,
    7,
    16,
    24,
    55,
    40,
    61,
    26,
    17,
    0,
    1,
    60,
    51,
    30,
    4,
    22,
    25,
    54,
    21,
    56,
    59,
    6,
    63,
    57,
    62,
    11,
    36,
    20,
    34,
    44,
    52
  ];
  Future<(String, String)> getWbiKeys() async {
    if (kImgKey.isNotEmpty && kSubKey.isNotEmpty) {
      return (kImgKey, kSubKey);
    }
    // 获取最新的 img_key 和 sub_key
    var resp = await HttpClient.instance.getJson(
      'https://api.bilibili.com/x/web-interface/nav',
      header: await getHeader(),
    );

    var imgUrl = resp["data"]["wbi_img"]["img_url"].toString();
    var subUrl = resp["data"]["wbi_img"]["sub_url"].toString();
    var imgKey = imgUrl.substring(imgUrl.lastIndexOf('/') + 1).split('.').first;
    var subKey = subUrl.substring(subUrl.lastIndexOf('/') + 1).split('.').first;

    kImgKey = imgKey;
    kSubKey = subKey;

    return (imgKey, subKey);
  }

  String getMixinKey(String origin) {
    // 对 imgKey 和 subKey 进行字符顺序打乱编码
    return mixinKeyEncTab.fold("", (s, i) => s + origin[i]).substring(0, 32);
  }

  Future<Map<String, String>> getWbiSign(String url) async {
    var (imgKey, subKey) = await getWbiKeys();

    // 为请求参数进行 wbi 签名
    var mixinKey = getMixinKey(imgKey + subKey);
    var currentTime = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    var queryParams = Map<String, String>.from(Uri.parse(url).queryParameters);

    queryParams["wts"] = currentTime.toString(); // 添加 wts 字段

    //按照 key 重排参数
    Map<String, String> map = {};
    var sortedKeys = queryParams.keys.toList()..sort();
    for (var key in sortedKeys) {
      var value = queryParams[key]!;
      // 过滤 value 中的 "!'()*" 字符
      map[key] = value
          .toString()
          .split('')
          .where((c) => "!'()*".contains(c) == false)
          .join('');
    }

    var query = map.keys
        .map((key) => "$key=${Uri.encodeQueryComponent(map[key]!)}")
        .join("&");
    var wbiSign = md5.convert(utf8.encode("$query$mixinKey")).toString();
    queryParams["w_rid"] = wbiSign;
    return queryParams;
  }

  Future<String> getAccessId() async {
    if (accessId.isNotEmpty) {
      return accessId;
    }

    // 获取 access_id
    var resp = await HttpClient.instance.getText(
      "https://live.bilibili.com/lol",
      queryParameters: {},
      header: await getHeader(),
    );
    var id = RegExp(r'"access_id":"(.*?)"')
        .firstMatch(resp)
        ?.group(1)
        ?.replaceAll("\\", "");
    accessId = id ?? "";
    return accessId;
  }
}

class _BiliCandidate {
  final Map line;
  final String basePath;
  final int qn;
  final bool hls;
  final int codecRank;
  final int order;
  final List<int> acceptQn;

  _BiliCandidate({
    required this.line,
    required this.basePath,
    required this.qn,
    required this.hls,
    required this.codecRank,
    required this.order,
    required this.acceptQn,
  });
}

class _BiliSelection {
  final List<LivePlayQuality> qualities;
  final List<String> urls;
  final List<LivePlaySource> sources;

  _BiliSelection({
    required this.qualities,
    required this.urls,
    required this.sources,
  });
}
