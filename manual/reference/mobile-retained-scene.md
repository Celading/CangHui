# Mobile retained scene cache

`MobileWidgetRuntime.setRetainedScene` accepts a static scene builder,
a dynamic sheet builder and a `MobileSceneCacheKey`.

```cangjie
runtime.setRetainedScene(
    MobileSceneCacheKey(
        width,
        height,
        theme: "music-theme/light",
        sourceGeneration: 42,
        lyricLayoutRevision: "22-cue/long-line-v3",
        lyricContentRevision: "track-sha256",
        translationRevision: "translation-on",
        clipIdentity: "lyrics-viewport",
        transformIdentity: "identity",
        displayScale: scale
    ),
    {=> drawStaticMusicTheme()},
    {=> drawActiveLyricAndProgress()}
)
```

The default binding lets one render compose a static builder and a dynamic
sheet. A consumer that wants to retain the static layer across later frames
passes `persistent: true`; matching keys then report `reused` and only the
dynamic builder runs. Active lyric selection, product animation policy and
media state stay in the consumer.

The key is explicit. A changed size, display scale, theme, source generation,
lyric layout/content/translation, clip or transform invalidates the static
layer. A changed `setSurfaceGeneration` value is added by the runtime and also
invalidates it.

The runtime currently uses a recording headless renderer. Its receipt therefore
reports:

- `mode=command-layer-replay`;
- `gpuTarget=unavailable`;
- `degradation=static-command-layer-with-complete-redraw`;
- `staticContentRetained=true`;
- `dynamicContentRetained=false`.

The static commands are still present in the complete
`canghui.native-scene.v0` Draw IR, so an iOS presenter can reuse its own CPU
static layer while rebuilding the small dynamic command sheet. The leading
`scene.begin` is outside `staticCommandCount`; a replay range therefore ends
after `1 + staticCommandCount` commands. On a cache hit, the presenter copies
the static bitmap and draws only the dynamic suffix. This does not create a GPU
target or prove presentation. `Renderer.createTargetTexture` continues to
reject a headless renderer.

`renderReport` and `renderReportWithFrame` keep their existing full-redraw
behavior when no retained scene is installed.

Device acceptance still requires the same iPad viewport and 60-second workload
described by the receiving ticket. Command replay and synthetic tests are not
physical-device evidence.
