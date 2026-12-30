import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/settings/settings_action.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';
import 'package:simple_live_app/widgets/settings/settings_switch.dart';

class FollowSettingsPage extends GetView<AppSettingsController> {
  const FollowSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("关注设置"),
      ),
      body: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          SettingsCard(
            child: Column(
              children: [
                Obx(
                  () => SettingsSwitch(
                    value: controller.autoUpdateFollowEnable.value,
                    title: "自动更新关注直播状态",
                    onChanged: (e) {
                      controller.setAutoUpdateFollowEnable(e);
                      FollowService.instance.initTimer();
                    },
                  ),
                ),
                Obx(
                  () => Visibility(
                    visible: controller.autoUpdateFollowEnable.value,
                    child: AppStyle.divider,
                  ),
                ),
                Obx(
                  () => Visibility(
                    visible: controller.autoUpdateFollowEnable.value,
                    child: SettingsAction(
                      title: "自动更新间隔",
                      value:
                          "${controller.autoUpdateFollowDuration.value ~/ 60}小时${controller.autoUpdateFollowDuration.value % 60}分钟",
                      onTap: () {
                        setTimer(context);
                      },
                    ),
                  ),
                ),
                AppStyle.divider,
                Obx(
                  () {
                    var threadCount = controller.updateFollowThreadCount.value;
                    var displayValue = threadCount == 0
                        ? "自动 (按站点)"
                        : "$threadCount";

                    return SettingsAction(
                      title: "更新并发数",
                      subtitle: "0 = 按站点自动优化, 或手动设置 1-20",
                      value: displayValue,
                      onTap: () {
                        showConcurrencyDialog();
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void setTimer(BuildContext context) async {
    var value = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: controller.autoUpdateFollowDuration.value ~/ 60,
        minute: controller.autoUpdateFollowDuration.value % 60,
      ),
      initialEntryMode: TimePickerEntryMode.inputOnly,
      builder: (_, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            alwaysUse24HourFormat: true,
          ),
          child: child!,
        );
      },
    );
    if (value == null || (value.hour == 0 && value.minute == 0)) {
      return;
    }
    var duration = Duration(hours: value.hour, minutes: value.minute);
    controller.setAutoUpdateFollowDuration(duration.inMinutes);
    FollowService.instance.initTimer();
  }

  void showConcurrencyDialog() {
    var currentValue = controller.updateFollowThreadCount.value;

    Get.dialog(
      AlertDialog(
        title: const Text("设置更新并发数"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "0 表示按站点自动优化并发, 手动值会作为每个站点的上限.",
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            const Text(
              "选择并发数：",
              style: TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 8),
            // 快捷选项
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildQuickOption(0, "自动", currentValue),
                _buildQuickOption(4, "4", currentValue),
                _buildQuickOption(8, "8", currentValue),
                _buildQuickOption(12, "12", currentValue),
                _buildQuickOption(16, "16", currentValue),
                _buildQuickOption(20, "20", currentValue),
              ],
            ),
            const SizedBox(height: 16),
            // 自定义输入
            TextField(
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: "自定义 (1-20)",
                border: OutlineInputBorder(),
                hintText: "输入 1-20 之间的数字",
              ),
              onSubmitted: (value) {
                var num = int.tryParse(value);
                if (num != null && num >= 0 && num <= 20) {
                  controller.setUpdateFollowThreadCount(num);
                  Get.back();
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(),
            child: const Text("取消"),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickOption(int value, String label, int currentValue) {
    var isSelected = currentValue == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          controller.setUpdateFollowThreadCount(value);
          Get.back();
        }
      },
    );
  }
}
