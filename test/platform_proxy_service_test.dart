import 'package:flutter_test/flutter_test.dart';

import 'package:arcadiaplus/src/services/android_root_session.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';

void main() {
  group('Android VPN snapshot', () {
    test('a stopped or starting VPN discards any stale descriptor', () {
      final status = decodeAndroidVpnSnapshot({
        'isRunning': false,
        'session': 7,
        'fd': 12,
        'fingerprint': 'old',
        'protectDns': true,
      });
      expect(status.fd, -1);
      expect(status.session, 7);
      expect(status.fingerprint, isNull);
      expect(status.protectDns, isFalse);
    });

    test('a confirmed descriptor and fingerprint belong to one snapshot', () {
      final status = decodeAndroidVpnSnapshot({
        'isRunning': true,
        'session': 8,
        'fd': 0,
        'fingerprint': 'live',
        'protectDns': true,
      });
      expect(status.fd, 0);
      expect(status.session, 8);
      expect(status.fingerprint, 'live');
      expect(status.protectDns, isTrue);
      expect(
        decodeAndroidVpnSnapshot({
          'isRunning': true,
          'session': 9,
          'fd': 14,
          'protectDns': false,
        }).fd,
        14,
      );
    });

    test('an incomplete reply cannot masquerade as a disconnection', () {
      for (final value in [
        null,
        {},
        {'fd': 5},
        {'isRunning': true},
        {'isRunning': false},
        {'isRunning': false, 'session': -1},
        {'isRunning': true, 'fd': 8, 'protectDns': true},
        {'isRunning': true, 'session': 0, 'fd': 8, 'protectDns': true},
        {'isRunning': true, 'session': 1, 'fd': -1, 'protectDns': false},
        {'isRunning': true, 'session': 1, 'fd': 1.5, 'protectDns': false},
        {'isRunning': true, 'session': 1, 'fd': 8},
        {
          'isRunning': true,
          'session': 1,
          'fd': 8,
          'protectDns': true,
          'fingerprint': false,
        },
      ]) {
        expect(() => decodeAndroidVpnSnapshot(value), throwsFormatException);
      }
    });

    test(
      'late replies cannot stop a new session or revive a previous descriptor',
      () {
        final state = AndroidVpnState();
        const first = (session: 1, fd: 0, fingerprint: 'a', protectDns: true);
        expect(state.accept(0, -1), isTrue);
        expect(state.accept(1, 0), isTrue);
        expect(state.matches(first), isTrue);
        expect(state.accept(1, 2), isFalse);
        expect(state.accept(1, -1), isTrue);
        expect(state.accept(1, 0), isFalse);
        expect(state.accept(2, 0), isTrue);
        expect(state.accept(1, -1), isFalse);
        expect(state.accept(1, 0), isFalse);
        expect(state.matches(first), isFalse);
        expect(state.session, 2);
        expect(state.fd, 0);
        expect(state.accept(2, 0), isTrue);
        expect(state.accept(3, -1), isTrue);
        expect(state.accept(3, 0), isFalse);
      },
    );
  });

  group('Android capture transitions', () {
    const idle = {'ready': true, 'active': false, 'cleanupPending': false};
    const running = {'ready': true, 'active': true, 'cleanupPending': false};
    const pending = {'ready': false, 'active': false, 'cleanupPending': true};
    late AndroidRootSession session;
    late List<String> calls;
    late RootStatus? Function(String) reply;

    setUp(() {
      calls = [];
      reply = (method) => switch (method) {
        'rootCapability' || 'stopRootBackend' => idle,
        'startRootBackend' => running,
        _ => throw StateError(method),
      };
      session = AndroidRootSession((method, {protectDns = false}) async {
        calls.add(method);
        return reply(method);
      }, () {});
    });

    Future<bool> switchMode(
      bool enabled, {
      bool vpn = true,
      bool engine = true,
    }) => session.setEnabled(
      enabled,
      vpnEnabled: vpn,
      engineRunning: () async => engine,
      stopVpn: () async {
        calls.add('stopVpn');
        expect(session.handlesVpnDisconnect, isTrue);
        return true;
      },
      restoreVpn: () async {
        calls.add('restoreVpn');
        return true;
      },
    );

    test('denied authorization keeps the VPN and the switch hidden', () async {
      reply = (_) => {...idle, 'ready': false};
      expect(await switchMode(true), isFalse);
      expect(calls, ['rootCapability']);
      expect(session.ready, isFalse);
      expect(session.requested, isFalse);
      expect(session.handlesVpnDisconnect, isFalse);
    });

    test(
      'strict root transition requires a protected native acknowledgement',
      () async {
        session.requested = true;
        expect(await session.start(protectDns: true), isFalse);
        expect(calls, ['startRootBackend', 'stopRootBackend']);
        expect(session.hasResources, isFalse);
        reply = (_) => {...running, 'ebpf': true, 'protectDns': true};
        session.requested = true;
        expect(await session.start(protectDns: true), isTrue);
        expect(session.protectedDns, isTrue);
        expect(session.ebpf, isTrue);
      },
    );

    test('revocation after opening settings keeps the working VPN', () async {
      await session.refresh();
      expect(session.ready, isTrue);
      reply = (_) => {...idle, 'ready': false};
      expect(await switchMode(true), isFalse);
      expect(calls, ['rootCapability', 'rootCapability']);
      expect(session.ready, isFalse);
    });

    test(
      'idle opt-in rechecks authorization before deferring capture',
      () async {
        await session.refresh();
        reply = (_) => {...idle, 'ready': false};
        expect(await switchMode(true, vpn: false, engine: false), isFalse);
        expect(calls, ['rootCapability', 'rootCapability']);
        expect(session.requested, isFalse);
        expect(session.ready, isFalse);
      },
    );

    test('ordinary VPN startup and shutdown do not probe root', () async {
      reply = (method) => method == 'rootStatus'
          ? {...idle, 'ready': false}
          : throw StateError(method);
      expect(await session.adopt(), isFalse);
      expect(await session.stop(), isTrue);
      expect(await session.start(), isFalse);
      expect(calls, ['rootStatus']);
    });

    test('an unavailable root channel permits ordinary VPN adoption', () async {
      reply = (_) => throw StateError('channel disconnected');
      expect(await session.adopt(), isFalse);
      expect(session.ready, isFalse);
      expect(session.handlesVpnDisconnect, isFalse);
      reply = (_) => idle;
      expect(await session.adopt(), isFalse);
      expect(session.ready, isFalse);
    });

    test('a missing status cannot forget a running capture', () async {
      reply = (_) => running;
      expect(await session.adopt(), isTrue);
      reply = (_) => null;
      expect(await session.adopt(), isTrue);
      expect(session.cleanupPending, isTrue);
      await session.refresh();
      expect(calls, ['rootStatus', 'rootStatus']);
      expect(session.handlesVpnDisconnect, isTrue);
    });

    test('confirmed native cleanup clears stale capture on reattach', () async {
      reply = (_) => running;
      expect(await session.adopt(), isTrue);
      reply = (_) => idle;
      expect(await session.adopt(), isFalse);
      expect(session.requested, isTrue);
      expect(session.handlesVpnDisconnect, isFalse);
    });

    test('denied root on relaunch preserves the saved preference', () async {
      session.requested = true;
      reply = (_) => {...idle, 'ready': false};
      expect(await session.start(), isFalse);
      expect(session.requested, isTrue);
      expect(session.hasResources, isFalse);
      reply = (_) => running;
      expect(await session.start(), isTrue);
    });

    test('a late VPN stop notification leaves root capture running', () async {
      expect(await switchMode(true), isTrue);
      expect(session.handlesVpnDisconnect, isTrue);
      expect(await switchMode(false, vpn: false), isTrue);
      expect(session.handlesVpnDisconnect, isFalse);
      expect(calls, [
        'rootCapability',
        'stopVpn',
        'startRootBackend',
        'stopRootBackend',
        'restoreVpn',
      ]);
    });

    test(
      'a lost start reply requires confirmed cleanup before VPN recovery',
      () async {
        reply = (method) => method == 'startRootBackend' ? null : idle;
        expect(await switchMode(true), isFalse);
        expect(calls, [
          'rootCapability',
          'stopVpn',
          'startRootBackend',
          'stopRootBackend',
          'restoreVpn',
        ]);
        expect(session.hasResources, isFalse);
        expect(session.requested, isFalse);
      },
    );

    test(
      'failed rollback blocks fallback and survives a failed refresh',
      () async {
        reply = (method) => method == 'rootCapability' ? idle : pending;
        expect(await switchMode(true), isFalse);
        expect(calls, isNot(contains('restoreVpn')));
        reply = (_) => throw StateError('channel disconnected');
        await session.refresh();
        expect(session.cleanupPending, isTrue);
        expect(session.ready, isFalse);
        reply = (_) => {...idle, 'ready': false};
        expect(await switchMode(false, vpn: false), isTrue);
        expect(calls.last, 'restoreVpn');
        expect(session.hasResources, isFalse);
      },
    );

    test('an idle engine defers capture until startup', () async {
      expect(await switchMode(true, vpn: false, engine: false), isTrue);
      expect(session.requested, isTrue);
      expect(session.active, isFalse);
      expect(calls, ['rootCapability']);
      expect(await session.start(), isTrue);
      expect(session.active, isTrue);
    });

    test(
      'reattaching Flutter adopts the live session without a new start',
      () async {
        reply = (_) => running;
        expect(await session.adopt(), isTrue);
        expect(session.requested, isTrue);
        expect(session.handlesVpnDisconnect, isTrue);
        expect(calls, ['rootStatus']);
      },
    );
  });

  group('WinINET ProxyEnable parsing', () {
    test('reads the hexadecimal form reg query prints', () {
      // A REG_DWORD comes back from `reg query` as 0x1 when the proxy is on,
      // which is the exact case the old string comparison read as "off".
      expect(PlatformProxyService.proxyEnableIsOn('0x1'), isTrue);
      expect(PlatformProxyService.proxyEnableIsOn('0x0'), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn('0X1'), isTrue);
    });

    test('reads the decimal form', () {
      expect(PlatformProxyService.proxyEnableIsOn('1'), isTrue);
      expect(PlatformProxyService.proxyEnableIsOn('0'), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn(' 1 '), isTrue);
    });

    test('treats anything that is not exactly one as off', () {
      expect(PlatformProxyService.proxyEnableIsOn(null), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn(''), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn('2'), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn('0x'), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn('0x10'), isFalse);
      expect(PlatformProxyService.proxyEnableIsOn('true'), isFalse);
    });
  });
}
