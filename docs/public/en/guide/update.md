# Update Configuration

This page collects update configurations for common binary services. Import them in the WebUI. The paths match the folder layout in [Binary Service](/en/guide/binary).

## How to use

1. Open the "Settings" page → "Binary Update" section
2. Click "Import" and paste the JSON below (a single object or an array; an array imports several entries at once)
3. Save; entries with auto update enabled will download, verify, replace and probe automatically when a new version is found, rolling back on failure

Import replaces by name by default: same-name entries update their fields while the device keeps its existing version records, and other entries stay untouched; the import dialog also offers "overwrite".

Auto update and linked services are off by default in these configs. After importing, turn on the switch and link the matching service if you need them.

## Fields

| Field | Required | Description |
|---|---|---|
| `name` | Yes | Entry name, `A-Z a-z 0-9 . _ -` only; also used to match the linked service |
| `repo` | Yes | GitHub repository as `owner/repo` |
| `asset` | Yes | Release asset filename; supports `{ver}` (version without leading v, use when the filename has no v), `{tag}` (full tag, use when the filename contains v) and `{*}` wildcard |
| `target` | Yes | Target file path relative to the service directory (e.g. `./memos/memos`); must not start with `/` or contain `..` |
| `mode` | No | Extraction mode: `unzip` extracts into the target's folder (default), `raw` when the download is the binary itself; legacy `file`/`dir` entries are treated as `unzip` |
| `svc` | No | Linked binary service name; it is stopped, started and probed during updates; leave empty to replace files only |
| `vercmd` | No | Version query **argument** (e.g. `--version`; the actual command is `<target> <vercmd>`); leave empty to try common ones |
| `auto` | No | `true` updates automatically when a new version is found; defaults to `false` |

SvcHub records installed and latest versions automatically. You do not need to fill them in.

## Individual entries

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

## Combined configuration

Import everything at once:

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
