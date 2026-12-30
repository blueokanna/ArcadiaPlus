import { Want } from '@kit.AbilityKit';
import { process } from '@kit.ArkTS';
import { vpnExtension, VpnExtensionAbility } from '@kit.NetworkKit';
import { commonEventManager, systemDateTime } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import arcadiaCore from 'libarcadia_core.so';
import { PhysicalNetwork } from './PhysicalNetwork';

const TAG = 'ArcadiaPlusVpnAbility';
const DOMAIN = 0x0000;

const BUNDLE_NAME = 'com.blueokanna.arcadiaplus';
const STATUS_EVENT = 'com.arcadiaplus.VPN_STATUS';
const COMMAND_EVENT = 'com.arcadiaplus.VPN_COMMAND';

const TUN_ADDRESS = '198.18.0.1';
const TUN_PREFIX = 16;
const TUN_DNS = '198.18.0.2';
const TUN_MTU = 1500;

const TUN_V6_ADDRESS = 'fd7a:115c:a1e0:1::1';
const TUN_V6_PREFIX = 64;
const TUN_V6_DNS = 'fd7a:115c:a1e0:1::2';

/** `protectProcessNet` exists only past the pinned API level; the probe keeps
 * this compiling against both. */
interface ProtectProcessNetHost {
  protectProcessNet?: () => Promise<void>;
}

/**
 * The VPN data path for HarmonyOS.
 *
 * The engine runs *here*, in the extension process, for two reasons that
 * cannot be worked around from the UI process: `vpnConnection.create()` is the
 * only way to obtain the tun fd, and `vpnConnection.protect()` (or
 * `protectProcessNet` on API 22+) is the only way to keep the engine's own
 * dials out of the tunnel it just installed. The UI process stages everything
 * this process needs — engine config, GeoIP database, log path — in the shared
 * sandbox and passes the paths in the start request; results travel back as
 * common events, because that is the IPC both processes can see.
 */
export default class ArcadiaPlusVpnAbility extends VpnExtensionAbility {
  // The native packet loop and protection callback are process-wide. A
  // replacement must wait for both, even if the old ability is still opening.
  private static owner: ArcadiaPlusVpnAbility | null = null;
  private static pendingCleanup: ArcadiaPlusVpnAbility | null = null;
  private vpnConnection: vpnExtension.VpnConnection | null = null;
  private readonly physicalNetwork = new PhysicalNetwork();
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private running = false;
  private stopPending = false;
  private clearPending = false;
  private tunnelCreated = false;
  private closing = false;
  private session = '';
  private profileId = '';
  private pageTimer = -1;
  private speedTagsTimer = -1;
  private ruleTimer = -1;
  private ruleReads = 0;
  private startup: Promise<void> | null = null;
  private shutdown: Promise<void> | null = null;
  private cleanupFailed = false;

  onCreate(want: Want): void {
    const parameters = want.parameters as Record<string, Object> | undefined;
    this.session = parameters?.session?.toString() ?? '';
    this.profileId = parameters?.profileId?.toString() ?? '';
    this.startup = this.startTunnel(parameters);
    this.startup.then(() => {
      if (!this.closing) this.publishStatus('started', '');
    }).catch((error: Error) => {
      if (!this.closing) this.closeTunnel(error.message || 'VPN startup failed');
    });
  }

  onDestroy(): void {
    this.closeTunnel('');
  }

  private closeTunnel(failure: string): void {
    if (this.shutdown !== null) return;
    this.closing = true;
    if (this.speedTagsTimer !== -1) clearTimeout(this.speedTagsTimer);
    if (this.pageTimer !== -1) clearTimeout(this.pageTimer);
    if (this.ruleTimer !== -1) clearTimeout(this.ruleTimer);
    this.shutdown = this.releaseTunnel(failure);
  }

  private async releaseTunnel(failure: string): Promise<void> {
    // create() and native startup own the descriptor until their promises settle.
    try {
      await this.startup;
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'VPN startup failed: %{public}s', JSON.stringify(error));
    }
    await this.physicalNetwork.stop();
    this.running = false;
    await this.releaseNative();
    if (this.subscriber !== null) {
      try {
        await commonEventManager.unsubscribe(this.subscriber);
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'Command unsubscribe failed: %{public}s', JSON.stringify(error));
      }
      this.subscriber = null;
    }
    this.cleanupFailed = ArcadiaPlusVpnAbility.pendingCleanup !== null;
    if (ArcadiaPlusVpnAbility.owner === this) ArcadiaPlusVpnAbility.owner = null;
    if (this.cleanupFailed) {
      this.publishStatus('stop-failed', failure || 'VPN cleanup failed');
    } else {
      this.publishStatus(failure.length > 0 ? 'failed' : 'stopped', failure);
    }
  }

  // Retain only unfinished work. A new start can recover a transient failure
  // after onDestroy without destroying a replacement's tunnel or callback.
  private async releaseNative(): Promise<void> {
    if (this.stopPending) {
      try {
        this.stopPending = await arcadiaCore.stopVpn() !== 0;
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'VPN worker stop failed');
      }
    }
    if (this.clearPending) {
      try {
        this.clearPending = arcadiaCore.setProtectCallback() !== 0;
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'VPN protection cleanup failed');
      }
    }
    if (this.vpnConnection !== null && this.tunnelCreated) {
      try {
        await this.vpnConnection.destroy();
        this.tunnelCreated = false;
      } catch (error) {
        hilog.error(DOMAIN, TAG, 'VPN destroy failed: %{public}s', JSON.stringify(error));
      }
    }
    if (!this.tunnelCreated) this.vpnConnection = null;
    if (this.stopPending || this.clearPending || this.tunnelCreated) {
      ArcadiaPlusVpnAbility.pendingCleanup = this;
    } else if (ArcadiaPlusVpnAbility.pendingCleanup === this) {
      ArcadiaPlusVpnAbility.pendingCleanup = null;
    }
  }

  private async protectSocket(connection: vpnExtension.VpnConnection, fd: number, ticket: number): Promise<void> {
    let success = false;
    try {
      if (!this.closing && this.vpnConnection === connection) {
        await connection.protect(fd);
        success = !this.closing && this.vpnConnection === connection;
      }
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Socket protection failed: %{public}s', JSON.stringify(error));
    } finally {
      arcadiaCore.completeProtect(ticket, success);
    }
  }

  private checkDeadline(deadline: number): void {
    // Authorization may finish after the UI timed out, before our subscription existed.
    if (!Number.isFinite(deadline) || systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) >= deadline) {
      throw new Error('VPN start request expired');
    }
  }

  private async startTunnel(parameters: Record<string, Object> | undefined): Promise<void> {
    const deadline = Number(parameters?.deadline);
    this.checkDeadline(deadline);
    const configPath = parameters?.configPath?.toString() ?? '';
    const root = this.context.getApplicationContext().filesDir;
    if (!this.session || configPath !== `${root}/engine/config.json`) {
      throw new Error('Invalid VPN session or engine configuration path');
    }
    const geoipPath = parameters?.geoipPath?.toString() ?? '';
    const logPath = parameters?.logPath?.toString() ?? '';
    const mode = parameters?.mode?.toString() ?? 'rule';
    if ((geoipPath && geoipPath !== `${root}/geoip/Country.mmdb`) || logPath !== `${root}/engine/engine.log`) {
      throw new Error('Invalid VPN sandbox paths');
    }

    const previous = ArcadiaPlusVpnAbility.owner;
    ArcadiaPlusVpnAbility.owner = this;
    if (previous !== null && previous !== this) {
      previous.closeTunnel('');
      await previous.shutdown;
      if (previous.cleanupFailed) throw new Error('Previous VPN cleanup failed');
      if (this.closing) return;
      this.checkDeadline(deadline);
    }
    const pending = ArcadiaPlusVpnAbility.pendingCleanup;
    if (pending !== null) {
      await pending.releaseNative();
      if (ArcadiaPlusVpnAbility.pendingCleanup !== null) throw new Error('Previous VPN cleanup failed');
      if (this.closing) return;
      this.checkDeadline(deadline);
    }
    this.subscribeCommands();
    const connection = vpnExtension.createVpnConnection(this.context);
    this.vpnConnection = connection;

    let processProtected = false;
    try {
      const host = connection as ProtectProcessNetHost;
      if (typeof host.protectProcessNet === 'function') {
        await host.protectProcessNet();
        processProtected = true;
        hilog.info(DOMAIN, TAG, 'protectProcessNet applied');
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'protectProcessNet unavailable: %{public}s', JSON.stringify(error));
    }

    if (this.closing) return;
    this.checkDeadline(deadline);
    if (!processProtected) {
      this.clearPending = true;
      const registered = arcadiaCore.setProtectCallback((fd: number, ticket: number) => {
        this.protectSocket(connection, fd, ticket);
      });
      if (registered !== 0) throw new Error('cannot register VPN socket protection');
    }

    await this.physicalNetwork.start();
    if (this.closing) return;
    this.checkDeadline(deadline);
    const vpnConfig: vpnExtension.VpnConfig = {
      addresses: [
        {
          address: { address: TUN_ADDRESS, family: 1 },
          prefixLength: TUN_PREFIX,
        },
        {
          address: { address: TUN_V6_ADDRESS, family: 2 },
          prefixLength: TUN_V6_PREFIX,
        },
      ],

      routes: [
        {
          interface: 'vpn-tun',
          destination: {
            address: { address: '0.0.0.0', family: 1 },
            prefixLength: 0,
          },
          gateway: { address: TUN_ADDRESS, family: 1 },
          hasGateway: false,
          isDefaultRoute: true,
        },
        {
          interface: 'vpn-tun',
          destination: {
            address: { address: '::', family: 2 },
            prefixLength: 0,
          },
          gateway: { address: TUN_V6_ADDRESS, family: 2 },
          hasGateway: false,
          isDefaultRoute: true,
        },
      ],
      mtu: TUN_MTU,
      dnsAddresses: [TUN_DNS, TUN_V6_DNS],
      isIPv4Accepted: true,
      isIPv6Accepted: true,
    };

    let tunFd: number;
    try {
      tunFd = await connection.create(vpnConfig);
      this.tunnelCreated = true;
    } catch (error) {
      throw new Error(`Could not create the VPN tunnel: ${(error as Error).message}`);
    }
    hilog.info(DOMAIN, TAG, 'tun fd acquired: %{public}d', tunFd);

    if (this.closing) return;
    this.checkDeadline(deadline);
    // A rejected promise can leave the result of the native call unknown.
    this.stopPending = true;
    const started = await arcadiaCore.startVpn(configPath, geoipPath, logPath, tunFd, processProtected, mode);
    if (started !== 0) throw new Error(`engine refused to start (code ${started})`);
    this.running = true;
    this.checkDeadline(deadline);
    if (!arcadiaCore.isRunning()) throw new Error('VPN worker exited during startup');
  }

  private async measureSpeed(requestId: string, ticket: string): Promise<void> {
    let reply: string | null = null;
    try {
      reply = await arcadiaCore.measureSpeed(ticket);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Cannot schedule a speed test');
    }
    if (!this.closing) {
      this.publishStatus('reply', reply === null ? 'Speed test failed' : '', requestId, reply ?? '');
    }
  }

  private async readRules(requestId: string, argument: string): Promise<void> {
    if (this.ruleTimer !== -1) clearTimeout(this.ruleTimer);
    this.ruleReads++;
    let reply: string | null = null;
    try {
      reply = await arcadiaCore.rules(argument);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Cannot read the live rule table');
    } finally {
      this.ruleReads--;
      if (!this.closing && this.ruleReads === 0) {
        // NAPI workers have no Tokio timer to evict the diagnostic snapshot.
        this.ruleTimer = setTimeout(() => {
          this.ruleTimer = -1;
          arcadiaCore.query('discard-rules', '');
        }, 5000);
      }
    }
    if (!this.closing) {
      this.publishStatus('reply', reply === null ? 'Rule query failed' : '', requestId, reply ?? '');
    }
  }

  /** Mode switches arrive as events: the extension owns the routing mode of
   * its own engine instance, and restarting the tunnel for one setting would
   * drop every connection the user has open. */
  private subscribeCommands(): void {
    this.subscriber = commonEventManager.createSubscriberSync({
      events: [COMMAND_EVENT], publisherBundleName: BUNDLE_NAME,
    });
    commonEventManager.subscribe(this.subscriber, (error, data) => {
      if (error) {
        this.closeTunnel('VPN command subscription failed');
        return;
      }
      const parameters = data.parameters as Record<string, Object> | undefined;
      const command = parameters?.command?.toString() ?? '';
      const requestId = parameters?.requestId?.toString() ?? '';
      if (command !== 'status' && parameters?.session?.toString() !== this.session) return;
      if (command === 'stop') {
        this.closeTunnel('');
        return;
      }
      if (!requestId) return;
      if (!this.running || this.closing) {
        if (command === 'status') this.publishStatus('running', 'VPN is changing state', requestId);
        return;
      }
      if (!arcadiaCore.isRunning()) {
        this.closeTunnel('VPN worker stopped unexpectedly');
        return;
      }
      if (command === 'rules') {
        this.readRules(requestId, parameters?.argument?.toString() ?? '');
        return;
      }
      if (command === 'speed-run') {
        this.measureSpeed(requestId, parameters?.argument?.toString() ?? '');
        return;
      }
      let reply: string | null = null;
      try {
        if (command === 'selector') {
          const group = parameters?.group?.toString() ?? '';
          const member = parameters?.member?.toString() ?? '';
          reply = member ? arcadiaCore.selector(group, member) : arcadiaCore.selector(group);
        } else if (command === 'set-mode') {
          const mode = parameters?.mode?.toString() ?? '';
          reply = arcadiaCore.setProxyMode(mode) === 0 ? mode : null;
        } else if (command === 'speed-tags' || command === 'speed-prepare' || command === 'speed-cancel') {
          if (command === 'speed-tags') {
            if (this.speedTagsTimer !== -1) clearTimeout(this.speedTagsTimer);
            this.speedTagsTimer = setTimeout(() => {
              this.speedTagsTimer = -1;
              arcadiaCore.query('discard-speed-tags', '');
            }, 5000);
          }
          reply = arcadiaCore.query(command, parameters?.argument?.toString() ?? '');
        } else if (command === 'status' || command === 'connections' || command === 'close' || command === 'close-all') {
          if (command === 'connections') {
            if (this.pageTimer !== -1) clearTimeout(this.pageTimer);
            this.pageTimer = setTimeout(() => {
              this.pageTimer = -1;
              arcadiaCore.query('discard', '');
            }, 5000);
          }
          reply = arcadiaCore.query(command, parameters?.argument?.toString() ?? '');
        }
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'VPN command failed: %{public}s', command);
      }
      this.publishStatus(command === 'status' ? 'running' : 'reply',
        reply === null ? 'Engine rejected the command' : '', requestId, reply ?? '');
    });
  }

  private publishStatus(state: string, error: string, requestId: string = '', payload: string = ''): void {
    try {
      commonEventManager.publish(STATUS_EVENT, {
        bundleName: BUNDLE_NAME,
        parameters: {
          state: state, error: error, requestId: requestId, session: this.session,
          payload: payload, profileId: this.profileId, pid: process.pid,
        },
      }, (publishError) => {
        if (publishError) {
          hilog.error(DOMAIN, TAG, 'Status publish failed: %{public}s', JSON.stringify(publishError));
        }
      });
    } catch (publishError) {
      hilog.error(DOMAIN, TAG, 'Status publish failed: %{public}s', JSON.stringify(publishError));
    }
  }
}
