# 更新配置

本页收录常用二进制服务的更新配置，在 WebUI 中导入即可使用。配置与 [二进制服务](/guide/binary) 的目录结构对应。

## 使用方式

1. 打开「功能设置」页 → 「二进制更新」分区
2. 点击「导入」，粘贴下方 JSON（单个对象或数组均可，数组可一次导入多条）
3. 确认后保存；开启「自动更新」的条目在检查到新版本后会自动完成下载、校验、替换与探活，失败自动回滚

导入默认按名称替换：同名条目更新字段并沿用设备已有的版本记录，其余条目保持不动；也可在导入弹窗选择「覆盖」。

配置中已默认关闭自动更新和关联服务，若需开启自行导入后打开开关关联对应服务

## 字段说明

| 字段 | 必填 | 说明 |
|---|---|---|
| `name` | 是 | 条目名，仅 `A-Z a-z 0-9 . _ -`，同时用于匹配关联服务 |
| `repo` | 是 | GitHub 仓库，格式 `owner/repo` |
| `asset` | 是 | Release 资产文件名，支持 `{ver}`（去前导 v 的版本号，资产名不含 v 时用）、`{tag}`（完整 tag，资产名含 v 时用）与 `{*}` 通配 |
| `target` | 是 | 目标文件路径，相对服务目录（如 `./memos/memos`），不能以 `/` 开头或包含 `..` |
| `mode` | 否 | 解包方式：`unzip` 解压并入目标所在目录（默认）、`raw` 下载即二进制；旧 `file`/`dir` 配置自动按 `unzip` 处理 |
| `svc` | 否 | 关联的二进制服务名，更新时自动停启并探活，留空只替换文件 |
| `vercmd` | 否 | 版本查询**参数**（如 `--version`，实际执行 `<target> <vercmd>`），留空自动逐个尝试 |
| `auto` | 否 | `true` 时检查到新版本自动更新，默认 `false` |

已装版本与最新版本由系统自动记录，无需填写。

## 单项配置

### Memos

```json
{
  "name": "memos",
  "repo": "usememos/memos",
  "asset": "memos_{ver}_linux_arm64.tar.gz",
  "target": "./memos/memos",
  "mode": "unzip",
  "svc": "memos",
  "vercmd": "--version",
  "auto": false
}
```

### RustDesk Server

```json
{
  "name": "rustdesk-server",
  "repo": "rustdesk/rustdesk-server",
  "asset": "rustdesk-server-linux-arm64v8.zip",
  "target": "./rustdesk-server/hbbr",
  "mode": "unzip",
  "svc": "",
  "vercmd": "--version",
  "auto": false
}
```

### EasyTier

```json
{
  "name": "easytier",
  "repo": "EasyTier/EasyTier",
  "asset": "easytier-linux-aarch64-{tag}.zip",
  "target": "./easytier/easytier-core",
  "mode": "unzip",
  "svc": "",
  "vercmd": "--version",
  "auto": false
}
```

### Stash

```json
{
  "name": "stash",
  "repo": "stashapp/stash",
  "asset": "stash-linux-arm64v8",
  "target": "./stash/stash",
  "mode": "unzip",
  "svc": "",
  "vercmd": "--version",
  "auto": false
}
```

### OpenTodo

```json
{
  "name": "opentodo",
  "repo": "OpenTodoApp/OpenTodo",
  "asset": "opentodo-linux-arm64",
  "target": "./opentodo/opentodo-linux-arm64",
  "mode": "raw",
  "svc": "opentodo",
  "vercmd": "",
  "auto": false
}
```

### Mihomo

```json
{
  "name": "mihomo",
  "repo": "MetaCubeX/mihomo",
  "asset": "mihomo-android-arm64-v8-{tag}.gz",
  "target": "./mihomo/mihomo",
  "mode": "unzip",
  "svc": "",
  "vercmd": "-v",
  "auto": false
}
```

## 汇总配置

一次导入全部条目：

```json
[
  {
    "name": "memos",
    "repo": "usememos/memos",
    "asset": "memos_{ver}_linux_arm64.tar.gz",
    "target": "./memos/memos",
    "mode": "unzip",
    "svc": "memos",
    "vercmd": "--version",
    "auto": false
  },
  {
    "name": "rustdesk-server",
    "repo": "rustdesk/rustdesk-server",
    "asset": "rustdesk-server-linux-arm64v8.zip",
    "target": "./rustdesk-server/hbbr",
    "mode": "unzip",
    "svc": "",
    "vercmd": "--version",
    "auto": false
  },
  {
    "name": "easytier",
    "repo": "EasyTier/EasyTier",
    "asset": "easytier-linux-aarch64-{tag}.zip",
    "target": "./easytier/easytier-core",
    "mode": "unzip",
    "svc": "",
    "vercmd": "--version",
    "auto": false
  },
  {
    "name": "stash",
    "repo": "stashapp/stash",
    "asset": "stash-linux-arm64v8",
    "target": "./stash/stash",
    "mode": "unzip",
    "svc": "",
    "vercmd": "",
    "auto": false
  },
  {
    "name": "mihomo",
    "repo": "MetaCubeX/mihomo",
    "asset": "mihomo-android-arm64-v8-{tag}.gz",
    "target": "./mihomo/mihomo",
    "mode": "unzip",
    "svc": "",
    "vercmd": "-v",
    "auto": false
  },
  {
    "name": "opentodo",
    "repo": "OpenTodoApp/OpenTodo",
    "asset": "opentodo-linux-arm64",
    "target": "./opentodo/opentodo-linux-arm64",
    "mode": "raw",
    "svc": "opentodo",
    "vercmd": "",
    "auto": false
  }
]
```
