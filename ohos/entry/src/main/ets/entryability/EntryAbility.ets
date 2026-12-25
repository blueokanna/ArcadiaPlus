import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { ArcadiaPlusPlugin } from '../plugins/ArcadiaPlusPlugin';
import { ProfileDocuments } from '../plugins/ProfileDocuments';

/**
 * UI-process entry point.
 *
 * Register the VPN and document channels on the UI engine. The picker uses
 * this ability's context and never passes a document URI to the VPN extension.
 */
export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine): void {
    super.configureFlutterEngine(flutterEngine);
    flutterEngine.getPlugins()?.add(new ArcadiaPlusPlugin());
    flutterEngine.getPlugins()?.add(new ProfileDocuments(this.context));
  }
}
