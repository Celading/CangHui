[chui](../../index.md) › [chui.desktop](index.md) › DesktopRecordPipe

# DesktopRecordPipe

`chui.desktop` 包中的 public class。桌面宿主层的单进程原生内录会话，由环境变量协议
`CANGHUI_RECORD_PIPE` 驱动，见 [原生内录](../../../reference/native-recording.zh-CN.md)。

## 声明

```cangjie
public class DesktopRecordPipe
```

## 属性

| 属性 | 类型 | 说明 |
|---|---|---|
| `enabled` | `Bool` | 管道已打开、可接收帧时为 `true`；未设置协议或宿主不支持时为 `false`。 |
| `outputPath` | `String` | 输出 MP4 路径；禁用时为空。 |
| `fps` | `Int64` | 虚拟固定帧率，限幅 `1..120`，默认 `30`。 |
| `maxFrames` | `Int64` | 总帧数预算，限幅 `1..36000`，默认 `fps * 4`。 |
| `width` | `Int32` | 传给编码器的帧宽（像素）。 |
| `height` | `Int32` | 传给编码器的帧高（像素）。 |

## 函数

```cangjie
public static func disabled(): DesktopRecordPipe
public static func openFromEnv(width: Int32, height: Int32): DesktopRecordPipe
public func virtualDeltaMs(): UInt64
public func capturedCount(): Int64
public func errorDetail(): String
public func writeRgbaFrame(rgba: Array<UInt8>): Bool
public func shouldExit(): Bool
public func close(): Int32
```

- `openFromEnv` 读取 `CANGHUI_RECORD_PIPE` / `CANGHUI_RECORD_FPS` / `CANGHUI_RECORD_FRAMES`
  并启动 `ffmpeg` 编码管道；协议关闭或宿主不支持时返回禁用实例（`errorDetail()` 给出原因）。
- `virtualDeltaMs` 返回严格固定的帧间隔 `1000 / fps`（至少 1 ms）。
- `writeRgbaFrame` 写入一帧紧凑 RGBA 字节（`width * height * 4`）；长度不足或写入不完整时返回
  `false` 并关闭管道。
- `shouldExit` 在达到帧数预算或管道被写入失败关闭后为 `true`。
- `close` 刷新并关闭管道，等待 `ffmpeg` 写完 MP4 的 `moov`，返回其退出状态。

## 宿主协议

`DesktopApp` 在构造时自动消费该协议（`openFromEnv(window pixel size)`），并在主循环中
按虚拟步长推进 `ctx.frame`、在 present 前写出每帧、达到预算后关闭并退出。应用不需要
手工读取这些环境变量。
