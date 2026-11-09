import {
  CangHuiKeyPacket,
  CangHuiPointerInput,
  CangHuiSurfaceIngress,
  CangHuiXComponentHost
} from './host/CangHuiHost';
import {
  CangHuiCaretRect,
  CangHuiComposition,
  CangHuiSelection,
  CangHuiTextInputSession
} from './host/CangHuiTextInputHost';
// Consumer-owned NAPI module built from the Cangjie package plus the native bridge.
import { attachFromSurfaceId, startSample, surfaceDestroyed } from 'libcanghui_sample_surface.so';

/**
 * Bridges the generated generation-safe host to the native bridge.
 *
 * `nativeWindow` carries the ArkTS surface id in this sample; the native bridge
 * resolves the real OHNativeWindow from it and publishes the SDL surface
 * properties that the Harmony provider's renderer consumes.
 */
class SampleSurfaceIngress implements CangHuiSurfaceIngress {
  attach(nativeWindow: bigint, pixelWidth: number, pixelHeight: number, scaleMilli: number,
    generation: number): number {
    return attachFromSurfaceId(nativeWindow);
  }
  resize(pixelWidth: number, pixelHeight: number, scaleMilli: number, generation: number): number {
    return 0;
  }
  frame(timestampNanos: bigint, targetTimestampNanos: bigint, generation: number): number {
    // Frame facts only: this is the vsync clock, not a draw call. The renderer
    // lives inside CangHui and presents through the provider's SDL OHOS backend.
    return 0;
  }
  detach(generation: number): number {
    surfaceDestroyed();
    return 0;
  }
}

class SampleXComponentController extends XComponentController {
  private readonly host: CangHuiXComponentHost;

  constructor(host: CangHuiXComponentHost) {
    super();
    this.host = host;
  }

  onSurfaceCreated(surfaceId: string, xcomponentId: string): void {
    this.host.onSurfaceCreated(BigInt(surfaceId), 0, 0, 1000);
  }

  onSurfaceChanged(surfaceId: string, xcomponentId: string): void {
    const metrics = this.getXComponentSurfaceRect(surfaceId);
    this.host.onSurfaceChanged(metrics.width, metrics.height, metrics.scaleMilli);
  }

  onSurfaceDestroyed(surfaceId: string, xcomponentId: string): void {
    this.host.onSurfaceDestroyed();
  }
}

/**
 * Product page. Compose it inside the product Ability's page stack; the ability
 * lifecycle itself stays consumer-owned (see host/CangHuiAbilityHost.ets).
 */
@Entry
@ComponentV2
struct CangHuiSurfacePage {
  private readonly inputSession: CangHuiTextInputSession = new CangHuiTextInputSession({
    focus(focusId: string, caret: CangHuiCaretRect, selection: CangHuiSelection, generation: number): void {
      // Bind the product's ArkUI text-input controller here.
    },
    blur(focusId: string, generation: number): void {},
    commit(text: string, generation: number): void {},
    compose(value: CangHuiComposition): void {},
    deleteBackward(generation: number): void {},
    submit(generation: number): void {},
    synchronizeSelection(selection: CangHuiSelection, generation: number): void {}
  });
  private readonly host: CangHuiXComponentHost =
    new CangHuiXComponentHost(new SampleSurfaceIngress());
  private readonly controller: XComponentController = new SampleXComponentController(this.host);

  build() {
    Stack() {
      XComponent({
        id: 'canghui-sample-surface',
        type: XComponentType.SURFACE,
        controller: this.controller,
        libraryname: 'canghui_sample_surface'
      })
        .width('100%')
        .height('100%')
        .focusable(true)
        .defaultFocus(true)
        .onLoad(() => {
          // Start the CangHui render loop once the surface exists.
          startSample(0, 0, 1000);
        })
    }
    .width('100%')
    .height('100%')
  }

  aboutToDisappear(): void {
    this.host.onSurfaceDestroyed();
  }

  /** Pointer and key events are forwarded by the product's own gesture/key policy. */
  private forwardPointer(packet: CangHuiPointerInput): void {
    this.host.onPointer(packet);
  }

  private forwardKey(packet: Omit<CangHuiKeyPacket, 'generation'>): void {
    this.host.onKey(packet);
  }
}
