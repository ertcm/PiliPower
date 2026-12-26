import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:material_ui/material_ui.dart';

class ReplyKeywordsPage extends StatefulWidget {
  const ReplyKeywordsPage({super.key, this.name, this.uid, this.message});

  final String? name;
  final String? uid;
  final String? message;

  static Future<void> open(
    BuildContext context, {
    String? name,
    String? uid,
    String? message,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ReplyKeywordsPage(name: name, uid: uid, message: message),
    ),
  );

  @override
  State<ReplyKeywordsPage> createState() => _ReplyKeywordsPageState();
}

class _ReplyKeywordsPageState extends State<ReplyKeywordsPage> {
  late final _initial = ReplyKeywords.changes.value;
  late final _body = TextEditingController(text: _initial.content.join('\n'));
  late final _author = TextEditingController(text: _initial.author.join('\n'));
  late bool _enabled = _initial.enabled;
  late bool _dim = _initial.dim;
  bool _saving = false;

  @override
  void dispose() {
    _body.dispose();
    _author.dispose();
    super.dispose();
  }

  void _append(TextEditingController controller, String value) {
    final lines = ReplyKeywords.terms('${controller.text}\n$value');
    controller.text = lines.join('\n');
    controller.selection = TextSelection.collapsed(
      offset: controller.text.length,
    );
    setState(() => _enabled = true);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ReplyKeywords(
        content: _body.text,
        author: _author.text,
        enabled: _enabled,
        dim: _dim,
      ).save();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = widget.message?.trim();
    final name = widget.name?.trim();
    final uid = widget.uid;
    return Scaffold(
      appBar: AppBar(
        title: const Text('评论关键词屏蔽'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用关键词屏蔽'),
              subtitle: const Text('视频、番剧、动态和楼中楼使用同一组规则'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              children: [
                for (final dim in [false, true])
                  ChoiceChip(
                    label: Text(dim ? '灰化显示' : '完全隐藏'),
                    selected: _dim == dim,
                    onSelected: (_) => setState(() => _dim = dim),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _dim ? '命中的评论仍然可读，可正常回复或查看图片。' : '命中的评论整条隐藏。隐藏主评论也会收起它的回复预览。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 22),
            _editor(_body, '评论内容关键词', '例如  求互关'),
            if (message != null && message.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('填入当前正文再编辑'),
                  onPressed: () => _append(_body, message),
                ),
              ),
            const SizedBox(height: 20),
            _editor(_author, '昵称或 UID 关键词', '例如  抽奖助手、UID 中的部分数字'),
            Wrap(
              spacing: 8,
              children: [
                if (name != null && name.isNotEmpty)
                  ActionChip(
                    label: Text('添加昵称 $name', overflow: TextOverflow.ellipsis),
                    onPressed: () => _append(_author, name),
                  ),
                if (uid != null && uid.isNotEmpty && uid != '0')
                  ActionChip(
                    label: Text('添加 UID $uid'),
                    onPressed: () => _append(_author, uid),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              '每行一个词，也可用中文或英文逗号分隔。包含任意一项即命中，不区分英文大小写。保存会去掉重复词和空行。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              '黑名单、正则和带货等已有过滤规则仍会直接隐藏评论。关闭或删除规则后，刷新列表可找回已隐藏的评论。',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _editor(TextEditingController controller, String label, String hint) =>
      TextField(
        controller: controller,
        keyboardType: TextInputType.multiline,
        minLines: 3,
        maxLines: 7,
        autocorrect: false,
        decoration: InputDecoration(
          alignLabelWithHint: true,
          border: const OutlineInputBorder(),
          labelText: label,
          hintText: hint,
        ),
      );
}
