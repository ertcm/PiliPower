import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class HistoryBaseController extends GetxController {
  late final RxBool pauseStatus = Pref.historyPausedFor(account.mid).obs;
  bool get _current =>
      !isClosed && identical(account, Accounts.history) && account.isLogin;

  RxBool enableMultiSelect = false.obs;
  RxInt checkedCount = 0.obs;

  final account = Accounts.history;

  // 清空观看历史
  void onClearHistory(BuildContext context, VoidCallback onSuccess) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: const Text('啊叻？你要清空历史记录功能吗？'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(context).pop();
              if (!_current) return;
              SmartDialog.showLoading(msg: '请求中');
              final res = await UserHttp.clearHistory(account: account)
                  .whenComplete(SmartDialog.dismiss);
              if (!_current) return;
              if (res.isSuccess) {
                SmartDialog.showToast('清空观看历史');
                onSuccess();
              } else {
                res.toast();
              }
            },
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
  }

  // 暂停观看历史
  void onPauseHistory(BuildContext context) {
    final pauseStatus = !this.pauseStatus.value;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('提示'),
        content: Text(pauseStatus ? '啊叻？你要暂停历史记录功能吗？' : '啊叻？要恢复历史记录功能吗？'),
        actions: [
          TextButton(
            onPressed: Get.back,
            child: Text(
              '取消',
              style: TextStyle(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.of(context).pop();
              if (!_current) return;
              SmartDialog.showLoading(msg: '请求中');
              final res = await UserHttp.pauseHistory(
                pauseStatus,
                account: account,
              ).whenComplete(SmartDialog.dismiss);
              if (res.isSuccess) {
                await RequestUtils.historyStatusChanged(account, pauseStatus);
                if (!_current) return;
                this.pauseStatus.value = pauseStatus;
                SmartDialog.showToast(pauseStatus ? '暂停观看历史' : '恢复观看历史');
              } else if (_current) {
                res.toast();
              }
            },
            child: Text(pauseStatus ? '确认暂停' : '确认恢复'),
          ),
        ],
      ),
    );
  }
}
