import 'package:arcadia_expressive/material.dart';

import '../services/storage_service.dart';

class ProfileOrderSheet extends StatefulWidget {
  const ProfileOrderSheet({
    super.key,
    required this.profiles,
    required this.activeId,
    required this.save,
  });
  final List<ProfileConfig> profiles;
  final String? activeId;
  final Future<bool> Function(List<String>) save;

  @override
  State<ProfileOrderSheet> createState() => _ProfileOrderSheetState();
}

class _ProfileOrderSheetState extends State<ProfileOrderSheet> {
  late final _items = List.of(widget.profiles);
  bool _saving = false;
  bool _saveFailed = false;

  void _move(int from, int to) {
    if (!_saving && from != to) {
      setState(() => _items.insert(to, _items.removeAt(from)));
    }
  }

  void _sort(Comparator<ProfileConfig> compare) {
    final position = {for (final (i, profile) in _items.indexed) profile.id: i};
    setState(
      () => _items.sort((a, b) {
        final comparison = compare(a, b);
        return comparison != 0
            ? comparison
            : position[a.id]!.compareTo(position[b.id]!);
      }),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      if (await widget.save([for (final profile in _items) profile.id])) {
        if (mounted) Navigator.pop(context, true);
        return;
      }
    } catch (_) {
      // Display a storage error while retaining the user's order.
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final labels = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    return PopScope<bool>(
      canPop: !_saving,
      child: FractionallySizedBox(
        heightFactor: .84,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: labels.cancelButtonLabel,
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                  Expanded(
                    child: Text(
                      zh ? '配置排序' : 'Reorder profiles',
                      style: theme.textTheme.titleLarge,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton.filled(
                    tooltip: zh ? '保存顺序' : 'Save order',
                    key: const ValueKey('save-profile-order'),
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.done_rounded),
                  ),
                ],
              ),
            ),
            if (_saving) const LinearProgressIndicator(),
            if (_saveFailed)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    zh ? '顺序未保存。若配置列表已变更，请重新打开排序。' : 'Order could not be saved. Reopen sorting if the profile list changed.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                spacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.sort_by_alpha),
                    label: Text(zh ? '名称' : 'Name'),
                    onPressed: _saving
                        ? null
                        : () => _sort(
                            (a, b) => a.name.toLowerCase().compareTo(
                              b.name.toLowerCase(),
                            ),
                          ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.history),
                    label: Text(zh ? '最近更新' : 'Last updated'),
                    onPressed: _saving
                        ? null
                        : () => _sort(
                            (a, b) =>
                                (b.lastUpdated?.microsecondsSinceEpoch ?? 0)
                                    .compareTo(
                                      a.lastUpdated?.microsecondsSinceEpoch ??
                                          0,
                                    ),
                          ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.event_outlined),
                    label: Text(zh ? '即将到期' : 'Expiry'),
                    onPressed: _saving
                        ? null
                        : () => _sort(
                            (a, b) =>
                                (a.expiresAt?.microsecondsSinceEpoch ??
                                        8640000000000000000)
                                    .compareTo(
                                      b.expiresAt?.microsecondsSinceEpoch ??
                                          8640000000000000000,
                                    ),
                          ),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: _items.length,
                // Flutter OHOS 3.41 reports the slot before removing the row.
                // ignore: deprecated_member_use
                onReorder: (from, to) => _move(from, to > from ? to - 1 : to),
                itemBuilder: (context, index) {
                  final item = _items[index];
                  return Material(
                    key: ValueKey(item.id),
                    color: item.id == widget.activeId
                        ? theme.colorScheme.secondaryContainer
                        : Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            enabled: !_saving,
                            child: const SizedBox.square(
                              dimension: 48,
                              child: Icon(Icons.drag_handle_rounded),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              item.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          IconButton(
                            tooltip: zh ? '上移' : 'Move up',
                            onPressed: _saving || index == 0
                                ? null
                                : () => _move(index, index - 1),
                            icon: const Icon(Icons.keyboard_arrow_up),
                          ),
                          IconButton(
                            tooltip: zh ? '下移' : 'Move down',
                            onPressed: _saving || index == _items.length - 1
                                ? null
                                : () => _move(index, index + 1),
                            icon: const Icon(Icons.keyboard_arrow_down),
                          ),
                        ],
                      ),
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
