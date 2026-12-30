"""Serve a local Clash profile and two distinct HTTP CONNECT peers over ADB reverse."""

import argparse
from contextlib import ExitStack, contextmanager
import re
import socketserver
import subprocess
import threading


PROFILE = b'''dns: {enable: false}
proxies:
  - {name: ViaRule, type: http, server: 127.0.0.1, port: 39602}
  - {name: ViaGlobal, type: http, server: 127.0.0.1, port: 39603}
proxy-groups:
  - {name: GLOBAL, type: select, proxies: [ViaGlobal, ViaRule]}
rules:
  - IP-CIDR,192.0.2.7/32,ViaRule,no-resolve
  - IP-CIDR6,2001:db8::7/128,ViaRule,no-resolve
  - MATCH,REJECT
'''
TARGETS = {b'192.0.2.7:8443', b'[2001:db8::7]:8443', b'198.51.100.77:8443'}
FAKE_TARGET = b'handover.example.org:8443'
FAKE_PROFILE = PROFILE.replace(
    b'dns: {enable: false}',
    b'dns: {enable: true, enhanced-mode: fake-ip, fake-ip-range: 198.18.0.1/16}',
).replace(b'rules:\n', b'rules:\n  - DOMAIN,handover.example.org,ViaRule\n')
DEFAULT_DNS_PROFILE = FAKE_PROFILE.replace(b'enhanced-mode: fake-ip, ', b'')


class Peer(socketserver.StreamRequestHandler):
    timeout = 8

    def handle(self):
        request = self.rfile.readline(256).split()
        if len(request) != 3:
            return
        method, target, _ = request
        peer = self.server.peer
        fake = self.server.fake_ip and target == FAKE_TARGET
        allowed = fake or target in TARGETS
        if peer != 'profile' and method == b'CONNECT':
            # Record attempted forwarding even if the client closes early or
            # the request fails the Host or challenge checks below.
            self.server.record(event='connect', peer=peer,
                               authority=target.decode('ascii') if allowed else 'unexpected')
        hosts = []
        for _ in range(50):
            line = self.rfile.readline(2048)
            if line == b'\r\n':
                break
            if not line.endswith(b'\r\n'):
                return
            name, _, value = line.partition(b':')
            if name.lower() == b'host':
                hosts.append(value.strip())
        else:
            return

        if peer == 'profile' and method == b'GET' and target == b'/sub':
            profile = self.server.profile
            self.wfile.write(b'HTTP/1.1 200 OK\r\nContent-Type: text/yaml\r\nConnection: close\r\n'
                             b'Content-Length: %d\r\n\r\n' % len(profile) + profile)
            self.server.record(event='subscription', size=len(profile))
        elif peer != 'profile' and method == b'CONNECT' and allowed and hosts == [target]:
            self.wfile.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
            challenge = self.rfile.readline(128)
            if re.fullmatch(rb'arcadia-[0-9a-f-]{36}\n', challenge):
                prefix = peer.encode('ascii') + b':'
                if fake:
                    prefix += FAKE_TARGET + b':'
                self.wfile.write(prefix + challenge)
                self.server.record(event='echo', peer=peer, authority=target.decode('ascii'),
                                   host_header_matches=True)
        else:
            self.wfile.write(b'HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')


@contextmanager
def serve(serial, record, *, fake_ip=False, default_dns=False):
    if fake_ip and default_dns:
        raise ValueError('Select only one DNS mode')
    profile = DEFAULT_DNS_PROFILE if default_dns else FAKE_PROFILE if fake_ip else PROFILE
    adb = ['adb', '-s', serial, 'reverse']
    with ExitStack() as stack:
        for port, name in enumerate(('profile', 'ViaRule', 'ViaGlobal'), start=39601):
            server = stack.enter_context(socketserver.ThreadingTCPServer(('127.0.0.1', 0), Peer))
            server.peer = name
            server.record = record
            server.profile = profile
            server.fake_ip = fake_ip or default_dns
            remote = f'tcp:{port}'
            local = f'tcp:{server.server_address[1]}'
            subprocess.run([*adb, '--no-rebind', remote, local], check=True, timeout=15)
            stack.callback(subprocess.run, [*adb, '--remove', remote], timeout=15)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            stack.callback(server.shutdown)
        yield


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True, help='ADB serial of the test emulator')
    dns = parser.add_mutually_exclusive_group()
    dns.add_argument('--fake-ip', action='store_true', help='Add the handover.example.org Fake-IP route')
    dns.add_argument('--default-dns', action='store_true',
                     help='Use the same route and pool but omit enhanced-mode to exercise the application default')
    args = parser.parse_args()
    with serve(args.serial, lambda **event: print(event, flush=True),
               fake_ip=args.fake_ip, default_dns=args.default_dns):
        print('Import http://127.0.0.1:39601/sub on the emulator. Press Ctrl+C to stop.', flush=True)
        try:
            threading.Event().wait()
        except KeyboardInterrupt:
            pass


if __name__ == '__main__':
    main()
