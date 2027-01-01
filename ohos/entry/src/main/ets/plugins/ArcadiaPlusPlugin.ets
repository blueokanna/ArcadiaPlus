import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
} from '@ohos/flutter_ohos';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { commonEventManager, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { vpnExtension } from '@kit.NetworkKit';
import { appManager, bundleManager, Want } from '@kit.AbilityKit';
import { process, util } from '@kit.ArkTS';
import { AppDirectories } from './AppDirectories';

const TAG = 'ArcadiaPlusPlugin';
const DOMAIN = 0x0000;
const BUNDLE_NAME = 'com.blueokanna.arcadiaplus';
const VPN_ABILITY = 'ArcadiaPlusVpnAbility';

const STATUS_EVENT = 'com.arcadiaplus.VPN_STATUS';
const COMMAND_EVENT = 'com.arcadiaplus.VPN_COMMAND';

/** How long a start may take before the UI gives up waiting for the
 * extension's status event. Generous on purpose: the first start shows the
 * system's VPN authorization dialog, and that is the user's to answer. */
const START_TIMEOUT_MS = 60000;
/** Stopping is a local teardown; it has no dialog to wait for. */
const STOP_TIMEOUT_MS = 10000;

interface StartOptions {
  mode: string;
  configPath: string;
  geoipPath?: string;
  logPath?: string;
}

interface VpnCommand {
  command: string;
  session?: string;
  requestId?: string;
  group?: string;
  member?: string;
  mode?: string;
  argument?: string;
}

interface PendingCommand {
  timer: number;
  result: MethodResult;
}

interface VpnSnapshot {
  session: string;
  profileId: string;
  data: string;
}

interface VpnCommandResult {
  success: boolean;
  error?: string;
  session?: string;
}

interface DeviceInfoPayload {
  brand: string;
  manufacturer: string;
  model: string;
  device: string;
  display: string;
  osFullName: string;
  sdkApiVersion: string;
}

/**
 * Bridges the `com.arcadiaplus/ohos_proxy` channel to the HarmonyOS VPN stack.
 *
 * This class lives in the UI process and owns no data path: it starts and
 * stops the `VpnExtensionAbility`, forwards the staged engine paths, and
 * mirrors the extension's status events so `vpnSnapshot` reports what the
 * extension actually said. The tunnel, the engine and the packet path all
 * live in the extension process — see `ArcadiaPlusVpnAbility`.
 */
export class ArcadiaPlusPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private subscriber: commonEventManager.CommonEventSubscriber | null = null;
  private directories: AppDirectories | null = null;
  private running = false;
  private session = '';
  private observedSession = '';
  private observedPid = -1;
  private requestedStop = '';
  private finishing = 0;
  private commands: Map<string, PendingCommand> = new Map();
  private sequence = 0;
  private statusId = '';
  private statusTimer = -1;
  private statusWaiters: MethodResult[] = [];
  private pendingStart: ((success: boolean, error: string) => void) | null = null;
  private pendingStop: ((success: boolean, error: string) => void) | null = null;
  private startTimer = -1;
  private stopTimer = -1;

  getUniqueClassName(): string {
    return 'ArcadiaPlusPlugin';
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.handleMethodCall(call, result);
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.directories = new AppDirectories(binding);
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.arcadiaplus/ohos_proxy');
    this.channel.setMethodCallHandler(this);

    this.ensureSubscriber();
    hilog.info(DOMAIN, TAG, 'ArcadiaPlus plugin attached to engine');
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.directories?.detach();
    this.directories = null;
    this.finishing = 0;
    this.cancelCommands();
    this.settleStatus(null);
    this.running = false;
    this.session = '';
    this.settleStart(false, 'UI engine detached');
    this.settleStop(false, 'UI engine detached');
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    if (this.subscriber !== null) {
      try {
        commonEventManager.unsubscribe(this.subscriber, (error) => {
          if (error) hilog.warn(DOMAIN, TAG, 'Status unsubscribe failed');
        });
      } catch (error) {
        hilog.warn(DOMAIN, TAG, 'Status unsubscribe failed');
      }
      this.subscriber = null;
    }
    hilog.info(DOMAIN, TAG, 'ArcadiaPlus plugin detached from engine');
  }

  private handleMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'startVpn':
        this.startVpn(call, result);
        break;
      case 'stopVpn':
        this.stopVpn(this.argument(call, 'session'), result);
        break;
      case 'vpnSnapshot':
        this.statusWaiters.push(result);
        this.requestStatus();
        break;
      case 'selector':
      case 'speed-tags':
      case 'speed-prepare':
      case 'speed-run':
      case 'latency':
      case 'speed-cancel':
      case 'rules':
      case 'connections':
      case 'close':
      case 'close-all':
      case 'set-mode':
        this.command(call, result);
        break;
      case 'getDeviceInfo':
        this.getDeviceInfo(result);
        break;
      case 'getUpdateVersion':
        this.getUpdateVersion(result);
        break;
      default:
        result.notImplemented();
    }
  }

  private getUpdateVersion(result: MethodResult): void {
    try {
      const bundle = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      result.success([bundle.versionName, bundle.versionCode.toString()]);
    } catch (error) {
      result.error('update_version', 'Could not read the installed HarmonyOS version', null);
    }
  }

  private argument(call: MethodCall, name: string): string {
    try {
      const value = call.argument(name) as string | undefined;
      return typeof value === 'string' ? value : '';
    } catch (error) {
      return '';
    }
  }

  private sendCommand(parameters: VpnCommand, failed: () => void): void {
    try {
      commonEventManager.publish(COMMAND_EVENT, { bundleName: BUNDLE_NAME, parameters: parameters },
        (error) => { if (error) failed(); });
    } catch (error) {
      failed();
    }
  }

  private startVpn(call: MethodCall, result: MethodResult): void {
    if (!this.ensureSubscriber() || this.running || this.finishing || this.statusTimer !== -1 ||
      this.pendingStop !== null || this.pendingStart !== null) {
      const outcome: VpnCommandResult = {
        success: false,
        error: 'another VPN session is active or changing state',
      };
      result.success(outcome);
      return;
    }

    const configPath = this.argument(call, 'configPath');
    if (configPath.length === 0) {
      const outcome: VpnCommandResult = {
        success: false,
        error: 'no engine config path was provided to the VPN start request',
      };
      result.success(outcome);
      return;
    }

    const options: StartOptions = {
      mode: this.argument(call, 'mode') || 'rule',
      configPath: configPath,
      geoipPath: this.argument(call, 'geoipPath'),
      logPath: this.argument(call, 'logPath'),
    };

    this.settleStatus(false);
    const session = util.generateRandomUUID();
    this.session = session;
    this.pendingStart = (success: boolean, error: string) => {
      const outcome: VpnCommandResult = { success: success, error: error, session: session };
      result.success(outcome);
    };

    const want: Want = {
      deviceId: '',
      bundleName: BUNDLE_NAME,
      abilityName: VPN_ABILITY,
      parameters: {
        session: session,
        deadline: systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) + START_TIMEOUT_MS,
        mode: options.mode,
        profileId: this.argument(call, 'profileId'),
        configPath: options.configPath,
        geoipPath: options.geoipPath ?? '',
        logPath: options.logPath ?? '',
      },
    };

    this.startTimer = setTimeout(() => {
      this.startTimer = -1;
      if (this.session !== session || !this.pendingStart) return;
      // A missing acknowledgement does not authorize stopping another session.
      this.requestedStop = session;
      this.sendCommand({ command: 'stop', session: session }, () => {});
      this.settleStart(false, 'Timed out waiting for the VPN extension to report ready');
    }, START_TIMEOUT_MS);
    this.launch(want, session);
  }

  private async launch(want: Want, session: string): Promise<void> {
    try {
      await vpnExtension.startVpnExtensionAbility(want);
    } catch (error) {
      if (this.session !== session || this.finishing || this.pendingStart === null) return;
      this.session = '';
      this.settleStart(false, `the system refused the VPN start: ${(error as Error).message}`);
      this.settleStop(true, '');
    }
  }

  private stopVpn(expectedSession: string, result: MethodResult): void {
    if (!this.running && !this.session) {
      const outcome: VpnCommandResult = { success: true };
      result.success(outcome);
      return;
    }

    if (!expectedSession || expectedSession !== this.session || !this.ensureSubscriber()) {
      result.error('vpn_session', 'Cannot confirm the VPN session to stop', null);
      return;
    }
    if (this.pendingStop !== null || this.finishing) {
      const outcome: VpnCommandResult = {
        success: false,
        error: 'a VPN stop is already in flight',
      };
      result.success(outcome);
      return;
    }

    this.pendingStop = (success: boolean, error: string) => {
      const outcome: VpnCommandResult = { success: success, error: error };
      result.success(outcome);
    };

    this.settleStatus(null);
    const session = this.session;
    // The system stop API targets the ability by name. Only invoke it after
    // the matching session confirms teardown, never for an unanswered request.
    this.stopTimer = setTimeout(() => {
      if (this.session === session) this.settleStop(false, 'VPN stop was not acknowledged');
    }, STOP_TIMEOUT_MS);
    this.cancelCommands();
    this.requestedStop = session;
    this.sendCommand({ command: 'stop', session: session }, () => {
      if (this.session === session && !this.finishing) this.settleStop(false, 'Cannot deliver stop command');
    });
  }

  private async finishExtension(failure: string): Promise<void> {
    if (this.finishing || !this.session) return;
    const request = ++this.sequence;
    this.finishing = request;
    if (this.startTimer !== -1) clearTimeout(this.startTimer);
    this.startTimer = -1;
    if (this.stopTimer !== -1) clearTimeout(this.stopTimer);
    this.cancelCommands();
    this.settleStatus(null);
    this.stopTimer = setTimeout(() => {
      if (this.finishing !== request) return;
      this.finishing = 0;
      this.settleStart(false, failure || 'VPN shutdown timed out');
      this.settleStop(false, 'System VPN shutdown timed out');
    }, STOP_TIMEOUT_MS);
    const want: Want = { deviceId: '', bundleName: BUNDLE_NAME, abilityName: VPN_ABILITY };
    try {
      await vpnExtension.stopVpnExtensionAbility(want);
      if (this.finishing !== request) return;
      this.finishing = 0;
      this.running = false;
      this.session = '';
      this.settleStart(false, failure || 'VPN stopped during startup');
      this.settleStop(failure.length === 0, failure);
    } catch (error) {
      if (this.finishing !== request) return;
      this.finishing = 0;
      const message = `the system refused the VPN stop: ${(error as Error).message}`;
      this.settleStart(false, failure || message);
      this.settleStop(false, message);
    }
  }

  private command(call: MethodCall, result: MethodResult): void {
    const session = this.argument(call, 'session');
    if (!session || session !== this.session || !this.running || this.finishing || this.pendingStop ||
      !this.ensureSubscriber()) {
      result.error('vpn_session', 'The VPN session is no longer available', null);
      return;
    }
    const request = `${Date.now()}-${++this.sequence}`;
    const pending: PendingCommand = {
      result: result,
      timer: setTimeout(() => this.settleCommand(request, '', 'VPN command timed out'),
        call.method === 'latency' ? 65000 : call.method === 'speed-run' ? 55000 : 5000),
    };
    this.commands.set(request, pending);
    this.sendCommand({
      command: call.method, session: session, requestId: request,
      group: this.argument(call, 'group'), member: this.argument(call, 'member'),
      mode: this.argument(call, 'mode'), argument: this.argument(call, 'argument'),
    }, () => this.settleCommand(request, '', 'Cannot deliver VPN command'));
  }

  private settleCommand(request: string, payload: string, error: string): void {
    const pending = this.commands.get(request);
    if (!pending) return;
    this.commands.delete(request);
    clearTimeout(pending.timer);
    if (error || !payload) pending.result.error('vpn_command', error || 'Missing VPN reply', null);
    else pending.result.success(payload);
  }

  private cancelCommands(): void {
    this.commands.forEach((pending: PendingCommand, request: string) => {
      this.settleCommand(request, '', 'VPN session ended');
    });
  }

  private settleStatus(running: boolean | null, snapshot?: VpnSnapshot): void {
    if (this.statusTimer !== -1) clearTimeout(this.statusTimer);
    this.statusTimer = -1;
    this.statusId = '';
    const pending = this.statusWaiters;
    this.statusWaiters = [];
    pending.forEach((result: MethodResult) => {
      if (running === null) result.error('vpn_status', 'VPN status unavailable', null);
      else result.success(snapshot ?? null);
    });
  }

  private requestStatus(): void {
    if (this.finishing || this.pendingStart !== null || this.pendingStop !== null || !this.ensureSubscriber()) {
      this.settleStatus(null);
      return;
    }
    if (this.statusTimer !== -1) return;
    const requestId = `${Date.now()}-${++this.sequence}`;
    this.statusId = requestId;
    this.statusTimer = setTimeout(() => {
      if (this.statusId !== requestId) return;
      if (!this.running || this.observedSession !== this.session) {
        this.settleStatus(this.running || this.session.length > 0 ? null : false);
        return;
      }
      this.statusTimer = setTimeout(() => {
        if (this.statusId === requestId) this.settleStatus(null);
      }, 1000);
      this.checkProcessExit(requestId, this.session);
    }, 1500);
    this.sendCommand({ command: 'status', requestId: requestId }, () => {
      if (requestId === this.statusId) this.settleStatus(null);
    });
  }

  // Only trust a missing PID if the same application process list previously
  // exposed the extension. Some systems only expose the calling process.
  private async observeProcess(session: string, pid: number): Promise<void> {
    if (!Number.isInteger(pid) || pid <= 0 || pid === process.pid) return;
    try {
      const processes = await appManager.getRunningProcessInformation();
      if (this.session === session && this.running && processes.some(item => item.pid === pid)) {
        this.observedSession = session;
        this.observedPid = pid;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Cannot observe VPN process');
    }
  }

  private async checkProcessExit(request: string, session: string): Promise<void> {
    try {
      const processes = await appManager.getRunningProcessInformation();
      if (request !== this.statusId || session !== this.session) return;
      if (processes.some(item => item.pid === process.pid) && !processes.some(item => item.pid === this.observedPid)) {
        this.running = false;
        this.session = '';
        this.cancelCommands();
        this.settleStatus(false);
        return;
      }
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Cannot verify VPN process exit');
    }
    if (request === this.statusId) this.settleStatus(null);
  }

  private ensureSubscriber(): boolean {
    if (this.subscriber !== null) return true;
    try {
      this.subscribeStatus();
      return true;
    } catch (error) {
      this.subscriber = null;
      hilog.error(DOMAIN, TAG, 'Cannot subscribe to VPN status');
      return false;
    }
  }

  private subscribeStatus(): void {
    const subscriber = commonEventManager.createSubscriberSync({
      events: [STATUS_EVENT], publisherBundleName: BUNDLE_NAME,
    });
    this.subscriber = subscriber;
    commonEventManager.subscribe(subscriber, (error, data) => {
      if (this.channel === null || this.subscriber !== subscriber) return;
      if (error) {
        this.subscriber = null;
        this.cancelCommands();
        this.settleStatus(null);
        return;
      }
      const parameters = data.parameters as Record<string, Object> | undefined;
      const state = parameters?.state?.toString() ?? '';
      const detail = parameters?.error?.toString() ?? '';
      const session = parameters?.session?.toString() ?? '';
      const request = parameters?.requestId?.toString() ?? '';
      if (!session) return;
      const payload = parameters?.payload?.toString() ?? '';
      if (state === 'running' && request.length > 0 && request === this.statusId) {
        if (detail || !payload) {
          this.settleStatus(null);
          return;
        }
        const changed = this.session !== session || !this.running;
        if (changed) this.cancelCommands();
        this.session = session;
        this.running = true;
        if (changed) this.observeProcess(session, Number(parameters?.pid));
        this.settleStatus(true, {
          session: session, profileId: parameters?.profileId?.toString() ?? '', data: payload,
        });
        return;
      }
      if (session !== this.session || this.finishing) return;
      if (state === 'reply') {
        this.settleCommand(request, payload, detail);
      } else if (state === 'started' && this.requestedStop === session) {
        this.sendCommand({ command: 'stop', session: session }, () => {});
      } else if (state === 'started' && this.pendingStart !== null && this.pendingStop === null) {
        this.running = true;
        this.observeProcess(session, Number(parameters?.pid));
        this.settleStart(true, '');
      } else if (state === 'failed' || state === 'stop-failed') {
        if (state === 'failed') {
          this.running = false;
          if (!this.pendingStart && !this.pendingStop) this.channel.invokeMethod('vpnStopped', session);
        }
        this.finishExtension(detail || 'VPN extension failed');
      } else if (state === 'stopped') {
        this.cancelCommands();
        this.running = false;
        this.settleStatus(false);
        // Resolve the matching stop only after the system has also accepted
        // termination of the extension ability.
        if (this.requestedStop === session) {
          this.requestedStop = '';
          if (!this.pendingStop) this.channel.invokeMethod('vpnStopped', session);
          this.finishExtension('');
        } else {
          this.session = '';
          this.channel.invokeMethod('vpnStopped', session);
          this.settleStart(false, 'VPN extension stopped');
        }
      }
    });
  }

  private settleStart(success: boolean, error: string): void {
    if (this.startTimer !== -1) {
      clearTimeout(this.startTimer);
      this.startTimer = -1;
    }
    const pending = this.pendingStart;
    this.pendingStart = null;
    if (pending !== null) {
      pending(success, error);
    }
  }

  private settleStop(success: boolean, error: string): void {
    if (this.stopTimer !== -1) {
      clearTimeout(this.stopTimer);
      this.stopTimer = -1;
    }
    const pending = this.pendingStop;
    this.pendingStop = null;
    if (pending !== null) {
      pending(success, error);
    }
  }

  private getDeviceInfo(result: MethodResult): void {
    try {
      const info: DeviceInfoPayload = {
        brand: deviceInfo.brand,
        manufacturer: deviceInfo.manufacture,
        model: deviceInfo.productModel,
        device: deviceInfo.deviceType,
        display: deviceInfo.displayVersion,
        osFullName: deviceInfo.osFullName,
        sdkApiVersion: deviceInfo.sdkApiVersion.toString(),
      };

      hilog.info(DOMAIN, TAG, 'Device info: %{public}s', JSON.stringify(info));
      result.success(info);
    } catch (error) {
      hilog.error(DOMAIN, TAG, 'Failed to get device info: %{public}s', JSON.stringify(error));
      result.error('DEVICE_INFO_ERROR', 'Failed to get device info', error);
    }
  }
}
