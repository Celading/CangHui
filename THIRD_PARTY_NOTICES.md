# Third-Party Notices

## SunriseSummer/CangjieGUI

CangHui evolved from
[`SunriseSummer/CangjieGUI`](https://github.com/SunriseSummer/CangjieGUI).
The following original notice and license terms are retained for the portions
derived from that project.

```text
MIT License

Copyright (c) 2026 EastGreatSummer

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Unicode Grapheme Data

The generated extended-grapheme property tables and test corpus in
`src/core/unicode_grapheme_data.cj` and `src/core/unicode_grapheme_test.cj`
derive from Unicode 15.1 data, Copyright © 2023 Unicode, Inc.
They are distributed under [Unicode License V3](LICENSE-UNICODE).
The [text-boundary reference](manual/reference/text-boundaries.md) records the
original data URLs and reproducible generation procedure.

## Other Included Materials

Optional CUIC delivery bundles use [NSIS](https://nsis.sourceforge.io/).
Native engine binaries are not stored in this source tree. Engine providers must preserve
the upstream `COPYING` file and applicable component notices; the delivery assembler
carries that file into both its tool bundle and generated installer output.
NSIS components have their own license terms and are not relicensed under CangHui's license.

SDL3 and SDL3_ttf use the Zlib license. HarmonyOS Sans and the optional
Material, Ant Design, and Arco symbol providers retain the licenses and source
notices stored beside their respective assets or packages.

SDL_image is **not** distributed with this source tree: JPEG/WebP decoding is a
runtime-optional provider loaded by name (`CANGHUI_SDL3_IMAGE`,
`libSDL3_image.dylib`, or a Homebrew prefix), and the framework reports
`image-decoder-unavailable` when no provider is present. SDL_image is Zlib
licensed; a distributor that ships SDL_image or a codec backend (for example
libjpeg-turbo or libwebp) must carry that component's own license and notice
texts, which are not covered by this repository's notices.
