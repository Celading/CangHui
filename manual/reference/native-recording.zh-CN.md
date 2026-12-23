# 原生内录：CANGHUI_RECORD_PIPE 与 cuic prntrec

CangHui 的桌面宿主层支持**单进程、确定性、零 PNG 落盘**的原生内录：任意仓绘应用
无需业务代码改动，就能把每一帧的裸 RGBA 像素经管道直接交给 `ffmpeg`，输出 H.264 MP4。

## 环境变量协议

| 环境变量 | 必填 | 默认值 | 说明 |
| --- | :---: | :---: | --- |
| `CANGHUI_RECORD_PIPE` | 是 | 空（关闭） | 输出 MP4 路径；非空即开启单进程管道内录 |
| `CANGHUI_RECORD_FPS` | 否 | `30` | 虚拟固定帧率，限幅 `1..120`，同时覆写 `ctx.frame.deltaMs` |
| `CANGHUI_RECORD_FRAMES` | 否 | `FPS * 4` | 总录制帧数，限幅 `1..36000`，录满后优雅关闭并退出 |
| `CANGHUI_RECORD_WIDTH` / `CANGHUI_RECORD_HEIGHT` | 否 | 应用自身窗口 | 可选，录制时覆盖窗口的逻辑尺寸（限幅 `1..16384`）；不设则沿用应用 `WindowSpec` |

`CANGHUI_RECORD_SCRIPT`（按帧号注入事件）属于二期能力，当前版本不读取。

## 工作方式

- 启用时，`DesktopApp` 在构造阶段通过 `DesktopRecordPipe.openFromEnv(width, height)`
  拉起一条持久的编码子进程：

  ```bash
  ffmpeg -y -loglevel error -f rawvideo -pix_fmt rgba -s <W>x<H> -r <FPS> -i pipe:0 \
         -c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p -movflags +faststart <OUT_MP4>
  ```

- 录制模式下每帧的 `ctx.frame` 不再读取墙钟：`deltaMs = 1000 / FPS`（至少 1 ms），
  `elapsedMs` 按同一步长累加。宿主再慢、编码再耗时，输出视频的帧数与动画时间轴都保持一致。
- 每帧在 `SDL_RenderPresent` 之前读回渲染目标（`Renderer.captureRgba()`，同一份
  `SDL_RenderReadPixels` 表面），把连续的 RGBA32 字节写入管道；没有 PNG 编码与临时文件。
- 帧数达到预算后关闭管道并等待 `ffmpeg` 写完 MP4 的 `moov` atom，进程以退出码 `0` 结束。
  录制期间即使画面静止，帧循环也每帧渲染，不会因脏帧跳过而丢帧。
- 录制请求与 `CANGHUI_CAPTURE_PATH` 单帧截图相互独立；两者同时设置时都按各自协议执行。

### 平台与读回格式

- POSIX（macOS / Linux）通过 `popen` 建立管道；Windows 尚未接入（该平台上 `DesktopRecordPipe`
  保持禁用，不报错也不录制）。
- `SDL_RenderReadPixels` 返回的表面格式取决于当前渲染器：实测 `SDL_VIDEODRIVER=dummy`
  的软件渲染器返回 `XRGB8888`（小端下字节序为 B,G,R,X）。`Renderer.captureRgba()`
  在格式不是 RGBA32 时先转换为 `RGBA32`，再按行去掉 pitch 填充，调用方总是拿到 R,G,B,A 顺序。
- 无头环境请使用 `SDL_VIDEODRIVER=dummy`。在本机（无 OpenGL 上下文）`offscreen`
  驱动创建窗口会失败（`Could not initialize OpenGL / GLES library`），`dummy` 的软件渲染器可正常录制。

## cuic prntrec

`cuic` 新增子命令 `prntrec`，封装上述协议：

```bash
cuic prntrec --app ./target/release/bin/main \
  --fps 60 --duration 4.0 --width 1280 --height 800 \
  --out demo_60fps.mp4
```

| 选项 | 说明 |
| --- | --- |
| `--app <executable>` | 必填，已构建的应用可执行文件路径 |
| `--out <file.mp4>` | 必填，输出 MP4 路径（扩展名必须为 `.mp4`） |
| `--fps <1..120>` | 虚拟固定帧率，默认 30 |
| `--duration <seconds>` / `--frames <count>` | 总时长（秒）或总帧数，二选一，默认 4.0 秒；`frames = round(duration * fps)`，限幅 `1..36000` |
| `--width <px>` / `--height <px>` | 可选，录制时覆盖窗口逻辑尺寸（经 `CANGHUI_RECORD_WIDTH/HEIGHT` 传入，限幅 `1..16384`）；输出像素尺寸 = 逻辑尺寸 × 窗口缩放（如 1.5x） |
| `--mode <release\|debug>` | 仅用于日志标注，默认 release |
| `--project <dir>` | 可选，应用工作目录与相对路径基准 |
| `-- <app args...>` | 原样传给应用的参数 |

`prntrec` 要求 `ffmpeg` 在 `PATH` 上（编码由 `ffmpeg` 完成）；缺少时在启动前报错。
未显式设置 `SDL_VIDEODRIVER` 时默认使用 `dummy`，macOS 上未设置 `cjProcessorNum` 时默认 `1`
（与 `cuic prnt` 相同的单处理器约束）。

## 边界

- 内录只采集应用内容，不包含系统 Dock、菜单栏与窗口装饰。
- 录制期间应用以固定步长推进，不反映真实墙钟下的输入节奏；需要真实交互时序时请用普通运行加录屏。
- `CANGHUI_RECORD_PIPE` 的路径按 shell 单引号规则转义后传给 `ffmpeg` 命令行；包含单引号的路径同样可用。
- 未安装 `ffmpeg` 时模块仍可构建与运行，只是 `openFromEnv` 无法打开管道（`enabled = false`）。
