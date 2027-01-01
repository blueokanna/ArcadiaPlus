import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart' show compute;

import '../services/custom_node.dart';
import '../services/openvpn_import.dart';
import '../services/subscription_content.dart';
import 'adaptive_dialog.dart';
import 'custom_node_editor.dart';

enum _NodeAction { moveUp, moveDown, remove }

class ManualNodesSheet extends StatefulWidget {
  const ManualNodesSheet({super.key, required this.nodes, required this.save});
  final List<ManualNode> nodes;
  final Future<bool> Function(String text) save;
  @override
  State<ManualNodesSheet> createState() => _ManualNodesSheetState();
}

class _ManualNodesSheetState extends State<ManualNodesSheet> {
  late final _rows = List.of(widget.nodes);
  bool _editing = false;
  bool _saving = false;
  bool get _busy => _editing || _saving;
  String? _error;
  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';

  Future<void> _edit([int? index]) async {
    if (_busy) return;
    setState(() => _editing = true);
    try {
      await AdaptiveDialog.show<LocalNodeInput>(
        context: context,
        builder: (_) => CustomNodeEditor(
          inProfile: true,
          initial: index == null ? null : _rows[index],
          onSave: (input) => _applyEdit(input.text, index),
        ),
      );
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<String?> _applyEdit(String input, int? index) async {
    try {
      final rows = await _parseNodes(input);
      if (!mounted) return null;
      if (rows == null) return _zh ? '已取消导入。' : 'Import cancelled.';
      final names = {
        for (final (i, row) in _rows.indexed)
          if (i != index) row.name,
      };
      if (index != null && rows.length != 1 ||
          rows.any((row) => !names.add(row.name)) ||
          names.length > 10000) {
        return _zh
            ? '请使用不重复的名称，每次只替换一个节点。'
            : 'Use unique names and replace one node at a time.';
      }
      setState(() {
        _error = null;
        if (index == null) {
          _rows.addAll(rows);
        } else {
          _rows[index] = rows.single;
        }
      });
      return null;
    } on OpenVpnOptionError catch (error) {
      return mounted && _zh
          ? 'OpenVPN 第 ${error.line} 行存在不受支持的指令。'
          : 'Unsupported OpenVPN option at line ${error.line}.';
    } catch (_) {
      return mounted && _zh ? '无法解析节点，请检查输入。' : 'Check the node definition.';
    }
  }

  Future<List<ManualNode>?> _parseNodes(String input) async {
    try {
      return await compute(ManualNodes.fromInput, input);
    } on OpenVpnLoginRequired catch (challenge) {
      if (!mounted) return null;
      final credentials = await requestOpenVpnLogin(context, challenge.servers);
      if (credentials == null || !mounted) return null;
      final source = await compute(SubscriptionContent.withOpenVpnLogin, (
        input,
        credentials,
      ));
      return compute(ManualNodes.fromInput, source);
    }
  }

  void _move(int from, int to) {
    if (!_busy && from != to) {
      setState(() => _rows.insert(to, _rows.removeAt(from)));
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _saving = true);
    try {
      final text = await compute(ManualNodes.compose, _rows);
      if (!mounted) return;
      if (await widget.save(text)) {
        if (mounted) Navigator.pop(context, true);
        return;
      }
    } catch (_) {
      // Validation errors may contain node credentials.
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _error = _zh
            ? '未保存。请检查节点和规则引用，或重新打开已更新的配置。'
            : 'Check node and rule references, or reopen the updated profile.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh;
    final labels = MaterialLocalizations.of(context);
    return PopScope<bool>(
      canPop: !_busy,
      child: FractionallySizedBox(
        heightFactor: .84,
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: labels.cancelButtonLabel,
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  icon: const Icon(Icons.close),
                ),
                Expanded(
                  child: Text(
                    zh ? '管理节点' : 'Manage nodes',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: zh ? '添加节点' : 'Add node',
                  onPressed: _busy ? null : () => _edit(),
                  icon: const Icon(Icons.add),
                ),
                IconButton.filled(
                  tooltip: labels.saveButtonLabel,
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.done),
                ),
              ],
            ),
            if (_saving) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            Expanded(
              child: ReorderableListView.builder(
                itemCount: _rows.length,
                buildDefaultDragHandles: false,
                // Flutter OHOS 3.41 reports the slot before removing the row.
                // ignore: deprecated_member_use
                onReorder: (from, to) => _move(from, to > from ? to - 1 : to),
                itemBuilder: (context, i) {
                  final node = _rows[i];
                  return ListTile(
                    key: ValueKey(node.name),
                    leading: ReorderableDragStartListener(
                      index: i,
                      enabled: !_busy,
                      child: const SizedBox.square(
                        dimension: 40,
                        child: Icon(Icons.drag_handle_rounded),
                      ),
                    ),
                    title: Text(
                      node.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(node.type),
                    onTap: _busy ? null : () => _edit(i),
                    trailing: PopupMenuButton<_NodeAction>(
                      tooltip: zh ? '节点操作' : 'Node actions',
                      enabled: !_busy,
                      onSelected: (action) {
                        if (_busy) return;
                        switch (action) {
                          case _NodeAction.moveUp:
                            _move(i, i - 1);
                          case _NodeAction.moveDown:
                            _move(i, i + 1);
                          case _NodeAction.remove:
                            setState(() => _rows.removeAt(i));
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: _NodeAction.moveUp,
                          enabled: i > 0,
                          child: Text(zh ? '上移' : 'Move up'),
                        ),
                        PopupMenuItem(
                          value: _NodeAction.moveDown,
                          enabled: i + 1 < _rows.length,
                          child: Text(zh ? '下移' : 'Move down'),
                        ),
                        PopupMenuItem(
                          value: _NodeAction.remove,
                          enabled: _rows.length > 1,
                          child: Text(labels.deleteButtonTooltip),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
