import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { ArcadiaPlusPlugin } from '../plugins/ArcadiaPlusPlugin';
import { ProfileDocuments } from '../plugins/ProfileDocuments';
import { ProfileQrScanner } from '../plugins/ProfileQrScanner';

/** Registers UI-process channels and forwards ability visibility to the camera scanner. */
export default class EntryAbility extends FlutterAbility {
  private qrScanner: ProfileQrScanner | null = null;

  configureFlutterEngine(flutterEngine: FlutterEngine): void {
    super.configureFlutterEngine(flutterEngine);
    flutterEngine.getPlugins()?.add(new ArcadiaPlusPlugin());
    flutterEngine.getPlugins()?.add(new ProfileDocuments(this.context));
    this.qrScanner = new ProfileQrScanner(this.context);
    flutterEngine.getPlugins()?.add(this.qrScanner);
  }

  onForeground(): void {
    this.qrScanner?.onForeground();
    super.onForeground();
  }

  onBackground(): void {
    this.qrScanner?.onBackground();
    super.onBackground();
  }
}
