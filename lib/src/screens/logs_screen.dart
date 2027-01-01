import 'package:arcadiaplus/src/theme/app_typography.dart';

import 'dart:async';

import '../widgets/page_insets.dart';
import '../widgets/page_menu.dart';
import '../widgets/diagnostic_pager.dart';
import '../theme/app_motion.dart';

import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/services/log_source.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key, this.source = const NativeLogSource()});
  final LogSource source;

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  List<String> _logs = [];
  bool _isLoading = true;
  bool _reading = false;
  bool _manualRefreshPending = false;
  bool _busy = false;
  int _epoch = 0;
  bool _autoRefresh = true;
  bool _pageVisible = false;
  Timer? _refreshTimer;
  final ScrollController _scrollController = ScrollController();
  String _filterLevel = 'all';

  int _offset = 0;
  int _total = 0;
  bool _pendingPage = false;

  /// How often the log buffer is re-read while the screen is visible.
  static const Duration _refreshInterval = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    AppLifecycle.instance.active.addListener(_syncAutoRefresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _syncAutoRefresh();
  }

  @override
  void dispose() {
    AppLifecycle.instance.active.removeListener(_syncAutoRefresh);
    _refreshTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncAutoRefresh() {
    if (_pageVisible && _autoRefresh && AppLifecycle.instance.isActive) {
      if (_refreshTimer != null) return;
      _refreshTimer = Timer.periodic(_refreshInterval, (_) {
        if (mounted && _offset == 0) _loadLogs(scrollToBottom: false);
      });
      unawaited(_loadLogs(scrollToBottom: _isLoading));
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  void _showPage(int offset, {String? filter}) {
    if (_busy) return;
    setState(() {
      _filterLevel = filter ?? _filterLevel;
      _offset = offset;
      _logs = const [];
      _isLoading = true;
    });
    if (_reading) {
      _pendingPage = true;
    } else {
      unawaited(_loadLogs());
    }
  }

  void _feedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadLogs({
    bool scrollToBottom = true,
    bool manual = false,
  }) async {
    if (_busy) return;
    if (_reading) {
      if (manual) {
        _manualRefreshPending = true;
        setState(() => _busy = true);
      }
      return;
    }
    final epoch = _epoch;
    _reading = true;
    if (manual) setState(() => _busy = true);
    try {
      final page = await widget.source.window(_offset, _filterLevel);
      if (!mounted || epoch != _epoch || _pendingPage) return;
      if (page.total != _total ||
          page.offset != _offset ||
          !listEquals(page.lines, _logs)) {
        setState(() {
          _logs = page.lines;
          _total = page.total;
          _offset = page.offset;
        });
      }
      if (manual) {
        _feedback(
          Localizations.localeOf(context).languageCode == 'zh'
              ? '\u65e5\u5fd7\u5df2\u5237\u65b0'
              : 'Logs refreshed',
        );
      }
      if (scrollToBottom) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            if (MediaQuery.disableAnimationsOf(context)) {
              _scrollController.jumpTo(
                _scrollController.position.maxScrollExtent,
              );
            } else {
              _scrollController.animateTo(
                _scrollController.position.maxScrollExtent,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
              );
            }
          }
        });
      }
    } catch (error) {
      if (mounted && epoch == _epoch) _feedback(error.toString());
    } finally {
      _reading = false;
      if (mounted && epoch == _epoch) {
        if (_isLoading || _busy) {
          setState(() {
            _isLoading = false;
            _busy = false;
          });
        }
        if (_pendingPage) {
          _pendingPage = false;
          unawaited(_loadLogs());
        } else if (_manualRefreshPending) {
          _manualRefreshPending = false;
          unawaited(_loadLogs(manual: true));
        }
      }
    }
  }

  Future<void> _clearLogs() async {
    if (_busy) return;
    final epoch = ++_epoch;
    _pendingPage = _manualRefreshPending = false;
    setState(() => _busy = true);
    try {
      await widget.source.clear();
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _offset = _total = 0;
        _logs = const [];
      });
      _feedback(
        Localizations.localeOf(context).languageCode == 'zh'
            ? '\u65e5\u5fd7\u5df2\u6e05\u9664'
            : 'Logs cleared',
      );
    } catch (error) {
      if (mounted && epoch == _epoch) _feedback(error.toString());
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() {
          _isLoading = false;
          _busy = false;
        });
      }
    }
  }

  Color _getLogColor(String log, ColorScheme colorScheme) {
    final upperLog = log.toUpperCase();
    if (upperLog.contains('[ERROR]') || upperLog.contains('ERROR')) {
      return colorScheme.error;
    } else if (upperLog.contains('[WARN]') || upperLog.contains('WARN')) {
      return colorScheme.tertiary;
    } else if (upperLog.contains('[INFO]') || upperLog.contains('INFO')) {
      return colorScheme.primary;
    } else if (upperLog.contains('[DEBUG]') || upperLog.contains('DEBUG')) {
      return colorScheme.tertiary;
    }
    return colorScheme.onSurface;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final filteredLogs = _logs;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n?.logs ?? 'Logs',
          style: textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          // Filter dropdown
          PageMenu(
            builder: (context, toggle, _) => IconButton(
              onPressed: toggle,
              icon: const Icon(Icons.filter_list),
              tooltip: Localizations.localeOf(context).languageCode == 'zh'
                  ? '过滤日志'
                  : 'Filter logs',
            ),
            items: [
              for (final (value, label, color) in [
                ('all', 'All', colorScheme.onSurface),
                ('error', 'ERROR', colorScheme.error),
                ('warn', 'WARN+', colorScheme.tertiary),
                ('info', 'INFO+', colorScheme.primary),
              ])
                Semantics(
                  selected: _filterLevel == value,
                  child: MenuItemButton(
                    onPressed: _busy ? null : () => _showPage(0, filter: value),
                    leadingIcon: SizedBox(
                      width: 18,
                      child: _filterLevel == value
                          ? const Icon(Icons.check, size: 18)
                          : null,
                    ),
                    child: Text(label, style: TextStyle(color: color)),
                  ),
                ),
            ],
          ),
          // Auto refresh toggle
          IconButton(
            icon: Icon(_autoRefresh ? Icons.sync : Icons.sync_disabled),
            tooltip: _autoRefresh ? 'Auto Refresh: On' : 'Auto Refresh: Off',
            onPressed: () {
              setState(() {
                _autoRefresh = !_autoRefresh;
              });
              _syncAutoRefresh();
            },
          ),
          // Manual refresh
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: l10n?.refresh ?? 'Refresh',
            onPressed: _busy ? null : () => _loadLogs(manual: true),
          ),
          // Clear logs
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: l10n?.clearLogs ?? 'Clear Logs',
            onPressed: _busy ? null : _clearLogs,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_busy) const LinearProgressIndicator(),
                // Status bar
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  color: colorScheme.surfaceContainerLow,
                  child: Row(
                    children: [
                      Icon(
                        _autoRefresh
                            ? Icons.fiber_manual_record
                            : Icons.pause_circle_outline,
                        size: 12,
                        color: _autoRefresh
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$_total ${l10n?.logEntries ?? 'log entries'}',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      if (Platform.isAndroid || PlatformUtils.isOHOS)
                        Text(
                          'VPN Mode',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
                DiagnosticPager(
                  offset: _offset,
                  total: _total,
                  newestLast: true,
                  onChange: _showPage,
                ),
                // Log list
                Expanded(
                  child: filteredLogs.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.description_outlined,
                                size: 64,
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                l10n?.noLogs ?? 'No logs available',
                                style: textTheme.bodyLarge?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          physics: PlatformUtils.getScrollPhysics(),
                          padding: PageInsets.scroll(
                            context,
                            const EdgeInsets.fromLTRB(8, 8, 8, 72),
                          ),
                          itemCount: filteredLogs.length,
                          itemBuilder: (context, index) {
                            final log = filteredLogs[index];
                            return Container(
                              margin: const EdgeInsets.symmetric(vertical: 2),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: SelectableText(
                                log,
                                style: textTheme.bodySmall?.copyWith(
                                  fontFamily: AppTypography.codeFamily,
                                  color: _getLogColor(log, colorScheme),
                                  height: 1.4,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: Padding(
        padding: EdgeInsets.only(bottom: PageInsets.bottomOf(context)),
        child: FloatingActionButton.small(
          onPressed: () {
            if (_offset > 0) {
              _showPage(0);
              return;
            }
            if (_scrollController.hasClients) {
              _scrollController.animateTo(
                _scrollController.position.maxScrollExtent,
                duration: AppMotion.duration(context),
                curve: Curves.easeOut,
              );
            }
          },
          tooltip: 'Scroll to bottom',
          child: const Icon(Icons.arrow_downward),
        ),
      ),
    );
  }
}
