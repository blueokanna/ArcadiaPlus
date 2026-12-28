import { FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel,
  MethodResult, SurfaceTextureEntry, TextureRegistry } from '@ohos/flutter_ohos';
import { abilityAccessCtrl, common, PermissionRequestResult } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { customScan, scanBarcode, scanCore } from '@kit.ScanKit';

export class ProfileQrScanner implements FlutterPlugin, MethodCallHandler {
  private context: common.UIAbilityContext;
  private channel: MethodChannel | null = null;
  private registry: TextureRegistry | null = null;
  private textureId: number | null = null;
  private pendingStart: MethodResult | null = null;
  private permissionRequest: Promise<PermissionRequestResult> | null = null;
  private foreground: boolean = true;
  private initialized: boolean = false;
  private scanStarted: boolean = false;
  private stopping: Promise<boolean> | null = null;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  getUniqueClassName(): string { return 'ProfileQrScanner'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.registry = binding.getTextureRegistry();
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.arcadiaplus/profile_qr');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.stop();
    // The renderer is only valid during this detach callback.
    this.unregisterTexture();
    this.registry = null;
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onForeground(): void {
    this.foreground = true;
  }

  onBackground(): void {
    this.foreground = false;
    if (this.scanStarted) this.stop();
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    if (call.method === 'start') {
      if (this.pendingStart !== null || this.textureId !== null || this.stopping !== null) {
        result.error('busy', 'Camera scanner is busy', null);
        return;
      }
      if (!this.foreground) {
        result.error('cancelled', 'Camera start cancelled', null);
        return;
      }
      this.pendingStart = result;
      this.start(result);
    } else if (call.method === 'stop') {
      const channel = this.channel;
      this.stop().then((released: boolean) => {
        if (this.channel !== channel) return;
        if (released) {
          result.success(null);
        } else {
          result.error('stop_failed', 'Cannot release camera scanner', null);
        }
      });
    } else {
      result.notImplemented();
    }
  }

  private async start(result: MethodResult): Promise<void> {
    const channel = this.channel;
    let request: Promise<PermissionRequestResult> | null = null;
    try {
      if (this.initialized && !(await this.cleanUp())) {
        if (this.pendingStart === result) result.error('stop_failed', 'Cannot release camera scanner', null);
        return;
      }
      if (this.pendingStart !== result) return;
      request = this.permissionRequest ?? abilityAccessCtrl.createAtManager()
        .requestPermissionsFromUser(this.context, ['ohos.permission.CAMERA']);
      this.permissionRequest = request;
      const permission = await request;
      if (this.pendingStart !== result) return;
      if (permission.authResults[0] !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        result.error('permission_denied', 'Camera permission denied', null);
        return;
      }
      if (!this.foreground) {
        result.error('cancelled', 'Camera start cancelled', null);
        return;
      }
      const registry = this.registry;
      if (registry === null) throw new Error('Texture registry unavailable');
      const screen = display.getDefaultDisplaySync();
      const landscape = screen.width > screen.height;
      const width = landscape ? 640 : 360;
      const height = landscape ? 360 : 640;
      const textureId = registry.getTextureId();
      this.textureId = textureId;
      const texture: SurfaceTextureEntry = registry.registerTexture(textureId);
      const surfaceId = texture.getSurfaceId();
      if (surfaceId <= 0) throw new Error('Camera preview surface unavailable');
      const preview: customScan.ViewControl = { width, height, surfaceId: surfaceId.toString() };
      const options: scanBarcode.ScanOptions = { scanTypes: [scanCore.ScanType.QR_CODE] };
      customScan.init(options);
      this.initialized = true;
      customScan.start(preview, (error: BusinessError, scans: scanBarcode.ScanResult[]) => {
        this.onScan(textureId, error, scans);
      });
      this.scanStarted = true;
      result.success(new Map<string, number>([['textureId', textureId], ['width', width], ['height', height]]));
    } catch (error) {
      if (this.pendingStart === result) {
        this.pendingStart = null;
        await this.stop();
        if (this.channel === channel) result.error('camera_unavailable', 'Camera scanner unavailable', null);
      }
    } finally {
      if (this.permissionRequest === request) this.permissionRequest = null;
      if (this.pendingStart === result) this.pendingStart = null;
    }
  }

  private onScan(textureId: number, error: BusinessError, scans: scanBarcode.ScanResult[]): void {
    if (!this.scanStarted || this.textureId !== textureId || this.stopping !== null) return;
    if (error) {
      this.reportScanError();
      return;
    }
    const codes: string[] = [];
    for (const scan of scans) {
      if (scan.scanType === scanCore.ScanType.QR_CODE && scan.originalValue.length > 0) {
        codes.push(scan.originalValue);
      }
    }
    if (codes.length > 0) this.channel?.invokeMethod('codes', codes);
    try {
      customScan.rescan();
    } catch (error) {
      this.reportScanError();
    }
  }

  private reportScanError(): void {
    this.channel?.invokeMethod('error', 'camera_unavailable');
    this.stop();
  }

  private stop(): Promise<boolean> {
    const start = this.pendingStart;
    this.pendingStart = null;
    start?.error('cancelled', 'Camera start cancelled', null);
    return this.cleanUp();
  }

  private async cleanUp(): Promise<boolean> {
    const release = this.stopping ?? this.releaseResources();
    this.stopping = release;
    try {
      return await release;
    } finally {
      if (this.stopping === release) this.stopping = null;
    }
  }

  private async releaseResources(): Promise<boolean> {
    let released = true;
    if (this.initialized) {
      try {
        await customScan.stop();
      } catch (error) {
        // Scan Kit can reject stop after a failed start. Still attempt release.
      }
      try {
        await customScan.release();
      } catch (error) {
        released = false;
      }
      this.initialized = this.scanStarted && !released;
      this.scanStarted = this.initialized;
    }
    return this.unregisterTexture() && released;
  }

  private unregisterTexture(): boolean {
    try {
      if (this.textureId !== null) this.registry?.unregisterTexture(this.textureId);
      this.textureId = null;
      return true;
    } catch (error) {
      return false;
    }
  }
}
