import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

class FollowService extends GetxService with WidgetsBindingObserver {
  StreamSubscription<dynamic>? subscription;
  static FollowService get instance => Get.find<FollowService>();

  final StreamController _updatedListController = StreamController.broadcast();
  Stream get updatedListStream => _updatedListController.stream;

  /// 关注用户列表
  RxList<FollowUser> followList = RxList<FollowUser>();

  /// 直播中的用户列表
  RxList<FollowUser> liveList = RxList<FollowUser>();

  /// 未直播的用户列表
  RxList<FollowUser> notLiveList = RxList<FollowUser>();

  /// 用户自定义的tag
  RxList<FollowUserTag> followTagList = RxList<FollowUserTag>();

  /// 当前tag的用户列表
  RxList<FollowUser> curTagFollowList = RxList<FollowUser>();

  /// 是否正在更新
  var updating = false.obs;

  Timer? updateTimer;

  /// 列表重排的防抖计时器
  Timer? filterTimer;

  /// 每个房间正在进行的请求, 避免重复发起
  final Map<String, Future<void>> _inflight = {};

  /// 每个站点连续失败次数
  final Map<String, int> _siteFailures = {};

  /// 站点熔断截止时间
  final Map<String, DateTime> _siteBlockedUntil = {};

  @override
  void onInit() {
    WidgetsBinding.instance.addObserver(this);
    subscription = EventBus.instance.listen(Constant.kUpdateFollow, (p0) {
      loadData(updateStatus: false);
    });
    initTimer();
    super.onInit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      loadData();
    }
  }

  // 添加标签
  Future<void> addFollowUserTag(String tag) async {
    // 判断待添加tag是否已存在，存在则return
    if (followTagList.any((item) => item.tag == tag)) {
      SmartDialog.showToast("标签名重复，修改失败");
      return;
    }
    FollowUserTag item = await DBService.instance.addFollowTag(tag);
    followTagList.add(item);
  }

  // 删除标签
  Future<void> delFollowUserTag(FollowUserTag tag) async {
    followTagList.remove(tag);
    await DBService.instance.deleteFollowTag(tag.id);
  }

  // 获取用户自定义标签列表
  void getAllTagList() {
    var list = DBService.instance.getFollowTagList();
    followTagList.assignAll(list);
  }

  // 修改标签
  void updateFollowUserTag(FollowUserTag tag) {
    DBService.instance.updateFollowTag(tag);
    // 查找并修改
    var index = followTagList.indexWhere((oTag) => oTag.id == tag.id);
    followTagList[index] = tag;
  }

  // 根据标签筛选数据
  void filterDataByTag(FollowUserTag tag) {
    curTagFollowList.clear();
    // 用一个新的列表来存储需要删除的 userId
    List<String> toRemove = [];
    for (var id in tag.userId) {
      if (followList.any((x) => x.id == id)) {
        // 找到对应的 followUser 添加到 curTagFollowList
        curTagFollowList.add(followList.firstWhere((x) => x.id == id));
      } else {
        // 标记要删除的 id
        toRemove.add(id);
      }
    }
    // 双向确认用户取消关注后标签内是否还有该用户
    // 在遍历结束后统一移除不在 followList 中的 id
    tag.userId.removeWhere((id) => toRemove.contains(id));
    // 更新数据库
    if (toRemove.isNotEmpty) {
      DBService.instance.updateFollowTag(tag);
    }
    // 标签内排序
    curTagFollowList.sort(
      (a, b) => b.liveStatus.value.compareTo(a.liveStatus.value),
    );
  }

  // 添加关注
  Future<void> addFollow(FollowUser follow) async {
    await DBService.instance.addFollow(follow);
  }

  void initTimer() {
    updateTimer?.cancel();
    if (!AppSettingsController.instance.autoUpdateFollowEnable.value) {
      return;
    }
    // 定时器只负责驱动, 真正需要请求哪些主播由本地缓存的过期时间决定.
    updateTimer = Timer.periodic(const Duration(seconds: 30), (timer) {
      loadData();
    });
  }

  Future<void> loadData({bool updateStatus = true, bool force = false}) async {
    var list = DBService.instance.getFollowList();
    getAllTagList();
    if (list.isEmpty) {
      followList.assignAll(list);
      liveList.clear();
      notLiveList.clear();
      curTagFollowList.clear();
      _updatedListController.add(0);
      return;
    }
    followList.assignAll(list);
    _hydrateStatusCache();
    filterData();
    if (updateStatus) {
      unawaited(startUpdateStatus(force: force));
    }
  }

  /// 每个站点的默认并发数, 避免单站点突发流量触发风控.
  int _siteConcurrency(String siteId) {
    const siteLimits = <String, int>{
      Constant.kBiliBili: 4,
      Constant.kDouyu: 4,
      Constant.kHuya: 3,
      Constant.kDouyin: 2,
    };
    var limit = siteLimits[siteId] ?? 3;
    var userLimit =
        AppSettingsController.instance.updateFollowThreadCount.value;
    if (userLimit > 0 && userLimit < limit) {
      return userLimit;
    }
    return limit;
  }

  /// 读取上次缓存的直播状态, 先展示再后台校验.
  void _hydrateStatusCache() {
    for (var item in followList) {
      if (item.liveStatus.value != 0) {
        continue;
      }
      if (item.lastLiveStatus == null) {
        continue;
      }
      item.liveStatus.value = item.lastLiveStatus!;
      item.liveStartTime = item.lastLiveStartTime;
    }
  }

  int _statusTtlSeconds(int status) {
    if (status == 2) {
      return 60;
    }
    if (status == 1) {
      var configured =
          AppSettingsController.instance.autoUpdateFollowDuration.value * 60;
      return configured < 180 ? 180 : configured;
    }
    return 30;
  }

  bool _isStatusStale(FollowUser item) {
    var checkedAt = item.lastCheckedAt;
    if (checkedAt == null) {
      return true;
    }
    var elapsed = DateTime.now().millisecondsSinceEpoch - checkedAt;
    return elapsed >= _statusTtlSeconds(item.liveStatus.value) * 1000;
  }

  Future<void> startUpdateStatus({bool force = false}) async {
    if (updating.value) {
      Log.logPrint("关注状态正在更新, 跳过本次刷新");
      return;
    }
    var targets =
        followList.where((item) => force || _isStatusStale(item)).toList();
    if (targets.isEmpty) {
      updating.value = false;
      filterData();
      return;
    }
    updating.value = true;
    Log.logPrint(
        "开始更新关注状态, 总数: ${followList.length}, 待更新: ${targets.length}");

    var grouped = <String, List<FollowUser>>{};
    for (var item in targets) {
      grouped.putIfAbsent(item.siteId, () => <FollowUser>[]).add(item);
    }

    try {
      await Future.wait(grouped.entries.map((entry) async {
        var site = Sites.allSites[entry.key];
        if (site == null) {
          return;
        }
        if (_isSiteBlocked(entry.key)) {
          return;
        }
        if (entry.key == Constant.kBiliBili) {
          await _updateBiliBiliGroup(site, entry.value);
          return;
        }
        await _runWithLimit(
          entry.value,
          _siteConcurrency(entry.key),
          (item) => _refreshStatus(site, item),
        );
      }));
    } catch (e) {
      Log.logPrint("更新关注状态异常: $e");
    } finally {
      updating.value = false;
      filterData();
      Log.logPrint("关注状态更新完成");
    }
  }

  Future<void> _runWithLimit<T>(
    List<T> items,
    int limit,
    Future<void> Function(T item) task,
  ) async {
    if (items.isEmpty) {
      return;
    }
    var queue = Queue<T>.from(items);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        var item = queue.removeFirst();
        await task(item);
      }
    }

    var workers = <Future<void>>[];
    var count = min(limit, items.length);
    for (var i = 0; i < count; i++) {
      workers.add(worker());
    }
    await Future.wait(workers);
  }

  Future<void> _updateBiliBiliGroup(
    Site site,
    List<FollowUser> items,
  ) async {
    var liveSite = site.liveSite;
    if (liveSite is! BiliBiliSite) {
      await _runWithLimit(
        items,
        _siteConcurrency(site.id),
        (item) => _refreshStatus(site, item),
      );
      return;
    }

    var batchable = items
        .where((item) => (item.anchorUid ?? "").isNotEmpty)
        .toList();
    var singles = items
        .where((item) => (item.anchorUid ?? "").isEmpty)
        .toList();

    if (batchable.length >= 2) {
      try {
        var uids = batchable.map((item) => item.anchorUid!).toSet().toList();
        var result = await _withRetry(
          site.id,
          () => liveSite.getLiveStatusInfoByUids(uids),
        );
        for (var item in batchable) {
          var info = result[item.anchorUid];
          if (info == null) {
            singles.add(item);
          } else {
            _applyStatus(item, info);
          }
        }
      } catch (e) {
        Log.logPrint("B站批量状态查询失败, 回退单房间查询: $e");
        singles.addAll(batchable);
      }
    } else {
      singles.addAll(batchable);
    }

    if (singles.isNotEmpty) {
      await _runWithLimit(
        singles,
        _siteConcurrency(site.id),
        (item) => _refreshStatus(site, item),
      );
    }
  }

  Future<void> _refreshStatus(Site site, FollowUser item) async {
    var pending = _inflight[item.id];
    if (pending != null) {
      await pending;
      return;
    }
    var future = _queryStatus(site, item);
    _inflight[item.id] = future;
    try {
      await future;
    } finally {
      if (identical(_inflight[item.id], future)) {
        _inflight.remove(item.id);
      }
    }
  }

  Future<void> _queryStatus(Site site, FollowUser item) async {
    try {
      var info = await _withRetry(
        site.id,
        () => site.liveSite.getLiveStatusInfo(roomId: item.roomId),
      );
      _applyStatus(item, info);
    } catch (e) {
      Log.logPrint("更新关注状态失败: ${item.siteId}/${item.roomId} $e");
      _restoreCachedStatus(item);
    }
  }

  Future<T> _withRetry<T>(String siteId, Future<T> Function() task) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      var startedAt = DateTime.now();
      try {
        var result = await task().timeout(const Duration(seconds: 8));
        _siteFailures.remove(siteId);
        return result;
      } catch (e) {
        lastError = e;
        var elapsed = DateTime.now().difference(startedAt);
        // 耗时已经接近超时上限时不再重试, 避免把尾延迟翻倍.
        if (elapsed.inSeconds >= 5) {
          break;
        }
        if (attempt == 0) {
          await Future.delayed(const Duration(milliseconds: 300));
        }
      }
    }

    var failures = (_siteFailures[siteId] ?? 0) + 1;
    _siteFailures[siteId] = failures;
    if (failures >= 3) {
      _siteBlockedUntil[siteId] =
          DateTime.now().add(const Duration(seconds: 60));
      _siteFailures.remove(siteId);
      Log.logPrint("站点 $siteId 连续失败, 暂停 60 秒");
    }
    throw lastError ?? Exception("请求失败");
  }

  bool _isSiteBlocked(String siteId) {
    var until = _siteBlockedUntil[siteId];
    if (until == null) {
      return false;
    }
    if (DateTime.now().isBefore(until)) {
      return true;
    }
    _siteBlockedUntil.remove(siteId);
    return false;
  }

  void _applyStatus(FollowUser item, LiveStatusInfo info) {
    var newStatus = info.isLive ? 2 : 1;
    var newStartTime = info.isLive ? _validStartTime(info.startTime) : null;
    var newAnchorUid = (info.anchorUid ?? "").isEmpty ? null : info.anchorUid;
    var changed = item.lastLiveStatus != newStatus ||
        item.lastLiveStartTime != newStartTime ||
        (newAnchorUid != null && item.anchorUid != newAnchorUid);

    item.liveStatus.value = newStatus;
    item.liveStartTime = newStartTime;
    item.lastLiveStatus = newStatus;
    item.lastCheckedAt = DateTime.now().millisecondsSinceEpoch;
    item.lastLiveStartTime = newStartTime;
    if (newAnchorUid != null) {
      item.anchorUid = newAnchorUid;
    }
    // 状态没有变化时不写数据库, 减少频繁轮询带来的写入压力.
    if (changed) {
      unawaited(DBService.instance.addFollow(item));
    }
    _scheduleFilter();
  }

  String? _validStartTime(String? value) {
    if (value == null || value.isEmpty) {
      return null;
    }
    var timestamp = int.tryParse(value);
    if (timestamp == null || timestamp <= 0) {
      return null;
    }
    var now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (timestamp > now + 60) {
      return null;
    }
    return value;
  }

  void _restoreCachedStatus(FollowUser item) {
    if (item.lastLiveStatus != null) {
      item.liveStatus.value = item.lastLiveStatus!;
      item.liveStartTime = item.lastLiveStartTime;
    } else {
      item.liveStatus.value = 0;
      item.liveStartTime = null;
    }
    _scheduleFilter();
  }

  void _scheduleFilter() {
    filterTimer?.cancel();
    filterTimer = Timer(const Duration(milliseconds: 250), filterData);
  }

  void filterData() {
    followList.sort((a, b) {
      var byStatus = b.liveStatus.value.compareTo(a.liveStatus.value);
      if (byStatus != 0) {
        return byStatus;
      }
      return a.addTime.compareTo(b.addTime);
    });
    liveList.assignAll(followList.where((x) => x.liveStatus.value == 2));
    notLiveList.assignAll(followList.where((x) => x.liveStatus.value == 1));
    _updatedListController.add(0);
  }

  void exportFile() async {
    if (followList.isEmpty) {
      SmartDialog.showToast("列表为空");
      return;
    }

    try {
      var status = await Utils.checkStorgePermission();
      if (!status) {
        SmartDialog.showToast("无权限");
        return;
      }

      var dir = "";
      if (Platform.isIOS) {
        dir = (await getApplicationDocumentsDirectory()).path;
      } else {
        dir = await FilePicker.platform.getDirectoryPath() ?? "";
      }

      if (dir.isEmpty) {
        return;
      }
      var jsonFile = File(
          '$dir/SimpleLive_${DateTime.now().millisecondsSinceEpoch ~/ 1000}.json');
      var jsonText = generateJson();
      await jsonFile.writeAsString(jsonText);
      SmartDialog.showToast("已导出关注列表");
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("导出失败：$e");
    }
  }

  void inputFile() async {
    try {
      var status = await Utils.checkStorgePermission();
      if (!status) {
        SmartDialog.showToast("无权限");
        return;
      }
      var file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null) {
        return;
      }
      var jsonFile = File(file.files.single.path!);
      await inputJson(await jsonFile.readAsString());
      SmartDialog.showToast("导入成功");
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("导入失败:$e");
    } finally {
      loadData();
    }
  }

  void exportText() {
    if (followList.isEmpty) {
      SmartDialog.showToast("列表为空");
      return;
    }
    var content = generateJson();
    Get.dialog(
      AlertDialog(
        title: const Text("导出为文本"),
        content: TextField(
          controller: TextEditingController(text: content),
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
          ),
          minLines: 5,
          maxLines: 8,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
            },
            child: const Text("关闭"),
          ),
          TextButton(
            onPressed: () {
              Utils.copyToClipboard(content);
              Get.back();
            },
            child: const Text("复制"),
          ),
        ],
      ),
    );
  }

  void inputText() async {
    final TextEditingController textController = TextEditingController();
    await Get.dialog(
      AlertDialog(
        title: const Text("从文本导入"),
        content: TextField(
          controller: textController,
          decoration: const InputDecoration(
            border: OutlineInputBorder(),
            hintText: "请输入内容",
          ),
          minLines: 5,
          maxLines: 8,
        ),
        actions: [
          TextButton(
            onPressed: () {
              Get.back();
            },
            child: const Text("关闭"),
          ),
          TextButton(
            onPressed: () async {
              var content = await Utils.getClipboard();
              if (content != null) {
                textController.text = content;
              }
            },
            child: const Text("粘贴"),
          ),
          TextButton(
            onPressed: () async {
              if (textController.text.isEmpty) {
                SmartDialog.showToast("内容为空");
                return;
              }
              try {
                await inputJson(textController.text);
                SmartDialog.showToast("导入成功");
                Get.back();
                loadData();
              } catch (e) {
                SmartDialog.showToast("导入失败，请检查内容是否正确");
              }
            },
            child: const Text("导入"),
          ),
        ],
      ),
    );
  }

  String generateJson() {
    return jsonEncode(followList.map((item) => item.toJson()).toList());
  }

  Future inputJson(String content) async {
    var data = jsonDecode(content);

    for (var item in data) {
      var follow = FollowUser.fromJson(item);
      // 导入关注列表同时导入标签列表 此方法可优化为所有导入逻辑
      if (follow.tag != "全部") {
        // logic: 尝试添加，存在则返回已存在的对象
        var tag = await DBService.instance.addFollowTag(follow.tag);
        // 更新tag
        tag.userId.addIf(!tag.userId.contains(follow.id), follow.id);
        await DBService.instance.updateFollowTag(tag);
      }
      await DBService.instance.addFollow(follow);
    }
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    updateTimer?.cancel();
    filterTimer?.cancel();
    subscription?.cancel();
    super.onClose();
  }
}
