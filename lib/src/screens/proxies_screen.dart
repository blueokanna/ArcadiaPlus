import '../widgets/page_insets.dart';
import '../widgets/fluid_page.dart';
import '../widgets/region_flag.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/widgets/proxy_node_tile.dart';

class ProxiesScreen extends StatefulWidget {
  const ProxiesScreen({super.key, this.initialGroup});
  final String? initialGroup;
  @override
  State<ProxiesScreen> createState() => _ProxiesScreenState();
}

class _ProxiesScreenState extends State<ProxiesScreen> {
  int _columns = 0;
  final _searchController = TextEditingController();
  String get _query => _searchController.text.trim().toLowerCase();
  int _layoutRevision = 0;
  ProxiesProvider? _pageState;

  Future<void> _loadLayout() async {
    final revision = _layoutRevision;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt('proxy_node_columns') ?? 0;
      if (mounted && revision == _layoutRevision && saved >= 0 && saved <= 2) {
        setState(() => _columns = saved);
      }
    } catch (_) {
      // A missing preference does not prevent access to the node list.
    }
  }

  Future<void> _setColumns(int columns) async {
    final revision = ++_layoutRevision;
    setState(() => _columns = columns);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (revision != _layoutRevision) return;
      if (!await prefs.setInt('proxy_node_columns', columns)) {
        throw StateError('Could not save node layout');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _pageState = context.read<ProxiesProvider>();
    _searchController.text = _pageState!.searchQuery;
    _loadLayout();
    _openGroup();
  }

  @override
  void didUpdateWidget(ProxiesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialGroup != widget.initialGroup) _openGroup();
  }

  void _openGroup() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final provider = context.read<ProxiesProvider>();
      final group = widget.initialGroup;
      await provider.loadFromActiveProfile();
      if (mounted && group != null && group == widget.initialGroup) {
        provider.selectGroup(group);
      }
    });
  }

  @override
  void dispose() {
    _pageState?.searchQuery = _searchController.text;
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Latency arrivals belong to individual tiles; they do not rebuild the
    // page header, group selector or scroll layout.
    final state = context
        .select<ProxiesProvider, (ParsedClashConfig?, String?, bool, String?)>(
          (p) => (p.config, p.selectedGroupName, p.isLoading, p.error),
        );
    final provider = context.read<ProxiesProvider>();
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final group = provider.selectedGroup;
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide =
                    constraints.maxWidth >= 1000 &&
                    MediaQuery.textScalerOf(context).scale(14) <= 20;
                final content = CustomScrollView(
                  key: const PageStorageKey('proxy-nodes'),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                      sliver: SliverToBoxAdapter(
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                l10n?.proxies ?? 'Proxies',
                                style: text.headlineMedium,
                              ),
                            ),
                            if (group != null && !group.isRelay)
                              MenuAnchor(
                                menuChildren: [
                                  for (final value in [0, 1, 2])
                                    MenuItemButton(
                                      onPressed: () => _setColumns(value),
                                      leadingIcon: _columns == value
                                          ? const Icon(Icons.check)
                                          : const SizedBox.square(
                                              dimension: 24,
                                            ),
                                      child: Text(
                                        Localizations.localeOf(context)
                                                    .languageCode ==
                                                'zh'
                                            ? [
                                                '\u81ea\u52a8',
                                                '\u4e00\u5217',
                                                '\u4e24\u5217',
                                              ][value]
                                            : [
                                                'Automatic',
                                                'One column',
                                                'Two columns',
                                              ][value],
                                      ),
                                    ),
                                ],
                                builder: (context, controller, _) => IconButton(
                                  tooltip:
                                      Localizations.localeOf(context)
                                              .languageCode ==
                                          'zh'
                                      ? '\u8282\u70b9\u5e03\u5c40'
                                      : 'Node layout',
                                  onPressed: () => controller.isOpen
                                      ? controller.close()
                                      : controller.open(),
                                  icon: Icon(
                                    _columns == 1
                                        ? Icons.view_list_rounded
                                        : Icons.grid_view_rounded,
                                  ),
                                ),
                              ),
                            IconButton(
                              tooltip: l10n?.refresh ?? 'Refresh',
                              onPressed: state.$3
                                  ? null
                                  : provider.loadFromActiveProfile,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (state.$3)
                      const SliverToBoxAdapter(
                        child: LinearProgressIndicator(),
                      ),
                    if (state.$4 != null)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 8,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Card.filled(
                            color: Theme.of(context).colorScheme.errorContainer,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                state.$4!,
                                style: text.bodyMedium?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onErrorContainer,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (provider.proxyGroups.isNotEmpty) ...[
                      if (!wide)
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height:
                                42 + MediaQuery.textScalerOf(context).scale(14),
                            child: ListView.separated(
                              key: const PageStorageKey('proxy-groups'),
                              primary: false,
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              itemCount: provider.proxyGroups.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 8),
                              itemBuilder: (context, index) {
                                final candidate = provider.proxyGroups[index];
                                return Center(
                                  child: ChoiceChip(
                                    showCheckmark: false,
                                    selected: candidate.name == group?.name,
                                    label: Text(candidate.name),
                                    avatar: Icon(
                                      _groupIcon(candidate.type),
                                      size: 18,
                                    ),
                                    onSelected: (_) =>
                                        provider.selectGroup(candidate.name),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      if (group != null) ...[
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                          sliver: SliverToBoxAdapter(
                            child: TextField(
                              controller: _searchController,
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                hintText: l10n?.searchNodes ?? 'Search nodes',
                                prefixIcon: const Icon(Icons.search_rounded),
                                filled: true,
                                fillColor: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerLow,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SliverPadding(
                          padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
                          sliver: SliverToBoxAdapter(child: _EngineNotice()),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                          sliver: SliverToBoxAdapter(
                            child: Wrap(
                              spacing: 16,
                              runSpacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (group.isRelay)
                                  _RelayResult(group: group)
                                else
                                  Text(
                                    '${group.proxies.length} ${l10n?.nodes ?? 'nodes'}',
                                    style: text.titleMedium,
                                  ),
                                if (provider.hasProbeTargets)
                                  const _TestButton(),
                              ],
                            ),
                          ),
                        ),
                        _NodeGrid(
                          group: group,
                          preferredColumns: _columns,
                          query: _query,
                        ),
                      ],
                    ] else if (!state.$3)
                      SliverFillRemaining(
                        child: FluidEmptyState(
                          icon: Icons.dns_outlined,
                          title: l10n?.noProxies ?? 'No proxies available',
                          message:
                              l10n?.noActiveProfile ??
                              'Select a profile to begin',
                          action: FilledButton.icon(
                            onPressed: () => context.go('/profiles'),
                            icon: const Icon(Icons.folder_open_rounded),
                            label: Text(l10n?.profiles ?? 'Profiles'),
                          ),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 32 + PageInsets.bottomOf(context),
                      ),
                    ),
                  ],
                );
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide && provider.proxyGroups.isNotEmpty)
                      SizedBox(
                        width: 232,
                        child: _GroupPanel(
                          groups: provider.proxyGroups,
                          selected: group?.name,
                        ),
                      ),
                    Expanded(child: content),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

IconData _groupIcon(String type) => switch (type.toLowerCase()) {
  'url-test' => Icons.speed_rounded,
  'fallback' => Icons.swap_horiz_rounded,
  'load-balance' => Icons.balance_rounded,
  'relay' => Icons.route_rounded,
  _ => Icons.layers_outlined,
};

class _RelayResult extends StatelessWidget {
  const _RelayResult({required this.group});
  final ParsedProxyGroup group;

  @override
  Widget build(BuildContext context) {
    final result = context.select<ProxiesProvider, LatencyResult?>(
      (p) => p.getLatency(group.name),
    );
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final count = group.proxies.length;
    final label = zh ? 'TCP 代理链 · $count 跳' : 'TCP relay · $count hops';
    final value = result == null
        ? ''
        : result.isSuccess
        ? ' · ${result.latencyMs} ms'
        : zh
        ? ' · 测试失败'
        : ' · Failed';
    return Semantics(
      liveRegion: true,
      child: Text(
        '$label$value',
        style: Theme.of(context).textTheme.titleMedium,
      ),
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton();
  @override
  Widget build(BuildContext context) {
    final (testing, ready) = context.select<ProxiesProvider, (bool, bool)>(
      (p) => (p.isTesting, p.canTestLatency),
    );
    final l10n = AppLocalizations.of(context);
    return FilledButton.tonalIcon(
      onPressed: testing || !ready
          ? null
          : context.read<ProxiesProvider>().testAllLatencies,
      icon: testing && !MediaQuery.disableAnimationsOf(context)
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(testing ? Icons.hourglass_top_rounded : Icons.speed_rounded),
      label: Text(
        testing
            ? (l10n?.loading ?? 'Testing…')
            : (l10n?.latencyTest ?? 'Latency test'),
      ),
    );
  }
}

class _NodeGrid extends StatelessWidget {
  const _NodeGrid({
    required this.group,
    required this.preferredColumns,
    required this.query,
  });
  final String query;
  final int preferredColumns;
  final ParsedProxyGroup group;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<ProxiesProvider>();
    final names = query.isEmpty
        ? group.proxies
        : group.proxies
              .where((name) => name.toLowerCase().contains(query))
              .toList(growable: false);
    if (names.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            AppLocalizations.of(context)?.noMatchingNodes ??
                'No matching nodes',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final capacity =
              (constraints.crossAxisExtent / (250 * scale.clamp(1, 2)))
                  .floor()
                  .clamp(1, 4);
          final columns = preferredColumns == 0 ? capacity : preferredColumns;
          Widget itemBuilder(BuildContext context, int index) {
            final name = names[index];
            if (group.isRelay) {
              final hop = group.proxies.indexOf(name) + 1;
              final node = provider.nodeForName(name);
              final colors = Theme.of(context).colorScheme;
              return MotionSection(
                key: ValueKey((group.name, name)),
                index: index,
                child: Material(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(22),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: colors.secondaryContainer,
                      foregroundColor: colors.onSecondaryContainer,
                      child: Text('$hop'),
                    ),
                    title: Text(name),
                    subtitle: Text(
                      node is ParsedProxy
                          ? node.displayType
                          : AppLocalizations.of(context)?.failed ??
                                'Unavailable',
                    ),
                    trailing: Icon(
                      hop == group.proxies.length
                          ? Icons.flag_rounded
                          : Icons.south_rounded,
                      color: colors.primary,
                    ),
                  ),
                ),
              );
            }
            return MotionSection(
              key: ValueKey((group.name, name)),
              index: index,
              child: _NodeItem(
                group: group.name,
                name: name,
                item: provider.nodeForName(name),
              ),
            );
          }

          if (columns == 1 || group.isRelay) {
            return SliverList.separated(
              itemCount: names.length,
              itemBuilder: itemBuilder,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
            );
          }
          return SliverGrid(
            delegate: SliverChildBuilderDelegate(
              itemBuilder,
              childCount: names.length,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 72 + 100 * scale,
            ),
          );
        },
      ),
    );
  }
}

class _NodeItem extends StatelessWidget {
  const _NodeItem({
    required this.group,
    required this.name,
    required this.item,
  });
  final String group;
  final String name;
  final Object item;

  @override
  Widget build(BuildContext context) {
    final state = context.select<ProxiesProvider, (bool, bool, LatencyResult?)>(
      (p) => (
        p.getSelectedProxyForGroup(group) == name,
        p.isSelecting(group),
        p.getLatency(name),
      ),
    );
    final l10n = AppLocalizations.of(context);
    final latency = state.$3;
    final measurable = context.select<ProxiesProvider, bool>(
      (provider) => provider.supportsProbe(name),
    );
    final subtitle = switch (item) {
      ParsedProxy p => p.displayType,
      ParsedProxyGroup g => '${g.proxies.length} ${l10n?.nodes ?? 'nodes'}',
      'DIRECT' => l10n?.direct ?? 'Direct',
      'REJECT' => 'REJECT',
      _ => l10n?.failed ?? 'Unavailable',
    };
    final icon = switch (item) {
      ParsedProxyGroup g => _groupIcon(g.type),
      'DIRECT' => Icons.arrow_outward_rounded,
      'REJECT' => Icons.block_rounded,
      _ => Icons.public_rounded,
    };
    final available =
        item is ParsedProxy ||
        item is ParsedProxyGroup ||
        name == 'DIRECT' ||
        name == 'REJECT';
    final selectable = context.read<ProxiesProvider>().canSelectGroup(group);
    final label = item is ParsedProxy
        ? proxyRegionLabel(name)
        : (name: name, countryCode: null);
    return ProxyNodeTile(
      name: label.name,
      countryCode: label.countryCode,
      subtitle: subtitle,
      selected: state.$1,
      selectable: selectable,
      onPressed: state.$2 || !available || !selectable
          ? null
          : () =>
                context.read<ProxiesProvider>().selectProxyInGroup(group, name),
      icon: icon,
      failed: latency != null && !latency.isSuccess,
      latency: !measurable
          ? null
          : latency == null
          ? l10n?.notTested ?? 'Not tested'
          : latency.isSuccess
          ? '${latency.latencyMs} ms'
          : l10n?.failed ?? 'Failed',
    );
  }
}

class _EngineNotice extends StatelessWidget {
  const _EngineNotice();
  @override
  Widget build(BuildContext context) {
    final ready = context.select<ProxiesProvider, bool>(
      (p) => p.canTestLatency,
    );
    if (ready) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline_rounded,
          size: 18,
          color: colors.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            AppLocalizations.of(context)?.proxyPreviewNotice ?? 'Selections are saved for the next connection. Load the profile into the engine to test latency.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _GroupPanel extends StatelessWidget {
  const _GroupPanel({required this.groups, required this.selected});
  final List<ParsedProxyGroup> groups;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 0, 24),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: groups.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
                child: Text(
                  AppLocalizations.of(context)?.proxyGroups ?? 'Proxy groups',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              );
            }
            final group = groups[index - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                selected: group.name == selected,
                selectedTileColor: colors.secondaryContainer,
                selectedColor: colors.onSecondaryContainer,
                leading: Icon(_groupIcon(group.type), size: 20),
                title: Text(
                  group.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${group.proxies.length} ${AppLocalizations.of(context)?.nodes ?? 'nodes'}',
                ),
                onTap: () =>
                    context.read<ProxiesProvider>().selectGroup(group.name),
              ),
            );
          },
        ),
      ),
    );
  }
}
