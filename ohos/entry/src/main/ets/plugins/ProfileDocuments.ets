import { FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel,
  MethodResult } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';

const LIMIT = 16 * 1024 * 1024;

/** Read the temporary picker grant in the UI process. Never persist a document URI. */
export class ProfileDocuments implements FlutterPlugin, MethodCallHandler {
  private context: common.UIAbilityContext;
  private channel: MethodChannel | null = null;
  private pending: MethodResult | null = null;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  getUniqueClassName(): string { return 'ProfileDocuments'; }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'com.arcadiaplus/profile_documents');
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.pending?.success(null);
    this.pending = null;
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    const method = call.method;
    if (method !== 'pick' && method !== 'pickModule' && method !== 'pickRules' &&
      method !== 'scanRules' && method !== 'pickFont' && method !== 'pickQrPhoto') {
      result.notImplemented();
    } else if (this.pending !== null) {
      result.error('busy', 'Document picker already open', null);
    } else {
      this.pending = result;
      if (method === 'scanRules') {
        this.scan(result);
      } else {
        this.pick(result, method);
      }
    }
  }

  private async scan(result: MethodResult): Promise<void> {
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true
      };
      const code = await scanBarcode.startScanForResult(this.context, options);
      if (this.pending === result) result.success(code.originalValue);
    } catch (error) {
      if (this.pending === result) result.error('scan', 'QR scan cancelled or unavailable', null);
    } finally {
      if (this.pending === result) this.pending = null;
    }
  }

  private async pick(result: MethodResult, method: string): Promise<void> {
    const limit = method === 'pickModule' ? 4 * 1024 * 1024 : method === 'pickRules' ? 2 * 1024 * 1024 : LIMIT;
    try {
      let uris: string[];
      if (method === 'pickQrPhoto') {
        const options = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
        options.maxSelectNumber = 1;
        options.isEditSupported = false;
        uris = (await new photoAccessHelper.PhotoViewPicker().select(options)).photoUris;
      } else {
        const options = new picker.DocumentSelectOptions();
        options.maxSelectNumber = 1;
        uris = await new picker.DocumentViewPicker(this.context).select(options);
      }
      if (this.pending !== result) return;
      if (!uris.length) {
        result.success(null);
        return;
      }
      const file = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
      let name = '';
      let data = new Uint8Array(0);
      let used = 0;
      try {
        name = file.name;
        const size = (await fs.stat(file.fd)).size;
        if (size > limit) throw new Error('limit');
        data = new Uint8Array(size);
        const chunk = new ArrayBuffer(Math.min(65536, Math.max(4096, size)));
        while (this.pending === result) {
          const n = await fs.read(file.fd, chunk);
          if (n === 0) break;
          if (used + n > limit) throw new Error('limit');
          if (used + n > data.length) {
            const grown = new Uint8Array(Math.min(limit, Math.max(used + n, data.length * 2)));
            grown.set(data);
            data = grown;
          }
          data.set(new Uint8Array(chunk, 0, n), used);
          used += n;
        }
      } finally {
        await fs.close(file);
      }
      if (this.pending === result) {
        const payload: Array<string | Uint8Array> = [name, new Uint8Array(data.buffer, 0, used)];
        result.success(payload);
      }
    } catch (error) {
      if (this.pending === result) {
        const message = method === 'pickQrPhoto' ? 'Cannot read photo' :
          method === 'pickFont' ? 'Cannot read font' : 'Cannot read profile';
        result.error((error as Error).message === 'limit' ? 'limit' : 'read', message, null);
      }
    } finally {
      if (this.pending === result) this.pending = null;
    }
  }
}
