# Cangjie SDK policy

The default SDK follows the newest STS release. The current default marker is **STS 1.2.1**.

The minimum supported baseline is **LTS 1.0.6**. LTS 1.0.5 is retained as historical context and is no longer the minimum baseline.

Device SDKs outside the STS line, including iOS and HarmonyOS device SDKs, use the **nightly 1.2.0–1.3.1** compatibility window. A device build must record the exact nightly SDK version and platform toolchain in its build receipt.

The framework package declares the default STS marker. A host with an older compiler must stop at preflight and report the version gap instead of claiming a successful default build.
