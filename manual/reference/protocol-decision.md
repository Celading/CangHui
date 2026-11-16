# Debug protocol decision: local line protocol, no JSON-RPC or remote channel

**English** | [中文](protocol-decision.zh-CN.md)

This page records the decision and the conditions for revisiting it, so that
"we might need it later" does not grow a new transport surface.

## Decision

**The kMode stdio line protocol is the only debug control plane**, protocol id
`canghui.kmode.v0`:

- one request per line, one response per line; a request carries `id` and
  `operation`, a response echoes `id` and `ok`;
- unknown operations and malformed lines are rejected as `protocol-error`
  (`-32600`/`-32700` semantics) instead of being guessed at;
- probe, shell scripts and UI observation are operations of that protocol, each
  with its own `*.v0` protocol id;
- it exists only in compiler-debug builds: the release `runKModeStdio` is a stub
  returning `2`, and historical environment/argv opt-ins are ignored.

GuardKit is not a control plane: it is a debug-only bounded diagnostic log with no
input and no transport.

## Rejected for now

| Candidate | Verdict | Reason |
| --- | --- | --- |
| JSON-RPC 2.0 framing | rejected | the line protocol already carries requests, responses and errors; a new framing adds parsing surface without adding capability |
| HTTP / WebSocket / named-pipe listener | rejected | turns the "no listener" release exclusion into a "listener that is off by default"; both attack surface and proof cost grow |
| remote relay / device forwarding | rejected | loopback and device forwarding are not authentication; they need identity, replay protection, limits and a separate security review |
| framework-provided socket / `KModeChannelModule` implementation | rejected | the channel interface is a transport-neutral SPI; implementations belong to products that can prove them |

## Conditions for revisiting

A new transport module is allowed only when all of these hold:

1. it is a separate opt-in module, not compiled into release artifacts by default;
2. it owns claim validation, identity binding, replay protection, capability
   scoping, rate/byte limits and secret redaction;
3. it has an independent platform security review plus release scan evidence
   (symbols, strings, routes, listeners);
4. the local line protocol stays as the fallback for environments without a transport;
5. it declares a new protocol id and never mixes with `canghui.kmode.v0`.

## Compatibility

- Protocol ids and operation names are public contract. New fields must be
  backward compatible; removing a field needs a new protocol id.
- Errors return structured `errorCode` + `errorMessage`. Callers must not treat
  "event dispatched" as "target action completed".
- GuardKit snapshots (`canghui.guard-kit.v0`) are versioned separately and carry no
  control-plane compatibility promise.
