# 更新线路表（mirrors.json）

检查更新和下载安装包都要经过 GitHub，而 GitHub 在国内时通时不通。Soundisle
内置了一小份加速线路，另外从 gitee 拉一份**可远程替换的线路表**：域名失效、
新增线路、调整尝试顺序都只改那个 JSON 文件，不用发版。清单放在 gitee 而不是
GitHub，是因为它要解决的问题就是「GitHub 全挂」——清单与被它描述的镜像必须
处在互不相干的故障域里。

## 位置

- 默认地址：`https://gitee.com/interset-wq/myMirror/raw/master/mirrors.json`
  （gitee 仓库 `interset-wq/myMirror`，文件放在根目录；常量在
  `app/lib/core/update_mirrors.dart` 的 `mirrorListUrls`）。
- 备用第二站：仓库里的 `scripts/mirrors.json`（`raw.githubusercontent.com` 直链），
  只有 gitee 那一站失败时才会去试，等于给清单留一条自救路径。
- 构建时可覆盖，用来验证「清单被替换」这条链路：

```bash
flutter build windows --release \
  --dart-define=SOUNDISLE_MIRROR_LIST=http://127.0.0.1:8770/mirrors.json
```

## 文件

仓库根目录放一个 `mirrors.json` 即可，内容以 `scripts/mirrors.json` 为模板：

```json
{
  "schema": "soundisle.mirror/v1",
  "updatedAt": "2026-12-15",
  "mirrors": [
    { "id": "gh-proxy.org", "label": "gh-proxy.org", "base": "https://gh-proxy.org/", "api": true, "tier": 0 },
    { "id": "direct", "label": "GitHub 直连", "tier": 1 }
  ]
}
```

| 字段      | 含义                                                                   |
| --------- | ---------------------------------------------------------------------- |
| `schema`  | 固定 `soundisle.mirror/v1`，不匹配就整份丢弃                           |
| `id`      | 与内置表同 id 表示**整体替换**（改域名、改档位、下线），新 id 追加     |
| `label`   | 界面展示名，空则用 `id`                                                |
| `base`    | 前缀式线路填前缀（`https://x/`）；`kind: "raw_host"` 时只填主机名      |
| `kind`    | `prefix`（默认）或 `raw_host`（只能转发 raw.githubusercontent.com）    |
| `api`     | 能否代理 `api.github.com`，能才用于查版本                              |
| `tier`    | 排序档位：`0` 快镜像 / `1` 直连 / `2` 慢镜像 / `3` 仅 raw，夹在 0..3   |
| `enabled` | `false` 等于把这条线路下线                                             |

## 客户端的安全约束

远程清单等于把「请求发往哪里」交给服务端，所以校验都在客户端做：

- 只收 `https` 且端口必须是 443；带用户信息、查询串、片段的一律跳过。
- 主机名不能是 `localhost`、`*.local`、`*.lan`、`*.internal`、`*.home.arpa`，
  也不接受 IP 字面量（含 `127.1`、`2130706433`、`0x7f000001` 这类简写）。
- 最多 40 条，防止写飘的文件把探测成本放大。
- `direct` 永远保留：前缀强制为空、档位锁定为 1、`enabled` 忽略。远程清单再坏
  也换不掉这条兜底。
- 拉取失败（404、超时、格式错、一条可用线路都没有）静默保留上一份，冷启动时
  用内置表；用户看不到任何报错。

## 生效时机

`MirrorRegistry.refreshIfStale()` 会在每次检查更新之前调用：先套用本地缓存的
清单，距上次拉取超过 6 小时才真正发一次请求。缓存写在 `shared_preferences`
（`update.mirror_list` / `update.mirror_list_at`）。下载阶段沿用同一份线路表，
下载过程中的换线仍按「5 秒内不到 1 MB 就换下一站」判断。

## 改完怎么验证

1. 把新文件推到 gitee，确认 raw 地址能在浏览器直接打开。
2. 桌面端打开「设置 → 关于与更新 → 检查更新」，看更新条上的线路名是否变成
   新清单里的名字（`mirrorLabelFor`）。
3. 想在不改线上文件的前提下验证替换逻辑，用上面的 `--dart-define` 指到本地
   HTTP 服务，`scripts/mirrors.json` 直接就是可用清单。