import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_text_editing.dart';
import '../../library/library_providers.dart';
import '../data/music_platform_api.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_design.dart';
import 'platform_feedback.dart';

/// Link import uses the embedded md3Music task endpoint. Reading status is
/// independent of the one write, so checking a slow task never creates another.
class KugouPlaylistImportPage extends ConsumerStatefulWidget {
  const KugouPlaylistImportPage({required this.owner, super.key});
  final PlatformSession owner;

  @override
  ConsumerState<KugouPlaylistImportPage> createState() =>
      _KugouPlaylistImportPageState();
}

class _KugouPlaylistImportPageState
    extends ConsumerState<KugouPlaylistImportPage> {
  final _link = TextEditingController();
  int? _taskId;
  String? _message;
  bool _submitted = false, _finished = false, _busy = false;

  bool _matches(PlatformSession? current) =>
      current?.ownerId == widget.owner.ownerId &&
      current?.token == widget.owner.token;

  bool get _current => _matches(ref.read(platformAccountProvider).value);

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      await operation();
    } on Object catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_submitted) return;
    final url = Uri.tryParse(_link.text.trim());
    if (url == null ||
        url.host.isEmpty ||
        !{'https', 'http'}.contains(url.scheme)) {
      setState(() => _message = '请粘贴完整的歌单分享链接');
      return;
    }
    await _run(() async {
      final result = await ref
          .read(musicPlatformApiProvider)
          .postJson(
            '/import/playlist',
            expectedSession: widget.owner,
            body: {
              'operation': 'add_task',
              'task_type': 0,
              'url': url.toString(),
            },
          );
      _requireAccepted(result);
      if (!mounted || !_current) return;
      final entry = _entries(result).firstOrNull ?? result;
      setState(() {
        _submitted = true;
        _taskId = _id(entry);
        _message = _taskId == null ? '酷狗已接收链接，请稍后在音乐库刷新确认' : '导入任务已创建，可以查询进度';
      });
    });
  }

  Future<void> _check() async {
    final task = _taskId;
    if (task == null || _finished) return;
    await _run(() async {
      final result = await ref
          .read(musicPlatformApiProvider)
          .post(
            '/import/playlist',
            expectedSession: widget.owner,
            query: {
              'operation': 'query_task_status',
              'ids': '$task',
              'timestamp': '${DateTime.now().millisecondsSinceEpoch}',
            },
          );
      _requireAccepted(result);
      if (!mounted || !_current) return;
      final entries = _entries(result);
      final entry =
          entries.where((value) => _id(value) == task).firstOrNull ??
          (entries.length == 1 && _id(entries.single) == null
              ? entries.single
              : null);
      final status = int.tryParse('${entry?['status'] ?? ''}');
      setState(() {
        _finished = status == 3 || (status != null && status >= 10);
        _message = status == 3
            ? '导入完成，可以回到音乐库查看'
            : _finished
            ? '导入失败（任务状态 $status）'
            : '酷狗仍在处理，请稍后再查';
      });
      if (status == 3) {
        await ref.read(libraryRepositoryProvider).synchronize(forcePull: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = _matches(ref.watch(platformAccountProvider).value);
    return PlatformPageFrame(
      title: '导入歌单',
      child: ListView(
        padding: BetaContentInsets.musicPaddingOf(
          context,
          const EdgeInsets.fromLTRB(22, 16, 22, 140),
        ),
        children: [
          const Text('粘贴歌单的分享链接，酷狗会将识别到的歌曲导入当前账号。'),
          const SizedBox(height: 18),
          TextField(
            controller: _link,
            enabled: current && !_busy && !_submitted,
            keyboardType: TextInputType.url,
            contextMenuBuilder: buildBetaEditingMenu,
            selectionControls: mestingTextSelectionControls,
            decoration: const InputDecoration(labelText: '歌单链接'),
          ),
          const SizedBox(height: 18),
          if (!_submitted || _taskId != null && !_finished)
            BetaGlassButton(
              loading: _busy,
              onPressed: !current || _busy
                  ? null
                  : _submitted
                  ? _check
                  : _submit,
              child: Text(_submitted ? '查询进度' : '导入到酷狗'),
            ),
          if (!current || _message != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text(current ? _message! : '账号已切换，请返回后重新打开'),
            ),
        ],
      ),
    );
  }

  static List<Map<String, dynamic>> _entries(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is Map<String, dynamic>) return [data];
    if (data is List) return data.whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  static int? _id(Map<String, dynamic> entry) {
    final id = int.tryParse(
      '${entry['task_id'] ?? entry['taskid'] ?? entry['id'] ?? ''}',
    );
    return id != null && id > 0 ? id : null;
  }

  static void _requireAccepted(Map<String, dynamic> result) {
    final code =
        result['error_code'] ?? result['errcode'] ?? result['err_code'];
    if ('${result['status']}' != '1' || (code != null && '$code' != '0')) {
      throw MusicPlatformException(
        code == null ? '酷狗暂时无法处理导入请求' : '酷狗未接收导入请求（$code）',
      );
    }
  }
}
