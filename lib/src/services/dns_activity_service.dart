import 'dart:async';

import 'package:flutter/foundation.dart';

import '../rust/api.dart' as api;
import '../rust/types.dart';
import '../utils/app_lifecycle.dart';
import 'native_core_service.dart';

typedef DnsActivitySnapshot = ({
  DnsQuerySnapshot queries,
  RecursiveDnsStatus status,
});
typedef DnsActivityReader = Future<DnsActivitySnapshot?> Function(
  int offset,
  String query,
  String filter,
);

Future<DnsActivitySnapshot?> readDnsActivity(
  int offset,
  String query,
  String filter,
) async {
  if (!NativeCoreService.instance.isReady) return null;
  final queries = api.getDnsQueryWindow(
    offset: offset,
    query: query,
    filter: filter,
  );
  final status = api.getRecursiveDnsStatus();
  final values = await Future.wait<Object>([queries, status]);
  return (
    queries: values[0] as DnsQuerySnapshot,
    status: values[1] as RecursiveDnsStatus,
  );
}

/// Bounded snapshots only. Polling is scoped to a visible DNS panel, and pauses
/// with the application. Counts refer to retained events, not lifetime traffic.
class DnsActivityController extends ChangeNotifier {
  DnsActivityController({
    this.reader = readDnsActivity,
    this.clearer = api.clearDnsQueryEvents,
  }) {
    AppLifecycle.instance.active.addListener(_sync);
  }
  final DnsActivityReader reader;
  final Future<void> Function() clearer;
  List<DnsQueryEvent> records = const [];
  int offset = 0;
  int matched = 0;
  String _query = '';
  String _filter = 'all';
  int _requested = 0;
  Timer? _debounce;
  BigInt total = BigInt.zero;
  BigInt dropped = BigInt.zero;
  RecursiveDnsStatus? status;
  bool failed = false;
  bool loading = false;
  bool clearing = false;
  bool _visible = false;
  bool _disposed = false;
  bool _pending = false;
  int _generation = 0;
  Timer? _timer;

  // Calivene gives each snapshot fresh answer lists. Compare their contents
  // before replacing the visible rows or notifying the viewport.
  bool _sameRecords(List<DnsQueryEvent> events) {
    if (records.length != events.length) return false;
    for (var i = 0; i < records.length; i++) {
      final previous = records[i];
      final next = events[events.length - 1 - i];
      if (previous.id != next.id ||
          previous.completedAtMs != next.completedAtMs ||
          previous.domain != next.domain ||
          previous.queryType != next.queryType ||
          previous.path != next.path ||
          previous.outcome != next.outcome ||
          previous.fromCache != next.fromCache ||
          previous.stale != next.stale ||
          previous.elapsedUs != next.elapsedUs ||
          previous.truncated != next.truncated ||
          !listEquals(previous.answers, next.answers)) {
        return false;
      }
    }
    return true;
  }

  void setVisible(bool value) {
    if (_visible == value) return;
    _visible = value;
    _sync();
  }

  void select({int page = 0, String? query, String? filter}) {
    if (_disposed) return;
    _requested = page;
    _query = query?.trim() ?? _query;
    _filter = filter ?? _filter;
    _generation++;
    _pending = loading;
    _debounce?.cancel();
    if (query == null) {
      unawaited(refresh());
    } else {
      _debounce = Timer(const Duration(milliseconds: 180), refresh);
    }
  }

  void _sync() {
    _generation++;
    _pending = _visible && loading;
    _timer?.cancel();
    _debounce?.cancel();
    if (_visible && AppLifecycle.instance.isActive && !_disposed) {
      // Defer notification until the caller's current build has completed.
      _timer = Timer(Duration.zero, () {
        refresh();
        _timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
      });
    } else {
      // Native history remains available. A hidden panel owns no Dart copy.
      records = const [];
      offset = matched = _requested = 0;
      status = null;
      total = BigInt.zero;
      dropped = BigInt.zero;
      final generation = _generation;
      scheduleMicrotask(() {
        if (!_disposed && generation == _generation) notifyListeners();
      });
    }
  }

  Future<void> refresh() async {
    if (_disposed ||
        !_visible ||
        !AppLifecycle.instance.isActive ||
        loading ||
        clearing) {
      return;
    }
    final generation = _generation;
    loading = true;
    _pending = false;
    var changed = false;
    try {
      final value = await reader(_requested, _query, _filter);
      if (_disposed || generation != _generation) return;
      final nextTotal = value?.queries.total ?? BigInt.zero;
      final nextDropped = value?.queries.dropped ?? BigInt.zero;
      final events = value?.queries.events ?? const <DnsQueryEvent>[];
      final nextOffset = value?.queries.offset ?? 0;
      final nextMatched = value?.queries.matched ?? 0;
      changed =
          failed ||
          offset != nextOffset ||
          matched != nextMatched ||
          total != nextTotal ||
          dropped != nextDropped ||
          status != value?.status;
      if (!_sameRecords(events)) {
        records = List.unmodifiable(events.reversed.take(20));
        changed = true;
      }
      total = nextTotal;
      offset = _requested = nextOffset;
      matched = nextMatched;
      dropped = nextDropped;
      status = value?.status;
      failed = false;
    } catch (_) {
      if (!_disposed && generation == _generation) {
        changed = !failed;
        failed = true;
      }
    } finally {
      loading = false;
      if (_pending && _debounce?.isActive != true) {
        unawaited(refresh());
      }
      if (changed && !_disposed && generation == _generation) notifyListeners();
    }
  }

  Future<void> clear() async {
    if (_disposed || clearing) return;
    _generation++;
    _pending = false;
    _debounce?.cancel();
    clearing = true;
    notifyListeners();
    try {
      await clearer();
      if (_disposed) return;
      records = const [];
      offset = matched = _requested = 0;
      total = BigInt.zero;
      dropped = BigInt.zero;
      failed = false;
    } catch (_) {
      if (!_disposed) failed = true;
    } finally {
      clearing = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _debounce?.cancel();
    records = const [];
    status = null;
    AppLifecycle.instance.active.removeListener(_sync);
    super.dispose();
  }
}
