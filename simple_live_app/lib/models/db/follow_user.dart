import 'package:get/get.dart';
import 'package:hive/hive.dart';

part 'follow_user.g.dart';

@HiveType(typeId: 1)
class FollowUser {
  FollowUser({
    required this.id,
    required this.roomId,
    required this.siteId,
    required this.userName,
    required this.face,
    required this.addTime,
    this.tag = "全部",
    this.lastLiveStatus,
    this.lastCheckedAt,
    this.lastLiveStartTime,
    this.anchorUid,
  });

  ///id=siteId_roomId
  @HiveField(0)
  String id;

  @HiveField(1)
  String roomId;

  @HiveField(2)
  String siteId;

  @HiveField(3)
  String userName;

  @HiveField(4)
  String face;

  @HiveField(5)
  DateTime addTime;

  @HiveField(6)
  String tag;

  /// 上次查询到的直播状态, 0=未知 1=未开播 2=直播中
  @HiveField(7)
  int? lastLiveStatus;

  /// 上次查询时间, 毫秒时间戳
  @HiveField(8)
  int? lastCheckedAt;

  /// 上次查询到的开播时间, 秒时间戳
  @HiveField(9)
  String? lastLiveStartTime;

  /// 主播在该平台的唯一ID, 目前用于B站批量查询
  @HiveField(10)
  String? anchorUid;

  /// 直播状态
  /// 0=未知(加载中) 1=未开播 2=直播中
  Rx<int> liveStatus = 0.obs;

  /// 开播时间戳
  String? liveStartTime;

  factory FollowUser.fromJson(Map<String, dynamic> json) => FollowUser(
        id: json['id'],
        roomId: json['roomId'],
        siteId: json['siteId'],
        userName: json['userName'],
        face: json['face'],
        addTime: DateTime.parse(json['addTime']),
        tag: json["tag"]??"全部",
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'roomId': roomId,
        'siteId': siteId,
        'userName': userName,
        'face': face,
        'addTime': addTime.toString(),
        'tag':tag,
      };
}
