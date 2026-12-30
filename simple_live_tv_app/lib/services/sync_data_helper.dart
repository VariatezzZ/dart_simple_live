import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';

Future<void> applySyncedFollowUsers(
  bool overlay,
  dynamic jsonBody,
) async {
  if (overlay) {
    await DBService.instance.followBox.clear();
  }
  for (final item in jsonBody) {
    var user = FollowUser.fromJson(item);
    await DBService.instance.followBox.put(user.id, user);
  }
  EventBus.instance.emit(Constant.kUpdateFollow, 0);
}

Future<void> applySyncedHistory(
  bool overlay,
  dynamic jsonBody,
) async {
  if (overlay) {
    await DBService.instance.historyBox.clear();
  }
  for (final item in jsonBody) {
    var history = History.fromJson(item);
    if (DBService.instance.historyBox.containsKey(history.id)) {
      var old = DBService.instance.historyBox.get(history.id);
      if (old!.updateTime.isAfter(history.updateTime)) {
        continue;
      }
    }
    await DBService.instance.addOrUpdateHistory(history);
  }
  EventBus.instance.emit(Constant.kUpdateHistory, 0);
}

Future<void> applySyncedShieldWords(
  bool overlay,
  dynamic jsonBody,
) async {
  if (overlay) {
    await AppSettingsController.instance.clearShieldList();
  }
  for (final item in jsonBody) {
    AppSettingsController.instance.addShieldList(item.toString().trim());
  }
}

void applySyncedBiliAccount(dynamic jsonBody) {
  var cookie = jsonBody['cookie'];
  BiliBiliAccountService.instance.setCookie(cookie);
  BiliBiliAccountService.instance.loadUserInfo();
}
