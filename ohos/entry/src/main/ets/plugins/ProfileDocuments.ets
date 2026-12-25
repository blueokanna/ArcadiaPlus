import { FlutterPlugin, FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel,
  MethodResult } from '@ohos/flutter_ohos';
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';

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
    if (call.method !== 'pick' && call.method !== 'pickModule') {
      result.notImplemented();
    } else if (this.pending !== null) {
      result.error('busy', 'Document picker already open', null);
    } else {
      this.pending = result;
      this.pick(result, call.method === 'pickModule' ? 4 * 1024 * 1024 : LIMIT);
    }
  }

  private async pick(result: MethodResult, limit: number): Promise<void> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const uris = await new picker.DocumentViewPicker(this.context).select(options);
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
        result.error((error as Error).message === 'limit' ? 'limit' : 'read', 'Cannot read profile', null);
      }
    } finally {
      if (this.pending === result) this.pending = null;
    }
  }
}
