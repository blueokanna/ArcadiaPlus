import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import arcadiaCore from 'libarcadia_core.so';

const TAG = 'ArcadiaNetwork';

interface PhysicalRoute {
  key: string;
  resolvers: string;
}

// getDefaultNet returns the system's physical default even when the extension
// has installed a VPN. Ignore callbacks that leave that route unchanged.
export class PhysicalNetwork {
  // All extension instances in this process share one native resolver.
  // Finish pending native writes and cleanup before starting a successor.
  private static owner: PhysicalNetwork | null = null;
  private static cleanup: Promise<void> = Promise.resolve();
  private observer: connection.NetConnection | null = null;
  private registered = false;
  private timer = -1;
  private retryTimer = -1;
  private retries = 0;
  private revision = 0;
  private previous: string | null = null;
  private active: Promise<void> | null = null;

  private async reset(): Promise<void> {
    if (await arcadiaCore.networkChanged('') !== 0) {
      throw new Error('Cannot reset physical DNS');
    }
    this.previous = 'offline';
  }

  async start(): Promise<void> {
    const previous = PhysicalNetwork.owner;
    if (previous !== null) previous.stop();
    PhysicalNetwork.owner = this;
    const revision = ++this.revision;
    await PhysicalNetwork.cleanup;
    if (revision !== this.revision) return;
    // A previous extension may have stopped without delivering netLost.
    this.active = this.reset();
    await this.active;
    this.active = null;
    if (revision !== this.revision) return;
    try {
      const observer = connection.createNetConnection({ netCapabilities: {
        bearerTypes: [],
        networkCap: [connection.NetCap.NET_CAPABILITY_INTERNET, connection.NetCap.NET_CAPABILITY_NOT_VPN]
      } });
      this.observer = observer;
      observer.on('netAvailable', () => this.schedule(observer));
      observer.on('netLost', () => this.schedule(observer));
      observer.on('netConnectionPropertiesChange', () => this.schedule(observer));
      observer.on('netCapabilitiesChange', () => this.schedule(observer));
      await new Promise<void>((resolve) => {
        // If registration is delayed, keep physical DNS closed. A later
        // successful registration will still publish the initial snapshot.
        const timeout = setTimeout(() => resolve(), 1000);
        observer.register((error) => {
          clearTimeout(timeout);
          if (error) {
            hilog.warn(0, TAG, 'Physical network events unavailable');
          } else if (this.observer !== observer) {
            this.unregister(observer);
          } else {
            this.registered = true;
            this.publish();
          }
          resolve();
        });
      });
      await this.active;
    } catch (error) {
      hilog.warn(0, TAG, 'Cannot register network observer');
    }
  }

  private schedule(observer: connection.NetConnection): void {
    if (this.observer !== observer || !this.registered) return;
    this.cancelRetry();
    this.revision++;
    if (this.timer !== -1) return;
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.publish();
    }, 250);
  }

  private cancelRetry(): void {
    if (this.retryTimer !== -1) clearTimeout(this.retryTimer);
    this.retryTimer = -1;
    this.retries = 0;
  }

  // A deadline or a transient NetworkKit error does not imply that another
  // event will arrive. Retry only the current route, with a bounded backoff.
  private retry(revision: number): void {
    if (this.observer === null || revision !== this.revision || this.retries >= 3) return;
    const delay = 500 * (1 << this.retries);
    this.retries++;
    this.retryTimer = setTimeout(() => {
      this.retryTimer = -1;
      if (revision === this.revision) this.publish();
    }, delay);
  }

  private publish(): void {
    if (this.active !== null || this.observer === null) return;
    const revision = this.revision;
    this.active = this.refresh(revision).finally(() => {
      this.active = null;
      if (revision !== this.revision && this.timer === -1) this.publish();
    });
  }

  // This operation is read-only. If it misses the deadline its late result
  // cannot update the native resolver, even after stop or a subsequent start.
  private async readRoute(): Promise<PhysicalRoute> {
    const network = await connection.getDefaultNet();
    if (network.netId === 0) return { key: 'offline', resolvers: '' };
    const capabilities = await connection.getNetCapabilities(network);
    if (!capabilities.networkCap?.includes(connection.NetCap.NET_CAPABILITY_NOT_VPN) ||
        !capabilities.networkCap?.includes(connection.NetCap.NET_CAPABILITY_INTERNET)) {
      throw new Error('No physical default network');
    }
    const link = await connection.getConnectionProperties(network);
    const addresses = link.linkAddresses.map((a: connection.LinkAddress) => `${a.address.address}/${a.prefixLength}`).sort();
    const dns = link.dnses.map((a: connection.NetAddress) => a.address);
    const gateways = link.routes.filter((r: connection.RouteInfo) => r.isDefaultRoute)
      .map((r: connection.RouteInfo) => r.gateway.address).sort();
    if ((await connection.getDefaultNet()).netId !== network.netId) {
      throw new Error('Physical route changed during lookup');
    }
    return {
      key: `${network.netId}|${link.interfaceName}|${addresses.join(',')}|${dns.join(',')}|${gateways.join(',')}`,
      resolvers: dns.slice(0, 16).join(',')
    };
  }

  private async revoke(): Promise<void> {
    if (this.previous === 'offline') return;
    this.previous = null;
    try {
      await this.reset();
    } catch (error) {
      hilog.warn(0, TAG, 'Cannot clear physical DNS');
    }
  }

  private async refresh(revision: number): Promise<void> {
    try {
      const route = await new Promise<PhysicalRoute>((resolve, reject) => {
        const timeout = setTimeout(() => reject(new Error('Physical route lookup timed out')), 1000);
        this.readRoute().then(resolve, reject).finally(() => clearTimeout(timeout));
      });
      if (this.observer === null) return;
      // Under continuous callbacks every read can be superseded. Never keep
      // the previous link's resolvers until the first quiet window.
      if (revision !== this.revision) {
        await this.revoke();
        return;
      }
      if (this.previous === route.key) {
        this.cancelRetry();
        return;
      }
      this.previous = null;
      if (await arcadiaCore.networkChanged(route.resolvers) !== 0) {
        throw new Error('Engine could not refresh the physical network');
      }
      this.previous = route.key;
      if (this.observer === null) return;
      if (revision !== this.revision) {
        await this.revoke();
        return;
      }
      this.cancelRetry();
    } catch (error) {
      if (this.observer === null) return;
      await this.revoke();
      if (this.observer === null || revision !== this.revision) return;
      if (this.retries === 0) hilog.warn(0, TAG, 'Cannot refresh physical network');
      this.retry(revision);
    }
  }

  private unregister(observer: connection.NetConnection): void {
    try {
      observer.unregister((error) => {
        if (error) hilog.warn(0, TAG, 'Cannot unregister network observer');
      });
    } catch (error) {
      hilog.warn(0, TAG, 'Network observer unavailable');
    }
  }

  stop(): Promise<void> {
    if (PhysicalNetwork.owner !== this) return PhysicalNetwork.cleanup;
    PhysicalNetwork.owner = null;
    const observer = this.observer;
    this.observer = null;
    this.revision++;
    this.cancelRetry();
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1;
    if (observer !== null && this.registered) this.unregister(observer);
    this.registered = false;
    const pending = this.active;
    PhysicalNetwork.cleanup = PhysicalNetwork.cleanup.then(() => this.finish(pending, observer !== null));
    return PhysicalNetwork.cleanup;
  }

  private async finish(pending: Promise<void> | null, revoke: boolean): Promise<void> {
    try {
      await pending;
    } catch (error) {
      // The startup caller also observes the failure. Keep cleanup usable.
      revoke = true;
    }
    this.active = null;
    if (revoke) {
      try {
        if (await arcadiaCore.networkChanged('') !== 0) {
          hilog.warn(0, TAG, 'Physical DNS revocation failed');
        }
      } catch (error) {
        hilog.warn(0, TAG, 'Cannot clear physical DNS during shutdown');
      }
    }
    this.previous = null;
  }
}
