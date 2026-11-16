# 场景 diff 与事务回执

CangHui 的 retained 场景每一帧都在一个**内部事务**里构建：构建成功并在 present 时提交，
否则整体回滚。这一页记录对外可见的两个回执契约——它们只读、不新增可变 API。

## 场景内容哈希

```cangjie
public func sceneContentHash(snapshot: SemanticTreeSnapshot): String   // 8 位十六进制
```

覆盖：节点 id、角色、控件类型、标签、值、占位符、父节点、order、状态位
（enabled/readOnly/selected/expanded/focused/editable）与动作集合。
**刻意不包含几何**：只改布局不应被当成语义变化；几何差异继续用 `SemanticTreeDiff`。

## 场景 diff 回执

```cangjie
public func sceneDiffReceipt(before: SemanticTreeSnapshot, after: SemanticTreeSnapshot): SceneDiffReceipt
public struct SceneDiffReceipt {
    public let windowId: String
    public let fromRevision / toRevision: UInt64
    public let fromHash / toHash: String
    public let added / removed / changed: Array<String>
    public func unchanged(): Bool
    public func toJson(): String        // 协议串 canghui.scene-diff-receipt.v0
}
```

- 两侧必须属于同一窗口，否则抛 `IllegalArgumentException`；
- `added` / `removed` 是 id 集合差；`changed` 是同一 id 内容哈希不同的节点；
- `unchanged()` 只看内容哈希，不看 revision，因此“重绘但语义未变”可以被识别。

## 事务回执

```cangjie
public struct RetainedBuildReceipt {
    public let committed: Int64          // 成功提交的构建数
    public let rolledBack: Int64         // 回滚的构建数（异常/退休帧/最小化等）
    public let rolledBackEntries: Int64  // 随回滚撤销的 retained 状态数
    public let pending: Bool             // 仍在等待 present 的构建
    public func toJson(): String         // 协议串 canghui.scene-build-receipt.v0
}
```

桌面应用侧：`DesktopApp.sceneBuildReceipt()`。回滚语义仍是内部的
`StateStore` 事务（构建中途抛异常走 `cancelBuild`，帧未 present 走
`rollbackRetainedBuild`），本回执只是把结果暴露出来，不提供新的可变入口。

## 用法

```cangjie
let before = app.semanticSnapshot()
// …一次交互…
let receipt = sceneDiffReceipt(before, app.semanticSnapshot())
if (!receipt.unchanged()) { log(receipt.toJson()) }
log(app.sceneBuildReceipt().toJson())
```

## 边界

- 回执不持久化、不上传，由调用方自行带走；
- `changed` 只比较语义字段，不比较几何、动画进度或字体度量；
- 回滚计数是**过程**计数，不是内容快照；需要内容层面的证明时同时给出两个哈希。
