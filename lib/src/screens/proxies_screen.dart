import '../widgets/page_insets.dart';
import '../widgets/fluid_page.dart';
import '../widgets/region_flag.dart';
import '../widgets/material_press.dart';
import '../widgets/layout_picker.dart';
import '../providers/layout_preferences.dart';
import '../theme/app_shapes.dart';
import '../utils/animation_utils.dart';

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
  final _searchController = TextEditingController();
  String get _query => _searchController.text.trim().toLowerCase();
  ProxiesProvider? _pageState;

  @override
  void initState() {
    super.initState();
    _pageState = context.read<ProxiesProvider>();
    _pageState!.retainView();
    _searchController.text = _pageState!.searchQuery;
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
    _pageState
      ?..searchQuery = _searchController.text
      ..releaseView();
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
    final layout = context.select<LayoutPreferences?, ViewLayout>(
      (preferences) =>
          preferences?.layout(LayoutPage.proxies) ?? ViewLayout.automatic,
    );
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
                              const LayoutPicker(
                                page: LayoutPage.proxies,
                                toolbar: true,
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
                                    onSelected: (selected) {
                                      if (!selected) return;
                                      AnimationUtils.selectionHaptic();
                                      provider.selectGroup(candidate.name);
                                    },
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
                                if (provider.canSelectGroup(group.name))
                                  _LowestLatency(group: group.name),
                              ],
                            ),
                          ),
                        ),
                        _NodeGrid(group: group, layout: layout, query: _query),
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

String _failureLabel(BuildContext context, LatencyResult result) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return switch (result.error) {
    'timeout' => AppLocalizations.of(context)?.timeout ?? 'Timeout',
    'certificate' => zh ? '证书验证失败' : 'Invalid certificate',
    'tls' => zh ? 'TLS 握手失败' : 'TLS handshake',
    'dns' => zh ? 'DNS 解析失败' : 'DNS lookup',
    'authentication' => zh ? '认证失败' : 'Authentication',
    'refused' => zh ? '连接被拒绝' : 'Refused',
    'unreachable' => zh ? '网络不可达' : 'Unreachable',
    final String s when RegExp(r'^HTTP [1-5]\d\d$').hasMatch(s) => s,
    _ => AppLocalizations.of(context)?.failed ?? 'Failed',
  };
}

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
    return Semantics(
      liveRegion: true,
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          if (result != null)
            LatencyBadge(
              text: result.isSuccess
                  ? '${result.latencyMs} ms'
                  : _failureLabel(context, result),
              milliseconds: result.latencyMs,
              failed: !result.isSuccess,
            ),
        ],
      ),
    );
  }
}

class _LowestLatency extends StatelessWidget {
  const _LowestLatency({required this.group});
  final String group;

  @override
  Widget build(BuildContext context) {
    final (best, selected, pending) = context
        .select<ProxiesProvider, (LatencyResult?, String?, bool)>(
          (p) => (
            p.lowestLatency,
            p.getSelectedProxyForGroup(group),
            p.isSelecting(group),
          ),
        );
    if (best == null) return const SizedBox.shrink();
    final active = selected == best.proxyName;
    final l10n = AppLocalizations.of(context);
    return TextButton.icon(
      key: const ValueKey('lowest-latency'),
      icon: Icon(active ? Icons.check_rounded : Icons.bolt_rounded),
      label: Text(
        '${l10n?.lowestLatency ?? 'Lowest latency'} · ${best.proxyName} · ${best.latencyMs} ms',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onPressed: active || pending
          ? null
          : () => context.read<ProxiesProvider>().selectProxyInGroup(
              group,
              best.proxyName,
            ),
    );
  }
}

class _TestButton extends StatelessWidget {
  const _TestButton();
  @override
  Widget build(BuildContext context) {
    final (testing, available) = context.select<ProxiesProvider, (bool, bool)>(
      (p) => (p.isTesting, p.canRequestLatency),
    );
    final l10n = AppLocalizations.of(context);
    final enabled = !testing && available;
    return MaterialPress(
      enabled: enabled,
      builder: (states, _) => FilledButton.tonalIcon(
        statesController: states,
        style: FilledButton.styleFrom(shape: AppShapes.largeControl),
        onPressed: enabled
            ? context.read<ProxiesProvider>().testAllLatencies
            : null,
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
      ),
    );
  }
}

class _NodeGrid extends StatelessWidget {
  const _NodeGrid({
    required this.group,
    required this.layout,
    required this.query,
  });
  final String query;
  final ViewLayout layout;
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
          final width = constraints.crossAxisExtent;
          final minCell = layout == ViewLayout.grid
              ? 140 * scale.clamp(1, 1.12)
              : 188 * scale.clamp(1, 2);
          final capacity = ((width + 12) / (minCell + 12)).floor().clamp(1, 4);
          final columns = layout == ViewLayout.list ? 1 : capacity;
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
              key: ValueKey((group.name, name, index)),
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
              mainAxisExtent: 66 + 83 * scale,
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
    final (measurable, canRequest, probing) = context
        .select<ProxiesProvider, (bool, bool, bool)>(
          (provider) => (
            provider.supportsProbe(name),
            provider.canRequestLatency,
            provider.isProbing(name),
          ),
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
      onLongPress: measurable && canRequest && !probing
          ? () => context.read<ProxiesProvider>().testLatency(name)
          : null,
      testActionLabel: l10n?.latencyTest ?? 'Latency test',
      probing: probing,
      milliseconds: probing ? null : latency?.latencyMs,
      failed: !probing && latency != null && !latency.isSuccess,
      latency: !measurable
          ? null
          : probing
          ? l10n?.loading ?? 'Testing…'
          : latency == null
          ? l10n?.notTested ?? 'Not tested'
          : latency.isSuccess
          ? '${latency.latencyMs} ms'
          : _failureLabel(context, latency),
    );
  }
}

class _EngineNotice extends StatelessWidget {
  const _EngineNotice();
  @override
  Widget build(BuildContext context) {
    final (ready, available) = context.select<ProxiesProvider, (bool, bool)>(
      (p) => (p.canTestLatency, p.canRequestLatency && p.hasProbeTargets),
    );
    if (ready || !available) return const SizedBox.shrink();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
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
            zh ? '可在服务停止时测速。长按单个节点可单独测试。' : 'Latency tests work while the service is stopped. Touch and hold a node to test it individually.',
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
                onTap: group.name == selected
                    ? null
                    : () {
                        AnimationUtils.selectionHaptic();
                        context.read<ProxiesProvider>().selectGroup(group.name);
                      },
              ),
            );
          },
        ),
      ),
    );
  }
}
