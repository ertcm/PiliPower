import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:material_ui/material_ui.dart';

enum ReplyListType {
  ai('手动 AI 名单'),
  human('真人白名单'),
  ignored('共享名单例外'),
  names('昵称特征词库'),
  words('正文特征词库'),
  avatars('头像样本库');

  const ReplyListType(this.label);
  final String label;
}

class ReplyFilterEditor extends StatefulWidget {
  const ReplyFilterEditor({
    super.key,
    required this.filters,
    required this.type,
  });
  final ReplyFilters filters;
  final ReplyListType type;
  static Future<void> open(
    BuildContext context,
    ReplyFilters filters,
    ReplyListType type,
  ) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ReplyFilterEditor(filters: filters, type: type),
    ),
  );

  @override
  State<ReplyFilterEditor> createState() => _EditorState();
}

class _EditorState extends State<ReplyFilterEditor> {
  ReplyListType get type => widget.type;
  ReplyFilterOptions get o => widget.filters.options;
  bool get words => type == .names || type == .words;
  bool get avatars => type == .avatars;
  int get limit => words
      ? ReplyFilterOptions.maxWords
      : avatars
      ? ReplyFilterOptions.maxAvatars
      : ReplyFilterOptions.maxMarks;
  late final Iterable<String> _initial = switch (type) {
    .ai => o.ai,
    .human => o.human,
    .ignored => o.ignored,
    .names => o.names,
    .words => o.words,
    .avatars => o.avatars,
  };
  late final text = TextEditingController(text: _initial.join('\n'));
  String? error;
  bool saving = false;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving) return;
    final items = ReplyFilterOptions.split(text.text);
    String? issue;
    if (items.length > limit) {
      issue = '最多 $limit 项，请删减后保存';
    } else if (words) {
      if (items.any((e) => e.length > 64)) issue = '每个特征词最多 64 个字符';
    } else if (avatars) {
      if (!items.every(ReplyFilterOptions.validHash)) {
        issue = '每行应为 16 位小写十六进制特征值';
      }
    } else if (!items.every(ReplyFilterOptions.validUid)) {
      issue = 'UID 只能是正整数，请检查空格、符号或过长数字';
    }
    if (issue != null) {
      setState(() => error = issue);
      return;
    }
    final values = items.toSet();
    final conflict = type == .ai
        ? o.human.intersection(values)
        : type == .human
        ? o.ai.intersection(values)
        : <String>{};
    if (conflict.isNotEmpty) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('替换已有标记？'),
          content: Text('其中 ${conflict.length} 个 UID 已在另一份手动名单中。保存后会移到当前名单。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('返回修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('替换'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => saving = true);
    try {
      await widget.filters.save(switch (type) {
        .ai => o.copyWith(ai: values, human: o.human.difference(values)),
        .human => o.copyWith(human: values, ai: o.ai.difference(values)),
        .ignored => o.copyWith(ignored: values),
        .avatars => o.copyWith(avatars: values),
        .names => o.copyWith(names: items),
        .words => o.copyWith(words: items),
      });
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '保存失败，请重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(type.label),
      actions: [
        TextButton(onPressed: saving ? null : _save, child: const Text('保存')),
      ],
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              words
                  ? '每行一个词，也可用逗号分隔。匹配时忽略大小写，保存后自动去重。'
                  : avatars
                  ? '每行一个图像特征值。长按评论可采集头像，删除对应行并保存可移除样本。'
                  : '每行一个 UID，也可用逗号分隔。保存时会去重，删除对应行可取消标记。',
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                controller: text,
                expands: true,
                minLines: null,
                maxLines: null,
                textAlignVertical: TextAlignVertical.top,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  hintText: words
                      ? '输入特征词'
                      : avatars
                      ? '暂无样本'
                      : '输入 UID',
                  errorText: error,
                  errorMaxLines: 2,
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ValueListenableBuilder(
                  valueListenable: text,
                  builder: (_, v, _) => Text(
                    '${ReplyFilterOptions.split(v.text).length} / $limit 项',
                  ),
                ),
                if (words)
                  TextButton(
                    onPressed: () {
                      text.text =
                          (type == .names
                                  ? ReplyFilterOptions.defaultNames
                                  : ReplyFilterOptions.defaultWords)
                              .join('\n');
                    },
                    child: const Text('恢复内置词库'),
                  ),
                TextButton(
                  onPressed: () => text.clear(),
                  child: const Text('清空输入'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class ReplyFilterPreview extends StatefulWidget {
  const ReplyFilterPreview({super.key, required this.service, this.profileUid});
  final ReplyFilters service;
  final String? profileUid;
  static Future<void> open(
    BuildContext context,
    ReplyFilters service, {
    String? profileUid,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) =>
          ReplyFilterPreview(service: service, profileUid: profileUid),
    ),
  );
  @override
  State<ReplyFilterPreview> createState() => _PreviewState();
}

class _PreviewState extends State<ReplyFilterPreview> {
  final author = TextEditingController(), body = TextEditingController();
  ReplyVerdict? result;
  int level = -1, ticket = 0;
  bool pending = false;
  @override
  void dispose() {
    ticket++;
    author.dispose();
    body.dispose();
    super.dispose();
  }

  void _sample(bool fish) {
    author.text = fish ? '小肥鱼' : '普通观众';
    body.text = fish ? '主人！本鱼向主人汇报，鱼鳍都摇起来啦。' : '02:35 那个转场真帅啊，UP主辛苦了';
    setState(() {
      level = fish ? 2 : 5;
      result = null;
    });
  }

  Future<void> _test() async {
    FocusScope.of(context).unfocus();
    final service = widget.service;
    final item = ReplySample(
      uid: widget.profileUid ?? '',
      text: body.text.trim(),
      name: author.text.trim(),
      level: level,
    );
    if (item.text.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('先输入评论正文')));
      return;
    }
    final gen = ++ticket;
    setState(() {
      pending = true;
      result = null;
    });
    try {
      final finalValue = await service.preview(
        item,
        withProfile: widget.profileUid != null,
      );
      if (mounted && ticket == gen) setState(() => result = finalValue);
    } finally {
      if (mounted && ticket == gen) setState(() => pending = false);
    }
  }

  void _reset(String _) {
    if (result != null) setState(() => result = null);
  }

  @override
  Widget build(BuildContext context) {
    final r = result;
    final service = widget.service;
    return Scaffold(
      appBar: AppBar(title: const Text('试一条评论')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 36),
          children: [
            if (widget.profileUid != null)
              const Text(
                '使用刚核对的主页特征模拟普通评论，不读取或发布真实评论。试算不含头像、关注、UP 主或置顶状态，不计入统计。',
              )
            else
              const Text('只在本机试算，不会发送评论、修改名单或写入记忆。样例没有 UID 和头像。'),
            const SizedBox(height: 12),
            if (widget.profileUid != null)
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  label: const Text('短评样例'),
                  onPressed: pending
                      ? null
                      : () => setState(() {
                          body.text = '谢谢';
                          result = null;
                        }),
                ),
              )
            else
              Wrap(
                spacing: 10,
                children: [
                  ActionChip(
                    label: const Text('鱼灾样例'),
                    onPressed: pending ? null : () => _sample(true),
                  ),
                  ActionChip(
                    label: const Text('普通样例'),
                    onPressed: pending ? null : () => _sample(false),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            if (widget.profileUid == null)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: author,
                      enabled: !pending,
                      maxLength: 64,
                      onChanged: _reset,
                      decoration: const InputDecoration(
                        labelText: '昵称（可选）',
                        counterText: '',
                      ),
                    ),
                  ),
                  const SizedBox(width: 18),
                  DropdownButton<int>(
                    value: level,
                    items: [
                      for (var i = -1; i <= 6; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(i == -1 ? '未知等级' : 'LV$i'),
                        ),
                    ],
                    onChanged: pending
                        ? null
                        : (v) => setState(() {
                            level = v ?? -1;
                            result = null;
                          }),
                  ),
                ],
              ),
            const SizedBox(height: 18),
            TextField(
              controller: body,
              enabled: !pending,
              minLines: 3,
              maxLines: 6,
              maxLength: 2000,
              onChanged: _reset,
              decoration: const InputDecoration(
                labelText: '评论正文',
                border: OutlineInputBorder(),
              ),
            ),
            FilledButton(
              onPressed: pending ? null : _test,
              child: Text(
                pending
                    ? '正在本机识别'
                    : widget.profileUid != null
                    ? '本地试算'
                    : service.options.enabled
                    ? '开始识别'
                    : '仅试算，不启用过滤',
              ),
            ),
            if (r != null) ...[
              const SizedBox(height: 18),
              Text(
                [r.source.label, r.action?.label ?? '保留'].join(' · '),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (r.score != null) Text('规则 ${r.score} 分'),
              if (r.modelScore != null) Text('本地模型 ${r.modelScore} 分'),
              if (r.reviewText != null && r.modelScore == null)
                const Text('模型未就绪，本次无模型分'),
              for (final note in r.reasons) Text('· $note'),
            ],
          ],
        ),
      ),
    );
  }
}
