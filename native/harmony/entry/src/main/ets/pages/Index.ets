import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { display } from '@kit.ArkUI';
import { BusinessError, pasteboard, settings } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import * as native from 'libarcadia_host.so';

interface CanvasNode {
  id: string;
  label: string;
  token: string | null;
  enabled: boolean;
  selected: boolean;
  bounds: number[];
}

interface CanvasSemantics {
  nodes: CanvasNode[];
}

@CustomDialog
struct SubscriptionDialog {
  controller: CustomDialogController;
  title: string = '';
  cancelLabel: string = '';
  importLabel: string = '';
  submit: (url: string) => void = () => {};
  @State private url: string = '';

  build() {
    Column({ space: 16 }) {
      Text(this.title).fontSize(22).fontWeight(FontWeight.Medium);
      TextInput({ placeholder: 'https://', text: this.url })
        .maxLength(8192).type(InputType.URL).onChange((url: string) => this.url = url);
      Row({ space: 8 }) {
        Button(this.cancelLabel).onClick(() => this.controller.close());
        Button(this.importLabel).enabled(this.url.trim().length > 0).onClick(() => {
          this.controller.close();
          this.submit(this.url);
        });
      }.width('100%').justifyContent(FlexAlign.End);
    }.width('100%').padding(24).alignItems(HorizontalAlign.Start);
  }
}

@CustomDialog
struct PasteProfileDialog {
  controller: CustomDialogController;
  title: string = '';
  cancelLabel: string = '';
  submit: () => void = () => {};

  build() {
    Column({ space: 16 }) {
      Text(this.title).fontSize(22).fontWeight(FontWeight.Medium);
      Row({ space: 8 }) {
        Button(this.cancelLabel).onClick(() => this.controller.close());
        PasteButton().onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
          if (result !== PasteButtonOnClickResult.SUCCESS) return;
          this.submit();
          this.controller.close();
        });
      }.width('100%').justifyContent(FlexAlign.End);
    }.width('100%').padding(24).alignItems(HorizontalAlign.Start);
  }
}

@Entry
@Component
struct Index {
  @State private nodes: CanvasNode[] = [];
  @State private opened: boolean = false;
  @State private failed: boolean = false;
  @State private canvasFailed: boolean = false;
  private shown: boolean = false;
  private choosing: boolean = false;
  private subscriptionDialog: CustomDialogController | undefined = undefined;
  private deadline: number = -1;
  private pointer: number = -1;
  private onDisplayChange = (_displayId: number): void => this.configure();
  private onConfiguration = (): void => this.configure();

  aboutToAppear(): void {
    const context = this.context();
    this.opened = native.open(context.filesDir, (event: number) => {
      if (!this.opened) return;
      if (event === 0) this.read();
      if (event === 1) this.canvasFailed = true;
      if (event === 2 && this.shown) this.readSemantics();
    });
    this.failed = !this.opened;
    try { display.on('change', this.onDisplayChange); } catch (_) {}
    context.eventHub.on('arcadia.environment', this.onConfiguration);
    this.configure();
  }

  onPageShow(): void {
    this.shown = true;
    native.setVisible(this.opened && !this.canvasFailed);
    this.configure();
  }

  onPageHide(): void {
    this.shown = false;
    this.cancelTouch();
    this.cancelDeadline();
    native.setVisible(false);
  }

  aboutToDisappear(): void {
    this.shown = false;
    this.opened = false;
    this.subscriptionDialog?.close();
    this.cancelDeadline();
    this.context().eventHub.off('arcadia.environment', this.onConfiguration);
    try { display.off('change', this.onDisplayChange); } catch (_) {}
    native.detach();
  }

  onBackPress(): boolean {
    if (!this.opened || !native.back()) return false;
    this.read();
    return true;
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private local(english: string, chinese: string): string {
    return this.context().config.language?.startsWith('zh') ? chinese : english;
  }

  private configure(): void {
    if (!this.opened) return;
    const context = this.context();
    const dark = context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    let refresh = 60;
    let reduced = false;
    try { refresh = display.getDefaultDisplaySync().refreshRate; } catch (_) {}
    try { reduced = Number(settings.getValueSync(context, settings.display.ANIMATOR_DURATION_SCALE, '1')) === 0; } catch (_) {}
    native.environment(context.config.language ?? '', dark, reduced, this.getUIContext().vp2px(1), refresh);
    this.read();
  }

  private cancelDeadline(): void {
    if (this.deadline >= 0) clearTimeout(this.deadline);
    this.deadline = -1;
  }

  private read(): void {
    if (!this.opened || !this.shown) return;
    this.cancelDeadline();
    const delay = native.poll();
    if (delay >= 0) this.deadline = setTimeout(() => this.read(), delay);
  }

  private readSemantics(): void {
    const data = native.semantics();
    if (data !== undefined) this.nodes = (JSON.parse(data) as CanvasSemantics).nodes;
  }

  private activate(node: CanvasNode): void {
    if (node.token === null || !node.enabled) return;
    const action = native.action(node.token);
    this.read();
    this.handleAction(action);
  }

  private cancelTouch(): void {
    if (this.pointer >= 0) native.input(3, 0, 0);
    this.pointer = -1;
  }

  private touch(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) {
      this.cancelTouch();
      return;
    }
    if (event.type === TouchType.Down && this.pointer < 0 && event.changedTouches.length > 0) {
      this.pointer = event.changedTouches[0].id;
    }
    const touch = event.changedTouches.find((item: TouchObject) => item.id === this.pointer);
    if (touch === undefined) return;
    const kind = event.type === TouchType.Down ? 0 : event.type === TouchType.Move ? 1 : 2;
    const context = this.getUIContext();
    const action = native.input(kind, context.vp2px(touch.x), context.vp2px(touch.y));
    if (kind === 2) {
      this.pointer = -1;
      this.read();
      this.handleAction(action);
    }
  }

  private handleAction(action: number): void {
    if (action === 1) this.pickProfile();
    if (action === 7) this.pickProfile(true);
    if (action === 8) this.scanQr();
    if (action === 3) {
      this.subscriptionDialog = new CustomDialogController({
        builder: PasteProfileDialog({
          title: this.local('Import from Clipboard', '从剪贴板导入'),
          cancelLabel: this.local('Cancel', '取消'),
          submit: () => { this.pasteProfile(); }
        })
      });
      this.subscriptionDialog.open();
    }
    if (action === 4) {
      const text = native.takeClipboard();
      if (text !== undefined) {
        pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
          .catch(() => this.getUIContext().getPromptAction().showToast({ message: this.local('The clipboard is unavailable', '无法访问剪贴板') }));
      }
    }
    if (action === 2) {
      this.subscriptionDialog = new CustomDialogController({
        builder: SubscriptionDialog({
          title: this.local('Subscription URL', '订阅网址'),
          cancelLabel: this.local('Cancel', '取消'),
          importLabel: this.local('Import', '导入'),
          submit: (url: string) => {
            if (!this.opened) return;
            native.importSubscription(url);
            this.read();
          }
        })
      });
      this.subscriptionDialog.open();
    }
  }

  private async pasteProfile(): Promise<void> {
    let text: string = '';
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      text = data.getPrimaryText();
    } catch (_) {
      text = '';
    }
    if (this.opened) {
      native.importClipboard(text);
      this.read();
    }
  }

  private async scanQr(): Promise<void> {
    if (this.choosing) return;
    this.choosing = true;
    try {
      const result = await scanBarcode.startScanForResult(this.context(), {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableAlbum: false
      });
      if (this.opened) native.scanQr(result.originalValue);
    } catch (error) {
      if (this.opened && (error as BusinessError).code !== 1000500002) native.scanQr();
    } finally {
      this.choosing = false;
      this.read();
    }
  }

  private async pickProfile(imagesOnly: boolean = false): Promise<void> {
    if (this.choosing) return;
    this.choosing = true;
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      if (imagesOnly) options.fileSuffixFilters = [this.local('QR images', '二维码图片') + '|.png,.jpg,.jpeg'];
      const result = await new picker.DocumentViewPicker(this.context()).select(options);
      if (result.length === 0 || !this.opened) return;
      const file = await fileIo.open(result[0], fileIo.OpenMode.READ_ONLY);
      try {
        const uri = result[0];
        if (this.opened) native.importProfile(file.fd, decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1)));
      } finally {
        await fileIo.close(file);
      }
    } catch (_) {
      if (this.opened) native.importProfile(-1, '');
    } finally {
      this.choosing = false;
      this.read();
    }
  }

  @Builder
  private semanticControl(node: CanvasNode) {
    Stack() {
      if (node.token === null) {
        Text().width('100%').height('100%').accessibilityLevel('yes').accessibilityText(node.label);
      } else {
        Button({ type: ButtonType.Normal, stateEffect: false }) {}
          .width('100%').height('100%').padding(0).backgroundColor(Color.Transparent)
          .enabled(node.enabled).accessibilityText(node.label).accessibilitySelected(node.selected)
          .onClick(() => this.activate(node));
      }
    }
    .width(this.getUIContext().px2vp(node.bounds[2] - node.bounds[0]))
    .height(this.getUIContext().px2vp(node.bounds[3] - node.bounds[1]))
    .position({ x: this.getUIContext().px2vp(node.bounds[0]), y: this.getUIContext().px2vp(node.bounds[1]) })
    .hitTestBehavior(HitTestMode.None);
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.opened && !this.canvasFailed) {
        XComponent({ id: 'arcadiapro-canvas', type: XComponentType.TEXTURE, libraryname: 'arcadia_host' })
          .width('100%').height('100%').accessibilityLevel('no')
          .onTouch((event: TouchEvent) => this.touch(event));
        ForEach(this.nodes, (node: CanvasNode) => { this.semanticControl(node); }, (node: CanvasNode) => node.id);
        if (this.nodes.length === 0) {
          LoadingProgress().width(28).height(28).align(Alignment.Center).hitTestBehavior(HitTestMode.None);
        }
      } else if (this.failed) {
        Text(this.local('The application engine could not start.', '无法启动应用内核。')).padding(20);
      } else if (this.canvasFailed) {
        Text(this.local('Vulkan canvas unavailable', 'Vulkan 画布不可用')).padding(20);
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.launch_background'));
  }
}
