// node --test scripts/tests/ohos_physical_network.test.mjs (Node 22.13+)
// Exercise the extension's actual observer with controlled NetworkKit promises.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { setImmediate } from 'node:timers/promises';
import { runInNewContext } from 'node:vm';

const file = new URL('../../ohos/entry/src/main/ets/vpnextension/PhysicalNetwork.ets', import.meta.url);
const source = stripTypeScriptTypes(readFileSync(file, 'utf8').replace(/^import .*;$/gm, ''))
  .replace('export class PhysicalNetwork', 'class PhysicalNetwork');

function fixture() {
  const sent = [];
  const timers = new Map();
  let id = 0;
  const events = {};
  const observer = {
    on(name, callback) { events[name] = callback; },
    register(callback) { callback(); },
    unregister(callback) { this.closed = true; callback(); },
  };
  const link = address => ({
    interfaceName: 'wlan0', linkAddresses: [], routes: [], dnses: [{ address }],
  });
  const connection = {
    NetCap: { NET_CAPABILITY_INTERNET: 1, NET_CAPABILITY_NOT_VPN: 2 },
    createNetConnection: () => observer,
    getDefaultNet: async () => ({ netId: 77 }),
    getNetCapabilities: async () => ({ networkCap: [1, 2] }),
    getConnectionProperties: async () => link('10.0.0.53'),
  };
  const arcadiaCore = { async networkChanged(value) { sent.push(value); return 0; } };
  const monitor = runInNewContext(`${source}\nnew PhysicalNetwork()`, {
    connection, arcadiaCore, hilog: { warn() {} },
    setTimeout(callback, delay) { timers.set(++id, { callback, delay }); return id; },
    clearTimeout(key) { timers.delete(key); },
  });
  async function fire(delay) {
    await setImmediate();
    const task = [...timers.entries()].find(([, timer]) => timer.delay === delay);
    assert.ok(task, `missing timer for ${delay} ms`);
    timers.delete(task[0]);
    task[1].callback();
    await setImmediate();
  }
  return { monitor, sent, events, observer, connection, link, timers, fire, arcadiaCore };
}

test('a late read cannot restore old DNS after recovery without new events', async () => {
  const { monitor, connection, events, timers, sent, fire, link } = fixture();
  await monitor.start();
  const late = Promise.withResolvers();
  connection.getConnectionProperties = () => late.promise;
  events.netAvailable();
  events.netCapabilitiesChange();
  await fire(250);
  await fire(1000);
  assert.deepEqual(sent, ['', '10.0.0.53', '']);
  connection.getConnectionProperties = async () => link('10.0.1.53');
  await fire(500);
  late.resolve(link('10.0.0.53'));
  await setImmediate();
  assert.deepEqual(sent, ['', '10.0.0.53', '', '10.0.1.53']);
  assert.equal(timers.size, 0);
  await monitor.stop();
});

test('ambiguous route closes DNS once and retries are bounded', async () => {
  const { monitor, connection, events, timers, sent, fire } = fixture();
  await monitor.start();
  events.netAvailable();
  await fire(250);
  let netId = 100;
  connection.getDefaultNet = async () => ({ netId: ++netId });
  events.netLost();
  for (const delay of [250, 500, 1000, 2000]) await fire(delay);
  assert.deepEqual(sent, ['', '10.0.0.53', '']);
  assert.equal(timers.size, 0);
  connection.getDefaultNet = async () => ({ netId: 123 });
  events.netConnectionPropertiesChange();
  await fire(250);
  assert.equal(sent.at(-1), '10.0.0.53');
  await monitor.stop();
});

test('callbacks spanning slow reads revoke the old route without waiting for silence', async () => {
  const { monitor, connection, events, timers, sent, fire, link } = fixture();
  await monitor.start();
  const first = Promise.withResolvers();
  const second = Promise.withResolvers();
  connection.getConnectionProperties = () => first.promise;
  events.netLost();
  await fire(250);
  events.netAvailable();
  events.netConnectionPropertiesChange();
  await fire(250);
  connection.getConnectionProperties = () => second.promise;
  first.resolve(link('10.0.1.53'));
  await setImmediate();
  assert.deepEqual(sent, ['', '10.0.0.53', '']);
  events.netCapabilitiesChange();
  second.reject(new Error('network disappeared'));
  await setImmediate();
  assert.deepEqual(sent, ['', '10.0.0.53', '']);
  connection.getConnectionProperties = async () => link('10.0.2.53');
  await fire(250);
  assert.deepEqual(sent, ['', '10.0.0.53', '', '10.0.2.53']);
  assert.equal(timers.size, 0);
  await monitor.stop();
});

test('a handover during a native write revokes its result before the next read', async () => {
  const { monitor, connection, events, sent, fire, arcadiaCore, link } = fixture();
  await monitor.start();
  const held = Promise.withResolvers();
  connection.getConnectionProperties = async () => link('10.0.1.53');
  arcadiaCore.networkChanged = async value => {
    if (value) await held.promise;
    sent.push(value);
    return 0;
  };
  events.netAvailable();
  await fire(250);
  events.netLost();
  held.resolve();
  await setImmediate();
  assert.deepEqual(sent, ['', '10.0.0.53', '10.0.1.53', '']);
  connection.getConnectionProperties = async () => link('10.0.2.53');
  await fire(250);
  assert.equal(sent.at(-1), '10.0.2.53');
  await monitor.stop();
});

test('a rejected native promise after startup is cleared and retried', async () => {
  const { monitor, connection, events, sent, fire, arcadiaCore, link } = fixture();
  connection.getDefaultNet = async () => ({ netId: 0 });
  await monitor.start();
  connection.getDefaultNet = async () => ({ netId: 95 });
  connection.getConnectionProperties = async () => link('10.0.1.53');
  let fail = true;
  arcadiaCore.networkChanged = async value => {
    sent.push(value);
    if (value && fail) throw new Error('lost acknowledgement');
    return 0;
  };
  events.netAvailable();
  await fire(250);
  assert.deepEqual(sent, ['', '10.0.1.53', '']);
  fail = false;
  await fire(500);
  assert.deepEqual(sent, ['', '10.0.1.53', '', '10.0.1.53']);
  await monitor.stop();
});

test('stop waits for native publication and then revokes the last address', async () => {
  const { monitor, connection, events, observer, sent, fire, arcadiaCore, link } = fixture();
  await monitor.start();
  connection.getConnectionProperties = async () => link('10.0.1.53');
  const held = Promise.withResolvers();
  arcadiaCore.networkChanged = async value => {
    if (value) await held.promise;
    sent.push(value);
    return 0;
  };
  events.netAvailable();
  await fire(250);
  const stopping = monitor.stop();
  held.resolve();
  await stopping;
  assert.equal(observer.closed, true);
  assert.deepEqual(sent, ['', '10.0.0.53', '10.0.1.53', '']);
});

test('registration completing after shutdown only unregisters the observer', async () => {
  const { monitor, observer, fire, sent, timers } = fixture();
  let registered;
  observer.register = callback => { registered = callback; };
  const starting = monitor.start();
  await fire(1000);
  await starting;
  await monitor.stop();
  registered();
  assert.equal(observer.closed, true);
  assert.deepEqual(sent, ['', '']);
  assert.equal(timers.size, 0);
});

test('stop during the first native reset cannot revive a retired observer', async () => {
  const { monitor, observer, sent, timers, arcadiaCore } = fixture();
  const reset = Promise.withResolvers();
  arcadiaCore.networkChanged = async value => {
    sent.push(value);
    return reset.promise;
  };
  const starting = monitor.start();
  await setImmediate();
  const stopping = monitor.stop();
  reset.resolve(0);
  await Promise.all([starting, stopping]);
  assert.deepEqual(sent, ['']);
  assert.equal(observer.closed, undefined);
  assert.equal(timers.size, 0);
});

test('a successor waits for the older native write, then ignores old callbacks and stop', async () => {
  const { monitor, connection, events, observer, sent, fire, arcadiaCore, link, timers } = fixture();
  await monitor.start();
  const pending = Promise.withResolvers();
  arcadiaCore.networkChanged = async value => {
    if (value === '10.0.1.53') await pending.promise;
    sent.push(value);
    return 0;
  };
  connection.getConnectionProperties = async () => link('10.0.1.53');
  events.netAvailable();
  await fire(250);
  const successor = new monitor.constructor();
  const stale = events.netLost;
  connection.createNetConnection = () => ({ ...observer });
  connection.getConnectionProperties = async () => link('10.0.2.53');
  const starting = successor.start();
  await setImmediate();
  assert.equal(observer.closed, true);
  assert.deepEqual(sent, ['', '10.0.0.53']);
  pending.resolve();
  await starting;
  stale();
  await monitor.stop();
  assert.deepEqual(sent, ['', '10.0.0.53', '10.0.1.53', '', '', '10.0.2.53']);
  assert.equal(timers.size, 0);
  await successor.stop();
});

test('delayed callbacks from a previous registration do not interrupt a restart', async () => {
  const { monitor, connection, events, observer, sent, timers } = fixture();
  await monitor.start();
  const stale = events.netLost;
  await monitor.stop();
  connection.createNetConnection = () => ({ ...observer });
  await monitor.start();
  stale();
  assert.equal(timers.size, 0);
  assert.equal(sent.at(-1), '10.0.0.53');
  await monitor.stop();
});
