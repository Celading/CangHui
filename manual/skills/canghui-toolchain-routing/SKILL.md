---
name: canghui-toolchain-routing
description: Use when selecting a Cangjie SDK for CangHui builds across STS, LTS, nightly, iOS, and HarmonyOS device targets.
---

# CangHui toolchain routing

Use STS 1.2.1 as the default marker. Accept LTS 1.0.6 as the minimum baseline. Route non-STS device SDKs, including iOS and HarmonyOS, through nightly 1.2.0–1.3.1 and record the exact SDK and platform toolchain in the receipt.

If the host compiler is older than the selected marker, stop at preflight and report the gap.
