import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/playback_utils.dart';
import 'package:simple_live_core/src/scripts/douyin_sign.dart';

class DouyinSite implements LiveSite {
  @override
  String id = "douyin";

  @override
  String name = "抖音直播";

  @override
  LiveDanmaku getDanmaku() => DouyinDanmaku();

  /// 使用 QQBrowser User-Agent（参考 DouyinLiveRecorder）
  static const String kDefaultUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.5845.97 Safari/537.36 Core/1.116.567.400 QQBrowser/19.7.6764.400";

  static const String kDefaultReferer = "https://live.douyin.com";

  static const String kDefaultAuthority = "live.douyin.com";

  /// 默认 Cookie - 只需要 ttwid 字段即可获取所有画质（包括蓝光）
  /// 经过测试验证，LOGIN_STATUS=1 等其他字段都是可选的
  static const String kDefaultCookie =
      "ttwid=1%7CB1qls3GdnZhUov9o2NxOMxxYS2ff6OSvEWbv0ytbES4%7C1680522049%7C280d802d6d478e3e78d0c807f7c487e7ffec0ae4e5fdd6a0fe74c3c6af149511";

  /// 用户设置的 cookie
  String cookie = "";

  Map<String, dynamic> headers = {
    "Authority": kDefaultAuthority,
    "Referer": kDefaultReferer,
    "User-Agent": kDefaultUserAgent,
  };

  Future<Map<String, dynamic>> getRequestHeaders() async {
    try {
      // 如果用户已设置 cookie，直接使用用户的 cookie
      if (cookie.isNotEmpty) {
        headers["cookie"] = cookie;
        return headers;
      }

      // 使用默认的 ttwid cookie（只需要 ttwid 即可获取所有画质）
      headers["cookie"] = kDefaultCookie;
      return headers;
    } catch (e) {
      CoreLog.error(e);
      if (!(headers["cookie"]?.toString().isNotEmpty ?? false)) {
        headers["cookie"] = kDefaultCookie;
      }
      return headers;
    }
  }

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/",
      queryParameters: {},
      header: await getRequestHeaders(),
    );

    var categoryDataList = _extractCategoryData(result);

    for (var item in categoryDataList) {
      List<LiveSubCategory> subs = [];
      var id = '${item["partition"]["id_str"]},${item["partition"]["type"]}';
      for (var subItem in item["sub_partition"]) {
        var subCategory = LiveSubCategory(
          id: '${subItem["partition"]["id_str"]},${subItem["partition"]["type"]}',
          name: asT<String?>(subItem["partition"]["title"]) ?? "",
          parentId: id,
          pic: "",
        );
        subs.add(subCategory);
      }

      var category = LiveCategory(
        children: subs,
        id: id,
        name: asT<String?>(item["partition"]["title"]) ?? "",
      );
      subs.insert(
        0,
        LiveSubCategory(
          id: category.id,
          name: category.name,
          parentId: category.id,
          pic: "",
        ),
      );
      categories.add(category);
    }
    return categories;
  }

  /// 从抖音首页 HTML/RSC 载荷中提取 categoryData 数组，避免正则越界匹配
  List<dynamic> _extractCategoryData(String html) {
    const escapedKey = r'\"categoryData\":[';
    const plainKey = '"categoryData":[';
    var start = html.indexOf(escapedKey);
    var isEscaped = true;
    var arrayStart = -1;
    if (start != -1) {
      arrayStart = start + escapedKey.length - 1;
    } else {
      start = html.indexOf(plainKey);
      if (start == -1) {
        throw Exception("未能从抖音页面提取到分类数据");
      }
      isEscaped = false;
      arrayStart = start + plainKey.length - 1;
    }

    var snippet = html.substring(arrayStart);
    if (isEscaped) {
      snippet = snippet.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
    }

    var depth = 0;
    var inString = false;
    var escaped = false;
    var arrayEnd = -1;
    for (var i = 0; i < snippet.length; i++) {
      var ch = snippet.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C /* \ */) {
          escaped = true;
        } else if (ch == 0x22 /* " */) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22 /* " */) {
        inString = true;
      } else if (ch == 0x5B /* [ */) {
        depth++;
      } else if (ch == 0x5D /* ] */) {
        depth--;
        if (depth == 0) {
          arrayEnd = i;
          break;
        }
      }
    }
    if (arrayEnd == -1) {
      throw Exception("抖音分类数据 JSON 结构不完整");
    }
    return json.decode(snippet.substring(0, arrayEnd + 1)) as List<dynamic>;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var ids = category.id.split(',');
    var partitionId = ids[0];
    var partitionType = ids[1];

    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": partitionId,
        "partition_type": partitionType,
        "req_from": '2',
      },
    );
    var requestUrl = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: await getRequestHeaders(),
    );

    var hasMore = (result["data"]["data"] as List).length >= 15;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["data"]) {
      var roomItem = LiveRoomItem(
        roomId: item["web_rid"],
        title: item["room"]["title"].toString(),
        cover: item["room"]["cover"]["url_list"][0].toString(),
        userName: item["room"]["owner"]["nickname"].toString(),
        online:
            int.tryParse(
              item["room"]["room_view_stats"]["display_value"].toString(),
            ) ??
            0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": '720',
        "partition_type": '1',
        "req_from": '2',
      },
    );
    var requestUrl = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: await getRequestHeaders(),
    );

    var hasMore = (result["data"]["data"] as List).length >= 15;
    var items = <LiveRoomItem>[];
    for (var item in result["data"]["data"]) {
      var roomItem = LiveRoomItem(
        roomId: item["web_rid"],
        title: item["room"]["title"].toString(),
        cover: item["room"]["cover"]["url_list"][0].toString(),
        userName: item["room"]["owner"]["nickname"].toString(),
        online:
            int.tryParse(
              item["room"]["room_view_stats"]["display_value"].toString(),
            ) ??
            0,
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(hasMore: hasMore, items: items);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    if (roomId.trim().length <= 16) {
      return await getRoomDetailByWebRid(roomId.trim());
    }
    return await getRoomDetailByRoomId(roomId.trim());
  }

  Future<LiveRoomDetail> getRoomDetailByRoomId(String roomId) async {
    final webId = await _fetchDouyinWebId(roomId);
    return await getRoomDetailByWebRid(webId);
  }

  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    final info = await _fetchDouyinRoomInfo(webRid, resolve: false);
    final room = mapValue(info["room"]) ?? const {};
    final owner = mapValue(room["owner"]) ?? const {};
    final anchor = mapValue(info["anchor"]) ?? const {};
    final live = _douyinLiveState(room);
    final profiles = live ? [owner, anchor] : [anchor, owner];
    var title = textValue(room["title"], limit: 256);
    if (title.isEmpty) {
      title = "Douyin room $webRid";
    }
    String pick(String field, {int limit = 64}) {
      for (final profile in profiles) {
        final value = textValue(profile[field], limit: limit);
        if (value.isNotEmpty) {
          return value;
        }
      }
      return "";
    }

    String pickAvatar() {
      for (final profile in profiles) {
        final avatar = mapValue(profile["avatar_thumb"]);
        final urls = avatar == null ? null : arrayValue(avatar["url_list"]);
        if (urls != null) {
          for (final item in urls) {
            final value = textValue(item, limit: 2048);
            if (value.isNotEmpty) {
              return value;
            }
          }
        }
      }
      return "";
    }

    final cover = live ? _douyinCover(room) : "";
    var online = 0;
    if (live) {
      final stats = mapValue(room["room_view_stats"]);
      online = numberValue(stats?["display_value"]) ??
          numberValue(room["user_count_str"]) ??
          numberValue(mapValue(room["stats"])?["total_user"]) ??
          0;
    }
    var userUniqueId = generateRandomNumber(12).toString();
    try {
      final userStore = _embeddedDouyinField(
        await _lastPageDocForUser(webRid),
        "userStore",
      );
      final odin = mapValue(mapValue(userStore)?["odin"]);
      final value = odin == null ? null : odin["user_unique_id"];
      if (value != null && value.toString().isNotEmpty) {
        userUniqueId = value.toString();
      }
    } catch (_) {}
    final pageCookie = _lastDouyinCookie;
    final danmakuCookie = pageCookie ??
        (cookie.isNotEmpty
            ? cookie
            : (await getRequestHeaders())["cookie"]?.toString() ?? "");
    return LiveRoomDetail(
      roomId: webRid,
      title: title,
      cover: cover,
      userName: pick("nickname"),
      userAvatar: pickAvatar(),
      online: online,
      status: live,
      url: "https://live.douyin.com/$webRid",
      introduction: textValue(owner["signature"], limit: 1024).isEmpty
          ? textValue(anchor["signature"], limit: 1024)
          : textValue(owner["signature"], limit: 1024),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: textValue(room["id_str"], limit: 32),
        userId: userUniqueId,
        cookie: danmakuCookie,
      ),
      data: info,
    );
  }

  String? _lastDouyinCookie;
  final Map<String, String> _douyinDocCache = {};

  Future<String> _lastPageDocForUser(String webRid) async {
    final cached = _douyinDocCache.remove(webRid);
    if (cached != null) {
      return cached;
    }
    final page = await _getDouyinPage(webRid, null);
    _lastDouyinCookie = page.cookie;
    return page.doc;
  }

  Future<String> _fetchDouyinWebId(String roomId) async {
    final expected = numberValue(roomId);
    if (expected == null || expected == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid room id");
    }
    if (roomId.length <= 16) {
      return roomId;
    }
    final result = await _getRoomDataByRoomId(roomId);
    final data = mapValue(result["data"]);
    final room = data == null ? null : mapValue(data["room"]);
    if (room == null) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room not found");
    }
    final returnedId = numberValue(room["id_str"]);
    if (returnedId == null || returnedId != expected) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room id mismatch");
    }
    _checkDouyinAccess(room);
    _checkDouyinAccess(data);
    final owner = mapValue(room["owner"]);
    final webId = owner == null ? null : owner["web_rid"];
    final stable = numberValue(webId);
    if (stable == null || stable == 0) {
      throw PlaybackException(PlaybackErrorType.malformed, "Missing web id");
    }
    return stable.toString();
  }

  Future<Map> _fetchDouyinRoomInfo(
    String webRid, {
    bool resolve = false,
    CancelToken? cancel,
  }) async {
    checkPlaybackCancel(cancel);
    final page = await _getDouyinPage(webRid, cancel);
    checkPlaybackCancel(cancel);
    final state = mapValue(_embeddedDouyinField(page.doc, "roomStore"));
    final info = state == null ? null : mapValue(state["roomInfo"]);
    if (info == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Invalid Douyin room info");
    }
    final expected = numberValue(webRid);
    final returned = numberValue(info["web_rid"]) ??
        numberValue(mapValue(mapValue(info["room"])?["owner"])?["web_rid"]);
    if (expected != null && returned != null && returned != expected) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room id mismatch");
    }
    _checkDouyinAccess(info);
    final room = mapValue(info["room"]);
    _checkDouyinAccess(room);
    if (resolve && _douyinLiveState(room ?? const {})) {
      _resolveDouyinStreams(page.doc, info);
    }
    return info;
  }

  Future<_DouyinPage> _getDouyinPage(String webRid, CancelToken? cancel) async {
    checkPlaybackCancel(cancel);
    final id = numberValue(webRid);
    if (id == null || id == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid web id");
    }
    final headers = <String, String>{
      "user-agent": kDefaultUserAgent,
      "referer": "https://live.douyin.com/",
    };
    if (cookie.isNotEmpty) {
      headers["cookie"] = cookie;
    }
    try {
      final response = await HttpClient.instance.dio.get(
        "https://live.douyin.com/$webRid",
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
        cancelToken: cancel,
      );
      final doc = response.data is String
          ? response.data as String
          : response.data.toString();
      _checkDouyinPageAccess(doc);
      String? pageCookie;
      if (cookie.isEmpty) {
        final setCookies =
            response.headers.map["set-cookie"] ?? const <String>[];
        final values = <String>[];
        for (final raw in setCookies) {
          final first = raw.split(";").first.trim();
          if (first.startsWith("ttwid=")) {
            values.add(first);
          }
        }
        if (values.length == 1) {
          pageCookie = values.first;
        }
      } else {
        pageCookie = cookie;
      }
      _lastDouyinCookie = pageCookie;
      _douyinDocCache[webRid] = doc;
      return _DouyinPage(doc: doc, cookie: pageCookie);
    } on PlaybackException {
      rethrow;
    } catch (e) {
      throw playbackErrorFromDio(e);
    }
  }

  void _checkDouyinPageAccess(String doc) {
    final titleMatch = RegExp(r"<title>([\s\S]*?)</title>").firstMatch(doc);
    final title = titleMatch?.group(1) ?? "";
    if (doc.contains("__ac_nonce") ||
        title.contains("安全验证") ||
        title.contains("验证码")) {
      throw PlaybackException(
          PlaybackErrorType.verificationRequired, "Douyin verification required");
    }
    final lower = title.toLowerCase();
    if (doc.trim().isEmpty ||
        ["登录", "签名", "验证", "无权限", "禁止访问", "captcha", "login", "signature"]
            .any(lower.contains)) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Douyin page denied");
    }
  }

  List<String> _paceChunkStrings(String doc) {
    const marker = "self.__pace_f.push([1,";
    final chunks = <String>[];
    var offset = 0;
    var frames = 0;
    while (offset < doc.length && frames < 128) {
      final index = doc.indexOf(marker, offset);
      if (index == -1) {
        break;
      }
      offset = index + marker.length;
      var pos = offset;
      while (pos < doc.length && doc.codeUnitAt(pos) <= 0x20) {
        pos++;
      }
      if (pos >= doc.length || doc.codeUnitAt(pos) != 0x22) {
        continue;
      }
      final quoteStart = pos;
      pos++;
      var escaped = false;
      var quoteEnd = -1;
      while (pos < doc.length) {
        final ch = doc.codeUnitAt(pos);
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C) {
          escaped = true;
        } else if (ch == 0x22) {
          quoteEnd = pos;
          break;
        }
        pos++;
      }
      if (quoteEnd == -1) {
        continue;
      }
      String part;
      try {
        final decoded = json.decode(doc.substring(quoteStart, quoteEnd + 1));
        if (decoded is! String) {
          continue;
        }
        part = decoded;
      } catch (_) {
        continue;
      }
      var tail = quoteEnd + 1;
      while (tail < doc.length && doc.codeUnitAt(tail) <= 0x20) {
        tail++;
      }
      if (tail >= doc.length || doc.codeUnitAt(tail) != 0x5D) {
        continue;
      }
      tail++;
      while (tail < doc.length && doc.codeUnitAt(tail) <= 0x20) {
        tail++;
      }
      if (tail >= doc.length || doc.codeUnitAt(tail) != 0x29) {
        continue;
      }
      chunks.add(part);
      frames++;
    }
    return chunks;
  }

  dynamic _embeddedDouyinField(String doc, String field) {
    _checkDouyinPageAccess(doc);
    final text = _paceChunkStrings(doc).join();
    final marker = "\"$field\"";
    var search = 0;
    var empty = false;
    while (true) {
      final index = text.indexOf(marker, search);
      if (index == -1) {
        break;
      }
      var pos = index + marker.length;
      while (pos < text.length && text.codeUnitAt(pos) <= 0x20) {
        pos++;
      }
      if (pos >= text.length || text.codeUnitAt(pos) != 0x3A) {
        search = index + marker.length;
        continue;
      }
      pos++;
      while (pos < text.length && text.codeUnitAt(pos) <= 0x20) {
        pos++;
      }
      final raw = _extractJsonValue(text, pos);
      if (raw == null) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid embedded JSON");
      }
      dynamic value;
      try {
        value = json.decode(raw.text);
      } catch (_) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid embedded JSON");
      }
      if (field != "roomStore") {
        if (value == null || (value is Map && value.isEmpty)) {
          search = raw.end;
          continue;
        }
        return value;
      }
      final info = mapValue(value);
      if (info == null) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid room store");
      }
      final roomInfo = mapValue(info["roomInfo"]);
      final room = roomInfo == null ? null : mapValue(roomInfo["room"]);
      _checkDouyinAccess(value);
      _checkDouyinAccess(roomInfo);
      _checkDouyinAccess(room);
      if (room != null &&
          (room["status"] != null || room["id_str"] != null)) {
        return value;
      }
      empty = true;
      search = raw.end;
    }
    if (empty) {
      throw PlaybackException(PlaybackErrorType.notFound, "Room not found");
    }
    throw PlaybackException(
        PlaybackErrorType.malformed, "Missing Douyin room data");
  }

  _DouyinRawValue? _extractJsonValue(String text, int start) {
    if (start >= text.length) {
      return null;
    }
    final ch = text.codeUnitAt(start);
    if (ch == 0x7B || ch == 0x5B) {
      var depth = 0;
      var inString = false;
      var escaped = false;
      for (var i = start; i < text.length; i++) {
        final c = text.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (c == 0x5C) {
            escaped = true;
          } else if (c == 0x22) {
            inString = false;
          }
          continue;
        }
        if (c == 0x22) {
          inString = true;
        } else if (c == 0x7B || c == 0x5B) {
          depth++;
        } else if (c == 0x7D || c == 0x5D) {
          depth--;
          if (depth == 0) {
            return _DouyinRawValue(text.substring(start, i + 1), i + 1);
          }
        }
      }
      return null;
    }
    var end = start;
    while (end < text.length) {
      final c = text.codeUnitAt(end);
      if (c == 0x2C || c == 0x7D || c == 0x5D || c <= 0x20) {
        break;
      }
      end++;
    }
    if (end == start) {
      return null;
    }
    return _DouyinRawValue(text.substring(start, end), end);
  }

  bool _douyinLiveState(Map room) {
    final status = numberValue(room["status"]);
    if (status == null) {
      throw PlaybackException(
          PlaybackErrorType.malformed, "Missing Douyin status");
    }
    return status == 2;
  }

  String _douyinCover(Map room) {
    final cover = mapValue(room["cover"]);
    final urls = cover == null ? null : arrayValue(cover["url_list"]);
    if (urls != null) {
      for (final item in urls) {
        final value = textValue(item, limit: 2048);
        if (value.isNotEmpty) {
          return value;
        }
      }
    }
    return "";
  }

  void _resolveDouyinStreams(String doc, Map info) {
    final room = mapValue(info["room"]);
    final candidates = <Map>[];
    final roomStream = room == null ? null : mapValue(room["stream_url"]);
    if (roomStream != null) {
      candidates.add(roomStream);
    }
    final web = mapValue(info["web_stream_url"]);
    if (web != null) {
      candidates.add(web);
    }
    for (final root in candidates) {
      _checkDouyinAccess(root);
      final core = mapValue(root["live_core_sdk_data"]);
      if (core == null) {
        continue;
      }
      _checkDouyinAccess(core);
      final pull = mapValue(core["pull_data"]);
      if (pull == null) {
        continue;
      }
      _checkDouyinAccess(pull);
      _checkDouyinAccess(pull["options"]);
      if (pull["stream_data"] == null) {
        continue;
      }
      final streamData = pull["stream_data"];
      if (streamData is String && streamData.startsWith(r'$')) {
        final resolved = _paceText(doc, streamData);
        if (resolved == null) {
          throw PlaybackException(
              PlaybackErrorType.malformed, "Invalid stream reference");
        }
        pull["stream_data"] = resolved;
      }
      return;
    }
  }

  String? _paceText(String doc, String reference) {
    if (!reference.startsWith(r'$')) {
      return null;
    }
    final id = reference.substring(1);
    if (id.isEmpty ||
        id.length > 8 ||
        !RegExp(r"^[0-9a-fA-F]+$").hasMatch(id)) {
      return null;
    }
    final chunks = _paceChunkStrings(doc).map(utf8.encode).toList();
    var pending = <int>[];
    for (final part in chunks) {
      pending.addAll(part);
      var cursor = 0;
      while (cursor < pending.length) {
        var n = 0;
        while (n < 9 &&
            cursor + n < pending.length &&
            _isHexByte(pending[cursor + n])) {
          n++;
        }
        if (n >= 1 &&
            n <= 8 &&
            cursor + n + 1 < pending.length &&
            pending[cursor + n] == 0x3A &&
            pending[cursor + n + 1] == 0x54) {
          var lengthEnd = cursor + n + 2;
          while (lengthEnd < pending.length &&
              lengthEnd - (cursor + n + 2) < 8 &&
              _isHexByte(pending[lengthEnd])) {
            lengthEnd++;
          }
          if (lengthEnd < pending.length && pending[lengthEnd] == 0x2C) {
            final lenText = String.fromCharCodes(
              pending.sublist(cursor + n + 2, lengthEnd),
            );
            final size = int.tryParse(lenText, radix: 16);
            if (size == null || lenText.isEmpty || lenText.length > 8) {
              return null;
            }
            final bodyStart = lengthEnd + 1;
            if (pending.length - bodyStart < size) {
              break;
            }
            final selected = String.fromCharCodes(
                  pending.sublist(cursor, cursor + n),
                ) ==
                id;
            if (selected) {
              if (size < 1 || size > 512 * 1024) {
                return null;
              }
              try {
                return utf8.decode(
                  pending.sublist(bodyStart, bodyStart + size),
                );
              } catch (_) {
                return null;
              }
            }
            cursor = bodyStart + size;
            continue;
          }
        }
        var newline = -1;
        for (var i = cursor; i < pending.length; i++) {
          if (pending[i] == 0x0A) {
            newline = i;
            break;
          }
        }
        if (newline == -1) {
          pending = pending.sublist(cursor);
          cursor = 0;
          break;
        }
        cursor = newline + 1;
      }
      if (cursor > 0 && cursor <= pending.length) {
        pending = pending.sublist(cursor);
      }
    }
    return null;
  }

  bool _isHexByte(int value) {
    return (value >= 0x30 && value <= 0x39) ||
        (value >= 0x41 && value <= 0x46) ||
        (value >= 0x61 && value <= 0x66);
  }

  Future<Map> _getRoomDataByRoomId(String roomId) async {
    try {
      final result = await HttpClient.instance.getJson(
        'https://webcast.amemv.com/webcast/room/reflow/info/',
        queryParameters: {
          "type_id": 0,
          "live_id": 1,
          "room_id": roomId,
          "sec_user_id": "",
          "version_code": "99.99.99",
          "app_id": 6383,
        },
        header: await getRequestHeaders(),
      );
      if (result is! Map) {
        throw PlaybackException(
            PlaybackErrorType.malformed, "Invalid Douyin response");
      }
      return result;
    } catch (e) {
      if (e is PlaybackException) {
        rethrow;
      }
      throw playbackErrorFromDio(e);
    }
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
    CancelToken? cancel,
  }) async {
    checkPlaybackCancel(cancel);
    if (!detail.status) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final webId = numberValue(detail.roomId);
    if (webId == null || webId == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid room id");
    }
    final info =
        await _fetchDouyinRoomInfo(detail.roomId, resolve: true, cancel: cancel);
    final room = mapValue(info["room"]);
    if (room == null || !_douyinLiveState(room)) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final tracks = _parseDouyinTracks(info);
    return tracks
        .map((track) => LivePlayQuality(
              quality: track.label,
              data: track.id,
            ))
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
    final webId = numberValue(detail.roomId);
    if (webId == null || webId == 0) {
      throw PlaybackException(PlaybackErrorType.invalidInput, "Invalid room id");
    }
    final info =
        await _fetchDouyinRoomInfo(detail.roomId, resolve: true, cancel: cancel);
    final room = mapValue(info["room"]);
    if (room == null || !_douyinLiveState(room)) {
      throw PlaybackException(PlaybackErrorType.offline, "Room is offline");
    }
    final id = quality.data.toString();
    final tracks = _parseDouyinTracks(info);
    _DouyinTrack? track;
    for (final item in tracks) {
      if (item.id == id) {
        track = item;
        break;
      }
    }
    if (track == null || track.urls.isEmpty) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "Douyin quality is not available");
    }
    const mediaHeaders = {
      "user-agent": kDefaultUserAgent,
      "referer": "https://live.douyin.com/",
    };
    final urls = <String>[];
    final sources = <LivePlaySource>[];
    for (var i = 0; i < track.urls.length; i++) {
      final url = track.urls[i];
      final uri = Uri.tryParse(url);
      if (uri == null) {
        continue;
      }
      final hls = uri.path.endsWith(".m3u8");
      final expiresAt = queryExpiry(uri);
      final index = sources.length + 1;
      urls.add(url);
      sources.add(LivePlaySource(
        url: url,
        headers: Map<String, String>.from(mediaHeaders),
        protocol: hls ? "hls" : "http-flv",
        qualityId: track.id,
        lineId: index.toString(),
        expiresAt: expiresAt,
        videoCodec: videoCodecName(track.codecRank),
        label: hls ? "Line $index HLS" : "Line $index",
      ));
    }
    if (urls.isEmpty) {
      throw PlaybackException(
          PlaybackErrorType.unsupported, "No available Douyin playback urls");
    }
    return LivePlayUrl(
      urls: urls,
      headers: Map<String, String>.from(mediaHeaders),
      sources: sources,
    );
  }

  List<_DouyinTrack> _parseDouyinTracks(Map info) {
    final root = _douyinStreamRoot(info);
    _checkDouyinAccess(root);
    final core = mapValue(root["live_core_sdk_data"]);
    final pull = core == null ? null : mapValue(core["pull_data"]);
    if (pull != null && pull["stream_data"] != null) {
      return _parseDouyinSdk(root, pull);
    }
    return _parseDouyinDirect(root);
  }

  Map _douyinStreamRoot(Map info) {
    bool hasPlayback(Map value) {
      return value["live_core_sdk_data"] != null ||
          value["flv_pull_url"] is Map ||
          value["hls_pull_url_map"] is Map;
    }

    final room = mapValue(info["room"]);
    final roomStream = room == null ? null : mapValue(room["stream_url"]);
    if (roomStream != null && hasPlayback(roomStream)) {
      return roomStream;
    }
    if (info["flv_pull_url"] is Map || info["hls_pull_url_map"] is Map) {
      return info;
    }
    final web = mapValue(info["web_stream_url"]);
    if (web != null && hasPlayback(web)) {
      return web;
    }
    return roomStream ?? web ?? info;
  }

  void _checkDouyinAccess(dynamic scope) {
    final map = mapValue(scope);
    if (map == null) {
      return;
    }
    if (map["verify_center_decision_conf"] != null) {
      throw PlaybackException(PlaybackErrorType.verificationRequired, "Douyin requires verification");
    }
    if (lockedKeys(map, const [
      "mosaic_status",
      "is_paid",
      "login_required",
      "is_secret",
      "need_sign",
      "drm",
      "is_drm",
      "drm_type",
      "encrypted",
      "is_encrypted",
      "enableEncryption",
    ])) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Douyin room is restricted");
    }
    final paid = mapValue(map["paid_live_data"]);
    if (paid != null) {
      final paidType = numberValue(paid["paid_type"]);
      if (paidType != null && paidType != 0) {
        throw PlaybackException(PlaybackErrorType.forbidden, "Douyin room is paid");
      }
    }
  }

  List<_DouyinTrack> _parseDouyinSdk(Map root, Map pull) {
    _checkDouyinAccess(pull);
    final raw = pull["stream_data"];
    dynamic config;
    if (raw is String) {
      if (!raw.trimLeft().startsWith("{")) {
        throw PlaybackException(PlaybackErrorType.forbidden, "Douyin stream data is restricted");
      }
      config = json.decode(raw);
    } else {
      config = raw;
    }
    final configMap = mapValue(config);
    if (configMap == null) {
      throw PlaybackException(PlaybackErrorType.malformed, "Invalid Douyin stream data");
    }
    _checkDouyinAccess(config);
    _checkDouyinAccess(pull["options"]);
    _checkDouyinAccess(configMap["data"]);
    final data = mapValue(configMap["data"]);
    if (data == null) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Douyin stream data is restricted");
    }
    final options = mapValue(pull["options"]);
    final rawEntries =
        (options == null ? null : arrayValue(options["qualities"])) ?? const [];
    final entries = <_DouyinQualityEntry>[];
    for (var i = 0; i < rawEntries.length && i < 32; i++) {
      final entry = mapValue(rawEntries[i]);
      if (entry != null) {
        entries.add(_DouyinQualityEntry(
          map: entry,
          level: numberValue(entry["level"]) ?? 0,
          order: i,
        ));
      }
    }
    entries.sort((a, b) {
      final byLevel = b.level.compareTo(a.level);
      return byLevel != 0 ? byLevel : a.order.compareTo(b.order);
    });

    final found = <_DouyinTrack>[];
    final seenIds = <String>{};
    var order = 0;
    for (final entryItem in entries) {
      final entry = entryItem.map;
      try {
        _checkDouyinAccess(entry);
      } catch (_) {
        continue;
      }
      final disabled = numberValue(entry["disable"]);
      if (entry["disable"] == true ||
          (disabled != null && disabled != 0)) {
        continue;
      }
      final id = entry["sdk_key"]?.toString() ?? "";
      if (id.isEmpty ||
          id.length > 64 ||
          !RegExp(r"^[A-Za-z0-9_-]+$").hasMatch(id)) {
        throw PlaybackException(PlaybackErrorType.malformed, "Invalid Douyin quality key");
      }
      if (!seenIds.add(id)) {
        continue;
      }
      var label = textValue(entry["name"], limit: 32);
      final group = mapValue(data[id]);
      if (group == null) {
        continue;
      }
      try {
        _checkDouyinAccess(group);
      } catch (_) {
        continue;
      }
      final lines = _douyinSdkLines(group);
      if (lines == null || lines.urls.isEmpty) {
        continue;
      }
      if (label.isEmpty) {
        label = id;
      }
      found.add(_DouyinTrack(
        id: id,
        label: label,
        urls: lines.urls,
        hlsRank: lines.hlsRank,
        codecRank: lines.codecRank,
        order: order++,
      ));
    }
    found.sort(_compareDouyinTracks);
    return found;
  }

  _DouyinLines? _douyinSdkLines(Map group) {
    final candidates = <_DouyinCandidate>[];
    var order = 0;
    for (final lineValue in [group["main"], group["backup"]]) {
      final line = mapValue(lineValue);
      if (line == null) {
        continue;
      }
      try {
        _checkDouyinAccess(line);
      } catch (_) {
        continue;
      }
      final codec = _douyinDeclaredCodec(line);
      if (!codec.valid || codec.rank == null) {
        continue;
      }
      for (final field in const [
        "flv",
        "hls",
        "m3u8",
        "hls_url",
        "m3u8_url",
      ]) {
        final address = line[field];
        if (address is String && address.isNotEmpty) {
          candidates.add(_DouyinCandidate(
            address: address,
            hls: field != "flv",
            codecRank: codec.rank!,
            order: order++,
          ));
        }
      }
    }
    candidates.sort((a, b) {
      if (a.hls != b.hls) {
        return a.hls ? 1 : -1;
      }
      if (a.codecRank != b.codecRank) {
        return a.codecRank.compareTo(b.codecRank);
      }
      return a.order.compareTo(b.order);
    });
    final urls = <String>[];
    final keys = <String>{};
    int? hlsRank;
    int? codecRank;
    for (final candidate in candidates) {
      final uri = _douyinSource(candidate.address);
      if (uri == null) {
        continue;
      }
      final actualHls = uri.path.endsWith(".m3u8");
      if (actualHls != candidate.hls) {
        continue;
      }
      final key = candidate.address
          .replaceFirst(RegExp(r"^https?://"), "")
          .replaceFirst(RegExp(r"^http://"), "");
      if (!keys.add(key)) {
        continue;
      }
      hlsRank ??= candidate.hls ? 1 : 0;
      codecRank ??= candidate.codecRank;
      urls.add(uri.toString());
    }
    if (urls.isEmpty) {
      return null;
    }
    return _DouyinLines(
      urls: urls,
      hlsRank: hlsRank ?? 0,
      codecRank: codecRank ?? 0,
    );
  }

  _DouyinCodecResult _douyinDeclaredCodec(Map line) {
    Map? params;
    final rawParams = line["sdk_params"];
    if (rawParams is String && rawParams.isNotEmpty) {
      try {
        params = mapValue(json.decode(rawParams));
      } catch (_) {
        return _DouyinCodecResult(valid: false);
      }
    } else {
      params = mapValue(rawParams);
    }
    if (params != null) {
      try {
        _checkDouyinAccess(params);
      } catch (_) {
        return _DouyinCodecResult(valid: false);
      }
    }
    int? rank;
    for (final scope in [params, line]) {
      if (scope == null) {
        continue;
      }
      for (final key in const ["VCodec", "v_codec", "video_codec"]) {
        if (!scope.containsKey(key) || scope[key] == null) {
          continue;
        }
        final current = videoCodecRank(scope[key]);
        if (current == null) {
          return _DouyinCodecResult(valid: false);
        }
        if (rank != null && rank != current) {
          return _DouyinCodecResult(valid: false);
        }
        rank = current;
      }
    }
    return _DouyinCodecResult(valid: true, rank: rank);
  }

  List<_DouyinTrack> _parseDouyinDirect(Map root) {
    final flv = mapValue(root["flv_pull_url"]);
    final hls = mapValue(root["hls_pull_url_map"]);
    if (flv == null && hls == null) {
      throw PlaybackException(PlaybackErrorType.forbidden, "Douyin playback data is restricted");
    }
    _checkDouyinAccess(flv);
    _checkDouyinAccess(hls);
    final rootCodec = _douyinDeclaredCodec(root);
    if (!rootCodec.valid) {
      throw PlaybackException(PlaybackErrorType.unsupported, "Unsupported Douyin codec");
    }
    final definitions = _douyinDirectDefinitions(root);
    const levels = [
      ["origin", "ORIGIN", "原画"],
      ["uhd", "FULL_HD1", "蓝光"],
      ["hd", "HD1", "超清"],
      ["sd", "SD2", "高清"],
      ["ld", "SD1", "标清"],
    ];
    final found = <_DouyinTrack>[];
    var order = 0;
    for (var i = 0; i < levels.length; i++) {
      final level = levels[i];
      final id = level[0];
      final key = level[1];
      var label = level[2];
      var codecRank = rootCodec.rank;
      if (definitions != null) {
        Map? definition;
        for (final item in definitions.take(32)) {
          final entry = mapValue(item);
          if (entry != null && entry["sdk_key"] == id) {
            definition = entry;
            break;
          }
        }
        if (definition == null) {
          continue;
        }
        final disabled = numberValue(definition["disable"]);
        if (definition["disable"] == true ||
            (disabled != null && disabled != 0)) {
          continue;
        }
        final entryCodec = _douyinDeclaredCodec(definition);
        if (!entryCodec.valid) {
          continue;
        }
        if (rootCodec.rank != null &&
            entryCodec.rank != null &&
            rootCodec.rank != entryCodec.rank) {
          continue;
        }
        codecRank ??= entryCodec.rank;
        final title = textValue(definition["name"], limit: 32);
        if (title.isNotEmpty) {
          label = title;
        }
      }
      final urls = <String>[];
      final keys = <String>{};
      for (final pair in [
        [flv, false],
        [hls, true],
      ]) {
        final map = pair[0] as Map?;
        final expectedHls = pair[1] as bool;
        if (map == null) {
          continue;
        }
        final address = map[key];
        if (address is! String || address.isEmpty) {
          continue;
        }
        final uri = _douyinSource(address);
        if (uri == null) {
          continue;
        }
        if (uri.path.endsWith(".m3u8") != expectedHls) {
          continue;
        }
        final dedupeKey = address.replaceFirst(RegExp(r"^https?://"), "");
        if (keys.add(dedupeKey)) {
          urls.add(uri.toString());
        }
      }
      if (urls.isEmpty) {
        continue;
      }
      final firstHls = urls.first.endsWith(".m3u8");
      found.add(_DouyinTrack(
        id: id,
        label: label,
        urls: urls,
        hlsRank: firstHls ? 1 : 0,
        codecRank: codecRank ?? 0,
        order: order++,
      ));
    }
    if (found.isEmpty) {
      throw PlaybackException(PlaybackErrorType.unsupported, "No available Douyin playback urls");
    }
    found.sort((a, b) {
      final byHls = a.hlsRank.compareTo(b.hlsRank);
      return byHls != 0 ? byHls : a.order.compareTo(b.order);
    });
    return found;
  }

  List? _douyinDirectDefinitions(Map root) {
    final core = mapValue(root["live_core_sdk_data"]);
    final pull = core == null ? null : mapValue(core["pull_data"]);
    final options = pull == null ? null : mapValue(pull["options"]);
    return options == null ? null : arrayValue(options["qualities"]);
  }

  int _compareDouyinTracks(_DouyinTrack a, _DouyinTrack b) {
    final byHls = a.hlsRank.compareTo(b.hlsRank);
    if (byHls != 0) {
      return byHls;
    }
    final byCodec = a.codecRank.compareTo(b.codecRank);
    if (byCodec != 0) {
      return byCodec;
    }
    return a.order.compareTo(b.order);
  }

  Uri? _douyinSource(String raw) {
    final uri = parseMediaUri(
      raw,
      hostSuffixes: const [".douyincdn.com", ".douyinliving.com"],
      upgradeHttp: true,
    );
    if (uri == null) {
      return null;
    }
    final expiresAt = queryExpiry(uri);
    if (isExpired(expiresAt)) {
      return null;
    }
    return uri;
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    String serverUrl = "https://www.douyin.com/aweme/v1/web/live/search/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "device_platform": "webapp",
        "aid": "6383",
        "channel": "channel_pc_web",
        "search_channel": "aweme_live",
        "keyword": keyword,
        "search_source": "switch_tab",
        "query_correct_type": "1",
        "is_filter_search": "0",
        "from_group_id": "",
        "offset": ((page - 1) * 10).toString(),
        "count": "10",
        "pc_client_type": "1",
        "version_code": "170400",
        "version_name": "17.4.0",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "engine_name": "Blink",
        "engine_version": "125.0.0.0",
        "os_name": "Windows",
        "os_version": "10",
        "cpu_core_num": "12",
        "device_memory": "8",
        "platform": "PC",
        "downlink": "10",
        "effective_type": "4g",
        "round_trip_time": "100",
        "webid": "7382872326016435738",
      },
    );
    //var requlestUrl = await getAbogusUrl(uri.toString());
    var requlestUrl = uri.toString();
    var headResp = await HttpClient.instance.head(
      'https://live.douyin.com',
      header: headers,
    );
    var dyCookie = "";
    headResp.headers["set-cookie"]?.forEach((element) {
      var cookie = element.split(";")[0];
      if (cookie.contains("ttwid")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("__ac_nonce")) {
        dyCookie += "$cookie;";
      }
    });

    var result = await HttpClient.instance.getJson(
      requlestUrl,
      queryParameters: {},
      header: {
        "Authority": 'www.douyin.com',
        'accept': 'application/json, text/plain, */*',
        'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'cookie': dyCookie,
        'priority': 'u=1, i',
        'referer':
            'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?type=live',
        'sec-ch-ua':
            '"Microsoft Edge";v="125", "Chromium";v="125", "Not.A/Brand";v="24"',
        'sec-ch-ua-mobile': '?0',
        'sec-ch-ua-platform': '"Windows"',
        'sec-fetch-dest': 'empty',
        'sec-fetch-mode': 'cors',
        'sec-fetch-site': 'same-origin',
        'user-agent': kDefaultUserAgent,
      },
    );
    if (result == "" || result == 'blocked') {
      throw Exception("抖音直播搜索被限制，请稍后再试");
    }
    var items = <LiveRoomItem>[];
    for (var item in result["data"] ?? []) {
      var itemData = json.decode(item["lives"]["rawdata"].toString());
      var roomItem = LiveRoomItem(
        roomId: itemData["owner"]["web_rid"].toString(),
        title: itemData["title"].toString(),
        cover: itemData["cover"]["url_list"][0].toString(),
        userName: itemData["owner"]["nickname"].toString(),
        online: int.tryParse(itemData["stats"]["total_user"].toString()) ?? 0,
      );
      items.add(roomItem);
    }
    return LiveSearchRoomResult(hasMore: items.length >= 10, items: items);
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    throw Exception("抖音暂不支持搜索主播，请直接搜索直播间");
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var info = await getLiveStatusInfo(roomId: roomId);
    return info.isLive;
  }

  @override
  Future<LiveStatusInfo> getLiveStatusInfo({required String roomId}) async {
    var result = await getRoomDetail(roomId: roomId);
    return LiveStatusInfo(
      isLive: result.status,
      startTime: result.showTime,
    );
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) {
    return Future.value(<LiveSuperChatMessage>[]);
  }

  // 生成随机的数字
  int generateRandomNumber(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(10));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item);
    }
    return int.tryParse(stringBuffer.toString()) ??
        Random().nextInt(1000000000);
  }
}

class _DouyinTrack {
  final String id;
  final String label;
  final List<String> urls;
  final int hlsRank;
  final int codecRank;
  final int order;

  _DouyinTrack({
    required this.id,
    required this.label,
    required this.urls,
    required this.hlsRank,
    required this.codecRank,
    required this.order,
  });
}

class _DouyinQualityEntry {
  final Map map;
  final int level;
  final int order;

  _DouyinQualityEntry({
    required this.map,
    required this.level,
    required this.order,
  });
}

class _DouyinCandidate {
  final String address;
  final bool hls;
  final int codecRank;
  final int order;

  _DouyinCandidate({
    required this.address,
    required this.hls,
    required this.codecRank,
    required this.order,
  });
}

class _DouyinLines {
  final List<String> urls;
  final int hlsRank;
  final int codecRank;

  _DouyinLines({
    required this.urls,
    required this.hlsRank,
    required this.codecRank,
  });
}

class _DouyinCodecResult {
  final bool valid;
  final int? rank;

  _DouyinCodecResult({required this.valid, this.rank});
}

class _DouyinPage {
  final String doc;
  final String? cookie;

  _DouyinPage({required this.doc, this.cookie});
}

class _DouyinRawValue {
  final String text;
  final int end;

  _DouyinRawValue(this.text, this.end);
}
