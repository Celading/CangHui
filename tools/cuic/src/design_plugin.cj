package cuic

import std.collection.HashMap
import std.env.{getVariable, getVariables}
import std.fs.{File, Directory, exists, removeIfExists}
import std.process.executeWithOutput

/*
 * Design-plugin dispatch.
 *
 * The CangHui Design surface is its own project, not part of this CLI. cuic only needs a stable way
 * to hand a design export to it: a named external executable, found through an environment variable,
 * that reads one snapshot file and writes one canvas file.
 *
 * The plugin is absent by default. Nothing here ships with a release, nothing is discovered by
 * scanning the machine, and a package built without the variable reports that the surface is not
 * installed. That keeps the design tool out of every ordinary CangHui application while still giving
 * the tool one documented entry.
 *
 * The exchange goes through files rather than stdin because std.process.executeWithOutput has no
 * stdin channel; a snapshot can be hundreds of kilobytes and the command line is the wrong place for
 * it.
 */

/** Environment variable that names the external CangHui Design executable. */
const DESIGN_PLUGIN_VARIABLE = "CHUID_PLUGIN"

/**
 * Resolves the design plugin, or reports why it is unavailable.
 *
 * Returned as an Option rather than an empty string so a caller cannot mistake "not configured" for
 * "configured to nothing" and then run an empty command.
 */
func resolveDesignPlugin(): ?String {
    match (getVariable(DESIGN_PLUGIN_VARIABLE)) {
        case Some(value) => if (value.isEmpty()) { None } else { Some(value) }
        case None => None
    }
}

/**
 * Hands one snapshot to the design plugin and returns the canvas it wrote.
 *
 * A missing plugin is a clear refusal, not an empty result: a caller who asked for a canvas must not
 * receive nothing and conclude the export was empty.
 */
func renderCanvasWithPlugin(export: String, name: String): String {
    let plugin = match (resolveDesignPlugin()) {
        case Some(path) => path
        case None => throw CuicError(
            "the CangHui Design surface is not installed on this host; set " +
            DESIGN_PLUGIN_VARIABLE + " to its executable to project a snapshot into a canvas")
    }
    let work = designPluginWorkDir(name)
    let snapshotPath = work + "/snapshot.json"
    let canvasPath = work + "/canvas.hmd"
    writeDesignText(snapshotPath, export)
    // A canvas left by an earlier run must not be readable as this run's output. The plugin has to
    // write the file itself before success is believed.
    let _ = removeIfExists(canvasPath)
    let environment = HashMap<String, String>()
    for ((key, value) in getVariables()) { environment.add(key, value) }
    // The probe name travels with the request so the canvas document keeps its identity instead of
    // taking whatever name the exchange file happened to have.
    let (code, out, err) = executeWithOutput(plugin,
        ["project", snapshotPath, "--out", canvasPath, "--name", name],
        environment: environment)
    if (code != 0) {
        throw CuicError("design plugin exited with ${code}: " + String.fromUtf8(err))
    }
    let _ = out
    if (!exists(canvasPath)) {
        throw CuicError("design plugin reported success but wrote no canvas at " + canvasPath)
    }
    return readDesignText(canvasPath)
}

/** One bounded directory per probe name, under the temporary root the caller already uses. */
func designPluginWorkDir(name: String): String {
    let root = match (getVariable("TMPDIR")) {
        case Some(value) => if (value.isEmpty()) { "/tmp" } else { value }
        case None => "/tmp"
    }
    var sanitised = ""
    for (ch in name.toRuneArray()) {
        let code = Int64(UInt32(ch))
        if ((code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
            (code >= 97 && code <= 122) || code == 45 || code == 46 || code == 95) {
            sanitised += ch.toString()
        } else {
            sanitised += "_"
        }
    }
    if (sanitised.isEmpty()) { sanitised = "design" }
    let dir = root + "/cuic-design-" + sanitised
    try {
        Directory.create(dir, recursive: true)
    } catch (_: Exception) {
        // An existing directory is the normal case on a second run.
    }
    return dir
}

func writeDesignText(path: String, text: String): Unit {
    // The work directory is reused across runs, so the previous snapshot is replaced rather than
    // left behind or reported as an existing-file failure.
    File.writeTo(path, text.toArray())
}

func readDesignText(path: String): String {
    return String.fromUtf8(File.readFrom(path))
}

/**
 * Reports whether a design surface is available, without requiring one.
 *
 * `cuic design plugin status` is the question an installer asks: it succeeds either way and only
 * states the fact, so a machine without the tool is a normal state rather than a failure.
 */
func designPluginStatusCommand(): Int64 {
    match (resolveDesignPlugin()) {
        case Some(path) =>
            println("{\"protocol\":\"cui.design-plugin.v0\",\"installed\":true,\"path\":" +
                cuicJsonQuote(path) + "}")
        case None =>
            println("{\"protocol\":\"cui.design-plugin.v0\",\"installed\":false,\"variable\":" +
                cuicJsonQuote(DESIGN_PLUGIN_VARIABLE) + "}")
    }
    return 0
}
