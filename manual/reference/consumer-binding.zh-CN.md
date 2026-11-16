# 消费者绑定检查

框架自身的测试永远看不到消费方。包改名、版本跳变或依赖写法变化时，消费方会在第一次
`cjpm build` 就失败，而 provider 的 CI 仍然全绿。这一页说明 provider 侧怎么在不改动消费方
的前提下先把这类断裂查出来。

## 工具

```bash
python3 scripts/verify-consumer-binding.py <consumer-root>          # 人读
python3 scripts/verify-consumer-binding.py <consumer-root> --json   # 机器读
```

它只读两个 `cjpm.toml` 与消费方 `src/**.cj` 的 import 行，**不联网、不构建、不改任何一个
项目**：

| 检查 | 含义 |
| --- | --- |
| `path-dependency` | require 名必须等于 provider `[package].name`；给了精确版本时逐字比对 |
| `imports` | 消费方源码里 `import <require>` 的行数，用于估计改名后的改动面 |
| `provider-manifest` | path 依赖指向的目录里必须有 `cjpm.toml` |
| `git-dependency` | 记录 `git` 与 `commitId`；只作信息，不与工作区比较 |

退出码：`0` 全部匹配，`1` 有断裂，`2` 用法错误。夹具测试
`scripts/test-consumer-binding.py` 已接进 `scripts/ci.sh`。

## 当前真实结果（2026-11-17）

`CangHui@f2d385a`，即本页所在提交之前的状态：

- **CorePlayer**：`cui = { path = "../CangHui" }`，而 provider 自 `ebaf740` 起声明
  `name = "chui"`。`cjpm test` 在解析阶段即失败：

  ```
  Error: the require name 'cui' is different to name 'chui'
  ```

  消费方 `src` 里有 8 处 `import cui`。这是改名后的消费方断点，不是框架测试失败。
- **ExplorerX**：`chui = { git = "https://github.com/Celading/CangHui.git", commitId = "166aa54a…" }`，
  固定在远程提交，不是当前工作区；本机不做远端解析，只记录绑定。
- **FocalCafe**：本机工作区不存在，无证据。

## 边界

- 只检查声明层；不证明消费方能编译通过、能链接原生库或能跑出画面。
- `git` 依赖不拉取、不比较远端；`commitId` 是否等于可交付 revision 需人工判断。
- 消费方属于各项目集所有，本工具只报告，不代为修改。
