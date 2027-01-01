// Run the actual ability with off-device NetworkKit and native bridge doubles.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { setImmediate } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';

const file = new URL('../../ohos/entry/src/main/ets/vpnextension/ArcadiaPlusVpnAbility.ets', import.meta.url);
const source = stripTypeScriptTypes(readFileSync(file, 'utf8').replace(/^import .*;$/gm, ''))
  .replace('export default class ArcadiaPlusVpnAbility', 'class ArcadiaPlusVpnAbility');

function fixture() {
  const history = [];
  const statuses = [];
  const replies = [];
  const subscribers = new Set();
  const arcadiaCore = {
    setProtectCallback(fn) { history.push(fn ? 'protect' : 'clear'); return 0; },
    async startVpn() { history.push('start'); return 0; },
    async stopVpn() { history.push('stop'); return 0; },
    isRunning: () => true,
  };
  const vpnExtension = {
    createVpnConnection() {
      return {
        async create() { history.push('create'); return 42; },
        async destroy() { history.push('destroy'); },
      };
    },
  };
  const Ability = runInNewContext(`${source}\nArcadiaPlusVpnAbility`, {
    vpnExtension, arcadiaCore, process: { pid: 100 }, setTimeout, clearTimeout,
    hilog: { warn() {}, error() {}, info() {} },
    systemDateTime: { TimeType: { STARTUP: 1 }, getUptime: () => 0 },
    commonEventManager: {
      createSubscriberSync: () => ({}),
      subscribe(subscriber, handle) { subscriber.handle = handle; subscribers.add(subscriber); },
      async unsubscribe(subscriber) { subscribers.delete(subscriber); },
      publish(_, { parameters }, done) {
        statuses.push([parameters.session, parameters.state]);
        if (parameters.state === 'reply') replies.push([parameters.requestId, parameters.payload, parameters.error]);
        done();
      },
    },
    PhysicalNetwork: class { async start() {} async stop() {} },
    VpnExtensionAbility: class {
      context = { getApplicationContext: () => ({ filesDir: '/app' }) };
    },
  });
  function open(session, configPath = '/app/engine/config.json') {
    const ability = new Ability();
    ability.onCreate({ parameters: { session, configPath, deadline: 1000, logPath: '/app/engine/engine.log' } });
    return ability;
  }
  function request(session, command, requestId, argument) {
    for (const subscriber of subscribers) subscriber.handle(null, { parameters: { session, command, requestId, argument } });
  }
  return { open, history, statuses, arcadiaCore, vpnExtension, request, replies };
}

test('speed probes yield to cancellation and never answer across VPN sessions', async () => {
  const { open, request, replies, arcadiaCore } = fixture();
  const ability = open('one');
  await ability.startup;
  const calls = [];
  const pending = Promise.withResolvers();
  arcadiaCore.query = (name, argument) => {
    calls.push([name, argument]);
    return name === 'speed-prepare' ? '123' : 'true';
  };
  arcadiaCore.measureSpeed = (ticket) => { calls.push(['worker', ticket]); return pending.promise; };
  request('foreign', 'speed-prepare', 'wrong', 'null');
  request('one', 'speed-prepare', 'a', '"edge"');
  request('one', 'speed-run', 'b', '123');
  request('foreign', 'speed-cancel', 'wrong', '123');
  request('one', 'speed-cancel', 'c', '123');
  assert.deepEqual(calls, [['speed-prepare', '"edge"'], ['worker', '123'], ['speed-cancel', '123']]);
  assert.deepEqual(replies, [['a', '123', ''], ['c', 'true', '']]);
  const second = open('two');
  await second.startup;
  pending.resolve('late result');
  await setImmediate();
  assert.equal(replies.length, 2);
  arcadiaCore.measureSpeed = async () => 'current result';
  request('two', 'speed-run', 'd', '124');
  await setImmediate();
  assert.deepEqual(replies.at(-1), ['d', 'current result', '']);
  second.onDestroy();
  await second.shutdown;
});

test('latency probes belong to the running VPN that accepted the request', async () => {
  const { open, request, replies, arcadiaCore } = fixture();
  const first = open('first');
  await first.startup;
  const pending = Promise.withResolvers();
  const argument = JSON.stringify({ tag: 'nested', url: 'https://probe.example/204?a=1', timeout_ms: 1200 });
  const calls = [];
  arcadiaCore.measureLatency = (value) => { calls.push(value); return pending.promise; };
  request('foreign', 'latency', 'wrong', argument);
  request('first', 'latency', 'old', argument);
  assert.deepEqual(calls, [argument]);
  const second = open('second');
  await second.startup;
  pending.resolve('{"ms":22}');
  await setImmediate();
  assert.deepEqual(replies, []);
  arcadiaCore.measureLatency = async () => '{"error":"timeout"}';
  request('second', 'latency', 'current', argument);
  await setImmediate();
  assert.deepEqual(replies, [['current', '{"error":"timeout"}', '']]);
  second.onDestroy();
  await second.shutdown;
});

test('replacement waits for teardown and a late destroy cannot clear new protection', async () => {
  const { open, history, statuses, arcadiaCore } = fixture();
  const first = open('first');
  await first.startup;
  const stop = Promise.withResolvers();
  arcadiaCore.stopVpn = async () => { history.push('stop'); return stop.promise; };
  const second = open('second');
  await setImmediate();
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop']);
  stop.resolve(0);
  await second.startup;
  first.onDestroy();
  await setImmediate();
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop', 'clear', 'destroy', 'protect', 'create', 'start']);
  assert.deepEqual(statuses, [['first', 'started'], ['first', 'stopped'], ['second', 'started']]);
  second.onDestroy();
  await second.shutdown;
});

test('a failed start request does not replace or clear a running tunnel', async () => {
  const { open, history } = fixture();
  const active = open('active');
  await active.startup;
  const invalid = open('invalid', '/wrong');
  await assert.rejects(invalid.startup, /Invalid VPN/);
  await invalid.shutdown;
  assert.deepEqual(history, ['protect', 'create', 'start']);
  active.onDestroy();
  await active.shutdown;
});

test('an overlapping start cannot proceed when the previous packet loop failed to stop', async () => {
  const { open, history, arcadiaCore } = fixture();
  await open('first').startup;
  arcadiaCore.stopVpn = async () => -1;
  const next = open('next');
  await assert.rejects(next.startup, /Previous VPN cleanup failed/);
  await next.shutdown;
  assert.deepEqual(history, ['protect', 'create', 'start', 'clear', 'destroy']);
  const blocked = open('blocked');
  await assert.rejects(blocked.startup, /Previous VPN cleanup failed/);
  await blocked.shutdown;
  assert.deepEqual(history, ['protect', 'create', 'start', 'clear', 'destroy']);
  arcadiaCore.stopVpn = async () => { history.push('retry stop'); return 0; };
  const recovered = open('recovered');
  await recovered.startup;
  assert.deepEqual(history.slice(5), ['retry stop', 'protect', 'create', 'start']);
  recovered.onDestroy();
  await recovered.shutdown;
});

test('late replacement retries only a failed system tunnel destruction', async () => {
  const { open, history, statuses } = fixture();
  const first = open('first');
  await first.startup;
  let attempts = 0;
  first.vpnConnection.destroy = async () => {
    history.push('destroy');
    if (++attempts === 1) throw new Error('busy');
  };
  first.onDestroy();
  await first.shutdown;
  assert.deepEqual(statuses.at(-1), ['first', 'stop-failed']);
  const second = open('second');
  await second.startup;
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop', 'clear', 'destroy', 'destroy', 'protect', 'create', 'start']);
  second.onDestroy();
  await second.shutdown;
});

test('a rejected start still stops the native worker before the next session', async () => {
  const { open, history, arcadiaCore } = fixture();
  const start = arcadiaCore.startVpn;
  arcadiaCore.startVpn = async () => { history.push('start'); throw new Error('lost result'); };
  const failed = open('failed');
  await assert.rejects(failed.startup, /lost result/);
  await failed.shutdown;
  arcadiaCore.startVpn = start;
  const next = open('next');
  await next.startup;
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop', 'clear', 'destroy', 'protect', 'create', 'start']);
  next.onDestroy();
  await next.shutdown;
});

test('failed callback removal must succeed before process-wide protection can take over', async () => {
  const { open, history, arcadiaCore, vpnExtension } = fixture();
  const active = open('active');
  await active.startup;
  let attempts = 0;
  arcadiaCore.setProtectCallback = () => { history.push('clear'); return ++attempts === 1 ? -1 : 0; };
  active.onDestroy();
  await active.shutdown;
  const create = vpnExtension.createVpnConnection;
  vpnExtension.createVpnConnection = () => ({ ...create(), async protectProcessNet() { history.push('process'); } });
  const next = open('next');
  await next.startup;
  next.onDestroy();
  await next.shutdown;
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop', 'clear', 'destroy', 'clear', 'process', 'create', 'start', 'stop', 'destroy']);
});

test('replacing an extension twice while starting skips the middle session', async () => {
  const { open, arcadiaCore, history } = fixture();
  const starting = Promise.withResolvers();
  arcadiaCore.startVpn = async () => { history.push('start'); return starting.promise; };
  const first = open('first');
  await setImmediate();
  const middle = open('middle');
  const last = open('last');
  await setImmediate();
  assert.deepEqual(history, ['protect', 'create', 'start']);
  starting.resolve(0);
  await Promise.all([first.shutdown, middle.shutdown, last.startup]);
  assert.deepEqual(history, ['protect', 'create', 'start', 'stop', 'clear', 'destroy', 'protect', 'create', 'start']);
  last.onDestroy();
  await last.shutdown;
});
