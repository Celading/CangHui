# Mobile frame scenes

A headless replay of four shared scenes for `MobileWidgetRuntime`: static cover, scrolling list,
mutating row and modal overlay. It does not open a window or require CorePlayer media.

```bash
cjpm build -j 1
DYLD_LIBRARY_PATH="$(pwd)/../../sdl/.sdl3" ./target/release/bin/main
```

The program prints one `canghui.mobile-frame-scenes.v0` JSON line. Every scenario reports what
the framework knows (retained status, skip decision, demand reasons, overlay routing) and marks
`presented_source` as `unverified`: no host display link or Metal drawable is involved. `--verbose`
also prints the bounded `canghui.frame.schedule.v1` entries recorded with scheduling diagnostics
enabled.
