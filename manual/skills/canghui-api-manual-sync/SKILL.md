---
name: canghui-api-manual-sync
description: Use when changing CangHui public interfaces so API indexes and behavior manuals move with the source change.
---

# CangHui API manual sync

Before editing, identify the public declaration and its manual entry. Add or remove the matching `manual/api/` entry and update `manual/docs/` or `manual/reference/` when behavior, platform support, or migration rules change.

Run `bash scripts/ci-audit.sh` and inspect the interface-manual synchronization result. A public declaration change without a manual change is incomplete.
