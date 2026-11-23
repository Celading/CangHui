package cuic

/*
 * Release twin for the perf control surface.
 *
 * Release builds carry no perf session: no sample store, no protocol string, no overlay state.
 * The `perf` subcommand still exists so a command line written against a debug build fails with a
 * reason instead of "unknown command", but it refuses before doing anything and the string it
 * prints is the only perf text in a release binary — deliberately not the protocol token.
 *
 * The message is assembled at run time from parts rather than written as the literal protocol
 * string: a literal would put the token in the binary and defeat the exclusion check.
 */

@When[!debug]
func perfCommand(args: Array<String>, start: Int64): Int64 {
    let _ = args
    let _ = start
    throw CuicError(
        "perf sessions are a debug build capability; " + debugChannelRecoveryHint("perf"))
}
