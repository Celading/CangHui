package canghui_harmony_min

import chui.{Button, FontSizes, HStack, Label, VStack}

/**
 * Minimal product view. Replace it with the real product content; the host
 * wiring below does not depend on how the view is built.
 */
func sampleView(): Unit {
    VStack {
        Label("CangHui · Harmony XComponent sample").fontSize(FontSizes.TITLE)
        HStack {
            Button("Renderer attached") { => }
            Button("Frame loop running") { => }
        }
    }.spacing(12.vp).padding(16.vp)
}
