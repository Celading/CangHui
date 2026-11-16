# CangHui sdl 上游与适配记录

## 目的

记录 `sdl/` 包及其 `.sdl3/` 运行时库的上游来源、版本、归属与已知缺口。
本文件是内部归属记录，不进入对外发布叙事；对外以 `README.md` 和 `NOTICE` 为准。

## SDL3

- 上游仓库: <https://github.com/libsdl-org/SDL.git>
- 参考发布线: `3.4.12`（见 HarmonyHap/CangHUI/UPSTREAM.md）
- 参考 revision: `f87239e71e42da91ca317a12eefb82cfbf3393eb`
- License: Zlib（见本目录 `LICENSE`）
- 说明: 二进制内嵌 release 标记 `SDL-release-3.4.12-0-gf87239e71 (libsdl.org)`
  （2026-11-16 从 `SDL3.dll`、`libSDL3.dll`、`libSDL3.dylib` 读回一致），
  版本与 revision 由 `unknown` 升为**已取证**；`scripts/verify-sdl-provenance.py`
  可重放该校验。

## SDL3_ttf

- 上游仓库: <https://github.com/libsdl-org/SDL_ttf.git>
- 参考发布线: `3.2.2`（见 HarmonyHap/CangHUI/UPSTREAM.md）
- 参考 revision: `a1ce3670aec736ecbf0936c43f2f0cc53aa61e5b`
- License: Zlib（见本目录 `LICENSE`）
- 说明: `SDL3_ttf` 不在二进制内嵌 release 标记（2026-11-16 扫描 `SDL3_ttf.dll` /
  `libSDL3_ttf.dll` / `libSDL3_ttf.dylib` 均无 `release-` 串），`3.2.2` 只是
  **参考发布线**，状态记为 `version: 3.2.2 (reference line, not binary-verified)`；
  二进制身份以 SHA-256 表为准。

## SDL3_image（可选解码 provider）

- 上游仓库: <https://github.com/libsdl-org/SDL_image.git>
- 参考发布线: `3.4.6`（tag `release-3.4.6`）
- License: Zlib
- 状态: **非链接期依赖**。`Surface.load` 在运行时按 `CANGHUI_SDL3_IMAGE`、
  `libSDL3_image.dylib`、Homebrew 前缀顺序查找；找不到就报
  `image-decoder-unavailable`，其余格式不受影响。
- 本机取证（2026-11-17）：Homebrew `sdl3_image 3.4.6` 的二进制**当前不可用**——
  它依赖 `/opt/homebrew/opt/jpeg-xl/lib/libjxl.0.12.dylib`，而本机 jpeg-xl 已升到
  0.13，`dlopen` 直接失败。为验证解码路径，另在 `/tmp` 用 tag `release-3.4.6`
  源码构建了一份（仅 JPEG/PNG 后端），SHA-256
  `881f4dac169979652ac8c0278acea235a2d8ed4cc5020c2a29324cfceec738f9`，
  仅作验证夹具，**不是**发布供给。
- 该验证同时暴露一个 SDL3 供给问题：仓库里的 `libSDL3.dylib` 副本保留了上游
  install name（`/opt/homebrew/opt/sdl3/lib/libSDL3.0.dylib`），所以可执行文件运行时
  解析到的是宿主当前的 Homebrew SDL3（3.4.16），**不是**仓库里那份 3.4.12。
  provider 若要跟固定副本走，必须先把副本的 id 改成仓库内路径并配 rpath，否则会出现
  两个 SDL 实例（`SDL_ScaleSurface` 报 `Parameter 'surface' is invalid` 即此故）。

## `.sdl3/` Windows DLL（git 跟踪）

用途：Windows 构建与运行时链接库。`sdl/cjpm.toml` 以 path 依赖引用
`./.sdl3`；`cuic bootstrap/doctor` 在 Windows 上要求这些 DLL 存在；部署文档要求
分发可执行文件时同时携带 `SDL3.dll` 与 `SDL3_ttf.dll`。

| 文件 | 大小 | SHA-256 |
|---|---|---|
| `SDL3.dll` | 5,366,478 | `49db50085edc74c2b5962f010e2416557188dcc67d6fb8a61381de2a2cd3a287` |
| `SDL3_ttf.dll` | 3,112,157 | `9a3defa81cfb71a48256333f1a015ee72a9b7d82311891cdc87afcb9f23ec5a9` |
| `libSDL3.dll` | 5,366,478 | `49db50085edc74c2b5962f010e2416557188dcc67d6fb8a61381de2a2cd3a287` |
| `libSDL3_ttf.dll` | 3,112,157 | `9a3defa81cfb71a48256333f1a015ee72a9b7d82311891cdc87afcb9f23ec5a9` |

- `libSDL3.dll` / `libSDL3_ttf.dll` 是 cjpm/cjc 链接名；`SDL3.dll` / `SDL3_ttf.dll`
  是 Windows 运行时加载名。两对文件内容相同（SHA-256 一致）。
- 来源/构建参数：二进制可读出 `SDL3.dll` 的 SDL 版本标记与 MinGW-w64 工具链痕迹
  （`mingw-w64-11.0.1-3build1`、GNU AS 2.41.90），但**没有留存下载 URL、构建脚本或
  可复现构建命令**；按诚实原则记 `build: evidenced-toolchain, recipe: not-retained`，
  不称可复现构建。`SDL3_ttf.dll` 无版本标记，只能按哈希识别。
- 保留决策（D1=A）：保留这些 DLL 以保证 Windows 用户开箱即用；不得在未提供
  等价自动下载/校验脚本前删除。校验入口是 `scripts/verify-sdl-provenance.py`。

## Cangjie sdl 包装

- `sdl/` 是 Cangjie 对 SDL3 / SDL3_ttf 的 FFI 包装，归属 CangHui。
- macOS 本地 dylib（`libSDL3.dylib` / `libSDL3_ttf.dylib`）不进入 git 跟踪，
  `scripts/bootstrap-macos.sh` 从 Homebrew 软链。2026-11-16 实测本机
  `libSDL3.dylib` 是 **3.4.12 @ `f87239e71`**（与 Windows DLL 同源），但 Homebrew
  `sdl3` 已是 **3.4.16**：重跑 bootstrap 会把 macOS 运行时换成未取证的新版本。
  这是已知供应链漂移风险，版本决策留给版本政策/CI 包，不在此处擅自固定。
- Linux 使用系统 `pkg-config` 提供的 SDL3/SDL3_ttf 开发包（见 `cuic doctor`）；
  `.sdl3/libSDL3.so`、`libSDL3_ttf.so` 是本机未跟踪产物，不构成 supply。

## 边界

- 本文件不构成对 SDL3/SDL3_ttf 上游二进制完整性的认证。
- 未覆盖 Linux/Android/iOS/HarmonyOS 平台库的逐项来源记录（另有
  HarmonyHap/CangHUI/UPSTREAM.md）。
- 框架级上游关系、分叉状态与收口规则见仓库根 `UPSTREAM.md`。

## 校验

```sh
python3 scripts/verify-sdl-provenance.py --local
```

脚本按本文件的 DLL 表逐项比对大小与 SHA-256，读取 `SDL-release-<version>-<n>-g<rev>`
标记并与固定版本比对，同时报告本机未跟踪库与 Homebrew 版本漂移。任一跟踪产物
不符即非零退出。
