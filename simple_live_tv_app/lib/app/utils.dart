import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';

class Utils {
  static late PackageInfo packageInfo;

  /// 提示弹窗
  /// - `content` 内容
  /// - `title` 弹窗标题
  /// - `confirm` 确认按钮内容，留空为确定
  /// - `cancel` 取消按钮内容，留空为取消
  static Future<bool> showAlertDialog(
    String content, {
    String title = '',
    String confirm = '',
    String cancel = '',
    bool selectable = false,
    List<Widget>? actions,
  }) async {
    var result = await Get.dialog(
      AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: AppStyle.radius16,
        ),
        titlePadding: AppStyle.edgeInsetsA24.copyWith(left: 48.w, right: 48.w),
        contentPadding:
            AppStyle.edgeInsetsA24.copyWith(left: 48.w, right: 48.w),
        insetPadding: AppStyle.edgeInsetsA16,
        actionsPadding: AppStyle.edgeInsetsA16,
        surfaceTintColor: Colors.transparent,
        backgroundColor: Get.theme.cardColor,
        title: Text(
          title,
          style: AppStyle.titleStyleWhite,
        ),
        content: Padding(
          padding: AppStyle.edgeInsetsV12,
          child: selectable
              ? SelectableText(
                  content,
                  style: AppStyle.textStyleWhite,
                )
              : Text(
                  content,
                  style: AppStyle.textStyleWhite,
                ),
        ),
        actions: [
          TextButton(
            onPressed: (() => Get.back(result: false)),
            child: Text(
              cancel.isEmpty ? "取消" : cancel,
              style: AppStyle.textStyleWhite,
            ),
          ),
          TextButton(
            autofocus: true,
            onPressed: (() => Get.back(result: true)),
            child: Text(
              confirm.isEmpty ? "确定" : confirm,
              style: AppStyle.textStyleWhite,
            ),
          ),
          ...?actions,
        ],
      ),
    );
    return result ?? false;
  }

  static bool isRegexFormat(String keyword) {
    return keyword.startsWith('/') &&
        keyword.endsWith('/') &&
        keyword.length > 2;
  }

  static String removeRegexFormat(String keyword) {
    return keyword.substring(1, keyword.length - 1);
  }

  static Future<void> showSystemRightDialog({
    Function()? onDismiss,
    required Widget child,
    double width = 320,
  }) {
    return Get.dialog(
      Dialog(
        insetPadding: EdgeInsets.zero,
        backgroundColor: Colors.transparent,
        child: Align(
          alignment: Alignment.topRight,
          child: Container(
            width: width,
            decoration: BoxDecoration(
              color: Get.theme.cardColor,
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  static String onlineToString(int num) {
    if (num >= 10000) {
      return "${(num / 10000.0).toStringAsFixed(1)}万";
    }
    return num.toString();
  }
}
