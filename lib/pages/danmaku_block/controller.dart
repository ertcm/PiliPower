import 'dart:convert';

import 'package:PiliPlus/http/danmaku_block.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/dm_block_type.dart';
import 'package:PiliPlus/models/user/danmaku_block.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class DanmakuBlockController extends GetxController
    with GetSingleTickerProviderStateMixin {
  late final List<RxList<SimpleRule>> rules = List.generate(
    DmBlockType.values.length,
    (_) => <SimpleRule>[].obs,
  );

  late TabController tabController;
  final _owner = Accounts.main;
  final _token = CancelToken();
  bool _loaded = false;
  bool get loaded =>
      _loaded && identical(Accounts.main, _owner) && _owner.isLogin;

  @override
  void onInit() {
    super.onInit();
    queryDanmakuFilter();
    tabController = TabController(length: 3, vsync: this);
  }

  @override
  void onClose() {
    _token.cancel();
    tabController.dispose();
    super.onClose();
  }

  Future<void> queryDanmakuFilter() async {
    SmartDialog.showLoading(msg: '正在同步弹幕屏蔽规则……');
    final result = await DanmakuFilterHttp.danmakuFilter(cancelToken: _token)
        .whenComplete(SmartDialog.dismiss);
    if (isClosed || !identical(Accounts.main, _owner) || !_owner.isLogin) {
      return;
    }
    if (result case Success(:final response)) {
      rules[0].assignAll(response.rule);
      rules[1].assignAll(response.rule1);
      rules[2].assignAll(response.rule2);
      _loaded = true;
      if (response.toast case final toast?) {
        SmartDialog.showToast(toast);
      }
    } else {
      result.toast();
    }
  }

  Future<void> danmakuFilterDel(int tabIndex, int itemIndex, int id) async {
    if (!loaded || isClosed) return;
    SmartDialog.showLoading(msg: '正在删除弹幕屏蔽规则……');
    final res = await DanmakuFilterHttp.danmakuFilterDel(ids: id)
        .whenComplete(SmartDialog.dismiss);
    if (!loaded || isClosed) return;
    if (res.isSuccess) {
      rules[tabIndex].removeWhere((rule) => rule.id == id);
      SmartDialog.showToast('删除成功');
    } else {
      res.toast();
    }
  }

  Future<void> danmakuFilterAdd({
    required String filter,
    required int type,
  }) async {
    if (!loaded || isClosed) return;
    if (type == 2) {
      filter = filter.trim();
      if (!RegExp(r'^[0-9]+$').hasMatch(filter)) {
        SmartDialog.showToast('请输入数字 UID');
        return;
      }
      filter = getCrc32(ascii.encode(filter), 0).toRadixString(16);
    }
    SmartDialog.showLoading(msg: '正在添加弹幕屏蔽规则……');
    final res = await DanmakuFilterHttp.danmakuFilterAdd(
      filter: filter,
      type: type,
    ).whenComplete(SmartDialog.dismiss);
    if (!loaded || isClosed) return;
    if (res case Success(:final response)) {
      rules[type].add(response);
      SmartDialog.showToast('添加成功');
    } else {
      res.toast();
    }
  }
}
