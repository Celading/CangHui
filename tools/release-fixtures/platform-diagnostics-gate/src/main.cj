package platform_diagnostics_gate

import chui.*
import std.env.getVariable

/*
 * Prints one platform diagnostics receipt and exits.
 *
 * The release-exclusion gate runs this in both profiles: a debug build must report a collected
 * receipt, and a release build must report `unavailable` because the collection route is not
 * compiled in at all. The receipt line is the only output, so the gate can grep it.
 */
main(): Int64 {
    let receipt = collectPlatformDiagnostics(backend: "gate-fixture")
    println(receipt.describe())
    // Keep the environment read in the program so its absence in a release binary is meaningful:
    // the gate greps the artifact for the variable name, which only proves something if the debug
    // build really contains it.
    if (let Some(value) <- getVariable("CANGHUI_DIAGNOSTICS_GATE_MARKER")) {
        if (!value.isEmpty()) { println("marker=present") }
    }
    0
}
