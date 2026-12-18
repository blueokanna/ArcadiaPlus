import { FlutterPluginBinding, MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';

/** Supply sandbox paths to path_provider on the OHOS Flutter SDK. */
export class AppDirectories implements MethodCallHandler {
  private channel: MethodChannel;
  private files: string;
  private cache: string;
  private temporary: string;

  constructor(binding: FlutterPluginBinding) {
    const context = binding.getApplicationContext().getApplicationContext();
    this.files = context.filesDir;
    this.cache = context.cacheDir;
    this.temporary = context.tempDir;
    this.channel = new MethodChannel(binding.getBinaryMessenger(), 'plugins.flutter.io/path_provider');
    this.channel.setMethodCallHandler(this);
  }

  detach(): void {
    this.channel.setMethodCallHandler(null);
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    switch (call.method) {
      case 'getApplicationSupportDirectory':
      case 'getApplicationDocumentsDirectory':
        result.success(this.files);
        break;
      case 'getApplicationCacheDirectory':
        result.success(this.cache);
        break;
      case 'getTemporaryDirectory':
        result.success(this.temporary);
        break;
      default:
        result.notImplemented();
    }
  }
}
