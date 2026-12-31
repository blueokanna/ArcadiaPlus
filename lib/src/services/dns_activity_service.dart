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
typedef DnsActivityReader = Future<DnsActivitySnapshot?> Function();

Future<DnsActivitySnapshot?> readDnsActivity() async {
  if (!NativeCoreService.instance.isReady) return null;
  final queries = api.getDnsQueryEvents();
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
  BigInt total = BigInt.zero;
  BigInt dropped = BigInt.zero;
  RecursiveDnsStatus? status;
  bool failed = false;
  bool loading = false;
  bool clearing = false;
  bool _visible = false;
  bool _disposed = false;
  int _generation = 0;
  Timer? _timer;

  // Calivene gives each snapshot fresh answer lists. Compare their contents
  // before replacing the visible rows or notifying the viewport.
  bool _sameRecords(List<DnsQueryEvent> events) {
    if (records.length != events.length.clamp(0, 80)) return false;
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

  void _sync() {
    _generation++;
    _timer?.cancel();
    if (_visible && AppLifecycle.instance.isActive && !_disposed) {
      // Defer notification until the caller's current build has completed.
      _timer = Timer(Duration.zero, () {
        refresh();
        _timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
      });
    } else {
      // Native history remains available. A hidden panel owns no Dart copy.
      records = const [];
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
    var changed = false;
    try {
      final value = await reader();
      if (_disposed || generation != _generation) return;
      final nextTotal = value?.queries.total ?? BigInt.zero;
      final nextDropped = value?.queries.dropped ?? BigInt.zero;
      final events = value?.queries.events ?? const <DnsQueryEvent>[];
      changed =
          failed ||
          total != nextTotal ||
          dropped != nextDropped ||
          status != value?.status;
      if (!_sameRecords(events)) {
        records = List.unmodifiable(events.reversed.take(80));
        changed = true;
      }
      total = nextTotal;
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
      if (changed && !_disposed && generation == _generation) notifyListeners();
    }
  }

  Future<void> clear() async {
    if (_disposed || clearing) return;
    _generation++;
    clearing = true;
    notifyListeners();
    try {
      await clearer();
      if (_disposed) return;
      records = const [];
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
    records = const [];
    status = null;
    AppLifecycle.instance.active.removeListener(_sync);
    super.dispose();
  }
}
