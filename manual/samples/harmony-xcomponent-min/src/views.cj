package canghui_harmony_min

import chui.{FontSizes, Label, LengthUnits, VStack}

/**
 * Minimal product view. Replace it with the real product content; the host
 * wiring below does not depend on how the view is built.
 */
func sampleView(): Unit {
    VStack {
        Label("CangHui · Harmony XComponent sample").fontSize(FontSizes.TITLE)
        Label("Renderer attached · frame loop running")
    }.spacing(12.vp).padding(16.vp)
}
