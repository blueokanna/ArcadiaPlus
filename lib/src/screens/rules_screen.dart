import 'dart:async';

import '../widgets/page_insets.dart';

import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as native;
import 'package:arcadiaplus/src/rust/types.dart';
import 'package:arcadiaplus/src/services/ohos_vpn_client.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/navigation.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/responsive_utils.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

/// The rule table as the engine sees it: a page of configured rules with
/// their live hit counts, the conversion warnings that explain anything that
/// did not make it into the table, and the state of the rule sets backing
/// `RULE-SET`.
///
/// The hit counts are what make this screen diagnostic rather than decorative:
/// a rule that never fires, or one that fires for everything, is visible here
/// instead of being guessed at from the traffic that goes the wrong way.
///
/// It is a *paged* view on purpose. A profile can hold tens of thousands of
/// rules, and the old all-at-once load decoded every one of them on the UI
/// isolate. The snapshot and search live in Rust. Sliver children request
/// windows by absolute row index so scrolling backwards can refetch old rows.
class RulesScreen extends StatelessWidget {
  const RulesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // A replacement session may have the same row count but different rules.
    final session = PlatformUtils.isOHOS
        ? context.select<AppStateProvider, String?>((app) => app.vpnSession)
        : null;
    return _RuleTable(key: ValueKey(session));
  }
}

class _RuleTable extends StatefulWidget {
  const _RuleTable({super.key});

  @override
  State<_RuleTable> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<_RuleTable> {
  late final AppStateProvider _app;
  late Future<OhosVpnClient?> _source;

  Future<RuleWindowDto> _window({
    required int offset,
    required bool refresh,
    String needle = '',
  }) async {
    final client = await _source;
    if (!mounted) throw StateError('Rule viewer closed');
    if (needle.isNotEmpty) {
      final search = client?.ruleMatches ?? native.getRuleMatches;
      return search(
        needle: needle,
        offset: offset,
        limit: _pageSize,
        refresh: refresh,
      );
    }
    final read = client?.ruleWindow ?? native.getRulesWindow;
    return read(offset: offset, limit: _pageSize, refresh: refresh);
  }

  static const int _pageSize = 20;
  final _windows = <int, Future<RuleWindowDto>>{};

  /// How long a search waits for the keyboard to settle before it runs. The
  /// scan itself is cheap; the debounce is for the keystrokes.
  static const Duration _searchDebounceDelay = Duration(milliseconds: 300);

  /// How often the first page re-reads the engine while this screen is open.
  /// Hit counts move with traffic, the top of the table is what a reader
  /// watches, and re-reading only it keeps the cost bounded.
  static const Duration _topPageRefresh = Duration(seconds: 5);

  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  Timer? _topPageTimer;
  bool _pageVisible = false;

  List<RuleDto> _rules = const [];
  int _total = 0;
  BigInt _totalMatches = BigInt.zero;
  bool _loading = true;
  bool _refreshingHead = false;
  int _generation = 0;
  String? _error;

  String _query = '';
  List<RuleDto> _searchResults = const [];
  int _searchMatched = 0;
  bool _searching = false;
  bool _searchFailed = false;
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppStateProvider>()..retainRuleView();
    _loadFirstPage(refresh: false);
    AppLifecycle.instance.visible.addListener(_syncTopPageTimer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _syncTopPageTimer();
  }

  bool get _pollingVisible => _pageVisible && AppLifecycle.instance.isVisible;

  void _syncTopPageTimer() {
    if (_pollingVisible) {
      _topPageTimer ??= Timer.periodic(
        _topPageRefresh,
        (_) => _refreshTopPage(),
      );
    } else {
      _topPageTimer?.cancel();
      _topPageTimer = null;
      _windows.clear();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _topPageTimer?.cancel();
    AppLifecycle.instance.visible.removeListener(_syncTopPageTimer);
    _searchController.dispose();
    _app.releaseRuleView();
    super.dispose();
  }

  Future<void> _loadFirstPage({required bool refresh}) async {
    final generation = ++_generation;
    _windows.clear();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _source = _app.prepareRuleSource();
      final window = await _window(offset: 0, refresh: refresh);
      if (!mounted || generation != _generation) return;
      setState(() {
        _rules = List.of(window.rules);
        _total = window.total;
        _totalMatches = window.totalMatches;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  /// Re-reads the rows currently at the top of the table, quietly.
  ///
  /// Quiet because this runs on a timer: a page of the table has no loading
  /// state to show, and the refresh either replaces the top rows or leaves
  /// what is there. Failures are logged rather than surfaced — the next
  /// visible action (scrolling, refreshing, searching) reports them properly.
  Future<void> _refreshTopPage() async {
    if (!mounted || !_pollingVisible) return;
    if (_query.isNotEmpty || _loading || _refreshingHead || _error != null) {
      return;
    }
    final generation = _generation;
    _refreshingHead = true;
    try {
      final window = await _window(offset: 0, refresh: false);
      if (!mounted ||
          !_pollingVisible ||
          generation != _generation ||
          _query.isNotEmpty) {
        return;
      }
      // Status polling must not copy every page already read by scrolling.
      var reset = _total != window.total || _rules.length < window.rules.length;
      var changed = reset || _totalMatches != window.totalMatches;
      for (var i = 0; !reset && i < window.rules.length; i++) {
        final old = _rules[i];
        final next = window.rules[i];
        if (old == next) continue;
        changed = true;
        reset =
            old.ruleType != next.ruleType ||
            old.outbound != next.outbound ||
            old.payload != next.payload;
      }
      if (!changed && _windows.isEmpty) return;
      setState(() {
        _windows.clear();
        _total = window.total;
        _totalMatches = window.totalMatches;
        if (reset) {
          _generation++;
          _rules = List.of(window.rules);
        } else {
          _rules.setAll(0, window.rules);
        }
      });
    } catch (error) {
      debugPrint('Failed to refresh the rule table: $error');
    } finally {
      _refreshingHead = false;
    }
  }

  Future<RuleWindowDto> _rowsAt(int offset) {
    final cached = _windows.remove(offset);
    if (_windows.length >= 3) _windows.remove(_windows.keys.first);
    return _windows[offset] =
        cached ?? _window(offset: offset, refresh: false, needle: _query);
  }

  void _onSearchChanged(String value) {
    _searchGeneration++;
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDelay, () => _runSearch(value));
  }

  Future<void> _runSearch(String value, {bool refresh = false}) async {
    final generation = ++_searchGeneration;
    final needle = value.trim();
    if (needle.isEmpty) {
      if (!mounted) return;
      setState(() {
        _windows.clear();
        _query = '';
        _searchResults = const [];
        _searchMatched = 0;
        _searching = false;
        _searchFailed = false;
      });
      return;
    }

    setState(() {
      _windows.clear();
      _query = needle;
      _searchResults = const [];
      _searchMatched = 0;
      _searching = true;
      _searchFailed = false;
    });
    try {
      final result = await _window(offset: 0, refresh: refresh, needle: needle);
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _searchResults = result.rules;
        _searchMatched = result.total;
        _searching = false;
        _searchFailed = false;
      });
    } catch (error) {
      if (!mounted || generation != _searchGeneration) return;
      debugPrint('Rule search failed: $error');
      // An empty result list and a failed scan look identical in the table, so
      // the failure is stated rather than shown as "no match".
      setState(() {
        _searchResults = const [];
        _searchMatched = 0;
        _searching = false;
        _searchFailed = true;
      });
    }
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    _runSearch('');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final spacing = ResponsiveUtils.getSpacing(context);
    final radius = ResponsiveUtils.getBorderRadius(context);
    final padding = ResponsiveUtils.getCardPadding(context);

    // Narrow subscriptions on purpose: this provider notifies for every
    // traffic sample, and none of those move a warning or a rule set.
    final warnings = context.select<AppStateProvider, List<String>>(
      (appState) => appState.configWarnings,
    );
    final report = context.select<AppStateProvider, RuleProviderReport>(
      (appState) => appState.ruleSetReport,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.rulesTitle ?? 'Rules'),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
        actions: [
          IconButton.filledTonal(
            tooltip: MaterialLocalizations.of(context)
                .refreshIndicatorSemanticLabel,
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _refreshTable,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshTable,
        child: CustomScrollView(
          // Flutter OHOS 3.41 exposes the pixel cache extent through this API.
          // ignore: deprecated_member_use
          cacheExtent: 120,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                padding.left,
                padding.top,
                padding.right,
                0,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  Text(
                    l10n?.rulesSubtitle ??
                        'Evaluated top to bottom; the first match decides the '
                            'outbound',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(height: spacing * 1.5),
                  _summaryRow(context, report),
                  SizedBox(height: spacing * 1.5),
                ]),
              ),
            ),
            _diagnosticSection(
              context,
              padding: padding,
              title: l10n?.rulesWarningsTitle ?? 'Conversion warnings',
              icon: warnings.isEmpty
                  ? Icons.check_circle_outline
                  : Icons.warning_amber_rounded,
              warning: warnings.isNotEmpty,
              count: warnings.length,
              empty:
                  l10n?.rulesWarningsEmpty ??
                  'Nothing was dropped or rewritten',
              row: (_, index) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '• ${warnings[index]}',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            _diagnosticSection(
              context,
              padding: padding,
              title: l10n?.rulesSummaryRuleSets ?? 'Rule sets',
              icon: Icons.folder_open_outlined,
              count: report.states.length,
              empty:
                  l10n?.rulesRuleSetsEmpty ??
                  'This profile declares no rule sets',
              row: (context, index) =>
                  _ruleSetRow(context, report.states[index], l10n),
            ),
            SliverPadding(
              padding: EdgeInsets.only(
                left: padding.left,
                right: padding.right,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _searchField(context, l10n),
                  const SizedBox(height: 8),
                  _statusBanner(context, l10n),
                ]),
              ),
            ),
            _ruleSliver(context, padding, radius),
            SliverToBoxAdapter(
              child: SizedBox(
                height: spacing * 2 + PageInsets.bottomOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The refresh action: re-runs the search when one is active, and re-reads
  /// the table from the engine otherwise.
  Future<void> _refreshTable() async {
    if (_query.isNotEmpty) {
      await _runSearch(_query, refresh: true);
      return;
    }
    await _loadFirstPage(refresh: true);
  }

  Widget _searchField(BuildContext context, AppLocalizations? l10n) {
    return SearchBar(
      controller: _searchController,
      onChanged: _onSearchChanged,
      textInputAction: TextInputAction.search,
      hintText: l10n?.rulesSearchHint ?? 'Search type, payload or outbound',
      leading: const Icon(Icons.search_rounded),
      trailing: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _searchController,
          builder: (context, value, _) => value.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: MaterialLocalizations.of(context)
                      .deleteButtonTooltip,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _clearSearch,
                ),
        ),
      ],
    );
  }

  /// What the area under the search box says: the engine error, the search
  /// state, or nothing at all.
  Widget _statusBanner(BuildContext context, AppLocalizations? l10n) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    if (_error != null) {
      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n?.rulesEngineOff ??
                    'The engine is not running, so hit counts are unavailable',
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_searching) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (_query.isNotEmpty) {
      if (_searchFailed) {
        return Text(
          l10n?.rulesEngineOff ??
              'The engine is not running, so hit counts are unavailable',
          style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
        );
      }
      return Text(
        _searchMatched == 0
            ? (l10n?.rulesSearchEmpty ?? 'No rule matches that query')
            : (l10n?.rulesSearchSummary(_searchMatched, _searchMatched) ??
                  '$_searchMatched matches'),
        style: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      );
    }

    return const SizedBox.shrink();
  }

  /// The rows themselves: the search results while a query is active, the
  /// paged table otherwise, both through one lazily-built sliver.
  Widget _ruleSliver(BuildContext context, EdgeInsets padding, double radius) {
    final rules = _query.isEmpty ? _rules : _searchResults;
    final count = _query.isEmpty ? _total : _searchMatched;

    if (_loading && rules.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (rules.isEmpty) {
      if (_query.isNotEmpty || _error != null) {
        return const SliverToBoxAdapter(child: SizedBox.shrink());
      }
      final l10n = AppLocalizations.of(context);
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: Text(
              l10n?.rulesRulesEmpty ?? 'The engine has no rules loaded',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, 0),
      sliver: SliverList.separated(
        itemCount: count,
        itemBuilder: (context, index) {
          Widget buildRow(RuleDto row) => _ruleRow(
            context,
            row,
            _query.isEmpty ? index : null,
            radius,
            isFirst: index == 0,
            isLast: index == count - 1,
          );
          if (index < rules.length) return buildRow(rules[index]);
          final offset = index ~/ _pageSize * _pageSize;
          return FutureBuilder<RuleWindowDto>(
            key: ValueKey((_generation, _searchGeneration, index)),
            future: _rowsAt(offset),
            builder: (context, snapshot) {
              final page = snapshot.data;
              if (page != null &&
                  page.offset == offset &&
                  page.total == count &&
                  index - offset < page.rules.length) {
                return buildRow(page.rules[index - offset]);
              }
              if (snapshot.connectionState == ConnectionState.done) {
                return Center(
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .refreshIndicatorSemanticLabel,
                    icon: const Icon(Icons.refresh),
                    onPressed: _refreshTable,
                  ),
                );
              }
              return const SizedBox(
                height: 76,
                child: Center(child: LinearProgressIndicator()),
              );
            },
          );
        },
        separatorBuilder: (context, index) =>
            const Divider(height: 1, indent: 16, endIndent: 16),
      ),
    );
  }

  Widget _summaryRow(BuildContext context, RuleProviderReport report) {
    final l10n = AppLocalizations.of(context);
    final failed = report.failed.length;

    return Row(
      children: [
        Expanded(
          child: _summaryTile(
            context,
            icon: Icons.list_alt_outlined,
            label: l10n?.rulesSummaryRules ?? 'Rules',
            value: _error != null ? '—' : _total.toString(),
          ),
        ),
        SizedBox(width: ResponsiveUtils.getSpacing(context)),
        Expanded(
          child: _summaryTile(
            context,
            icon: Icons.bolt_outlined,
            label: l10n?.rulesSummaryHits ?? 'Matches',
            value: _error != null ? '—' : _totalMatches.toString(),
          ),
        ),
        SizedBox(width: ResponsiveUtils.getSpacing(context)),
        Expanded(
          child: _summaryTile(
            context,
            icon: Icons.folder_open_outlined,
            label: l10n?.rulesSummaryRuleSets ?? 'Rule sets',
            value: report.states.isEmpty
                ? '0'
                : '${report.states.length - failed}/${report.states.length}',
            accent: failed > 0,
          ),
        ),
      ],
    );
  }

  Widget _summaryTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    bool accent = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final radius = ResponsiveUtils.getBorderRadius(context);

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: accent
          ? colorScheme.errorContainer
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: 18,
              color: accent
                  ? colorScheme.onErrorContainer
                  : colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: textTheme.titleLarge?.copyWith(
                color: accent
                    ? colorScheme.onErrorContainer
                    : colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium?.copyWith(
                color: accent
                    ? colorScheme.onErrorContainer
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _diagnosticSection(
    BuildContext context, {
    required EdgeInsets padding,
    required String title,
    required IconData icon,
    required int count,
    required String empty,
    required IndexedWidgetBuilder row,
    bool warning = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SliverPadding(
      padding: EdgeInsets.only(
        left: padding.left,
        right: padding.right,
        bottom: ResponsiveUtils.getSpacing(context) * 1.5,
      ),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(
            ResponsiveUtils.getBorderRadius(context),
          ),
        ),
        sliver: SliverPadding(
          padding: const EdgeInsets.all(16),
          sliver: SliverList.builder(
            itemCount: count == 0 ? 2 : count + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: warning
                            ? colorScheme.tertiary
                            : colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(title, style: textTheme.titleSmall)),
                      Text('$count', style: textTheme.labelLarge),
                    ],
                  ),
                );
              }
              if (count != 0) return row(context, index - 1);
              return Text(
                empty,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _ruleSetRow(
    BuildContext context,
    RuleProviderState state,
    AppLocalizations? l10n,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final updated = state.updatedAt;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  state.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                state.ready ? Icons.check_circle_outline : Icons.error_outline,
                size: 16,
                color: state.ready ? colorScheme.primary : colorScheme.error,
              ),
              const SizedBox(width: 4),
              Text(
                state.ready
                    ? (l10n?.rulesReady ?? 'ready')
                    : (l10n?.rulesFailed ?? 'failed'),
                style: textTheme.labelSmall?.copyWith(
                  color: state.ready ? colorScheme.primary : colorScheme.error,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${l10n?.rulesBehavior ?? 'behavior'}: ${state.behavior} · '
            '${state.entries} ${l10n?.rulesEntries ?? 'entries'}'
            '${state.skipped > 0 ? ' · ${state.skipped} ${l10n?.rulesSkipped ?? 'skipped'}' : ''}'
            ' · ${l10n?.rulesUpdated ?? 'updated'}: '
            '${updated == null ? (l10n?.rulesNever ?? 'never') : _formatTime(updated)}',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                state.error!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }

  /// One row. [index] is null in search results, where the position in the
  /// table is not known and a made-up number would be a lie.
  Widget _ruleRow(
    BuildContext context,
    RuleDto rule,
    int? index,
    double radius, {
    required bool isFirst,
    required bool isLast,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final veil = theme.extension<WallpaperSurface>();
    final payload = rule.payload.isEmpty ? '—' : rule.payload;
    final hits = rule.matchedCount;

    return Material(
      color:
          veil?.veil(colorScheme.surfaceContainerLow) ??
          colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(isFirst ? radius : 0),
        bottom: Radius.circular(isLast ? radius : 0),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        dense: true,
        leading: SizedBox(
          width: 34,
          child: Text(
            index == null ? '·' : '#${index + 1}',
            style: textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                rule.ruleType.toUpperCase(),
                style: textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSecondaryContainer,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                payload,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium,
              ),
            ),
          ],
        ),
        subtitle: Text(
          '→ ${rule.outbound}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: Text(
          hits.toString(),
          style: textTheme.labelLarge?.copyWith(
            color: hits == BigInt.zero
                ? colorScheme.onSurfaceVariant
                : colorScheme.primary,
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}
