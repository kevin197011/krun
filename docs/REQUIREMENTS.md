# Krun 需求文档

## 背景与目标

运维脚本工具集：`lib/sh`（bash）+ `lib/ps1`（PowerShell），由 Go CLI（`cmd/krun`）**`go:embed` 打进单一二进制**后执行。

`deploy.sh` / `deploy.ps1` 从 GitHub Release **安装、覆盖更新或卸载** CLI；**运行脚本不再访问网络**。

**非目标**

- 不再提供 `lib/py` / Python CLI
- 不再维护 `meta/lib-manifest.json`（列表来自 embed 扫描）
- 不在 CI 做真实 Windows 装机验收

## 用户与权限

- Linux/mac 脚本多数需 root/sudo
- Windows 装机 / 防火墙 / 远程需 Administrator
- Windows 强制重装：`-Force` 或 `$env:FORCE_INSTALL='true'`

## 功能需求

### FR-KRUN-01 脚本与嵌入

| 路径 | 说明 |
| --- | --- |
| `lib/sh/*.sh` | Linux/mac 权威脚本 |
| `lib/ps1/*.ps1` | Windows 权威脚本 |
| `lib/fs.go` | `//go:embed all:sh all:ps1` |
| `cmd/krun` | 列表 / 解析 / 调 bash 或 pwsh |

**验收**：无网环境下 `krun list` 与 `krun hello_world` 成功；source 为 `embed:…`。

### FR-KRUN-02 发布与安装

- GoReleaser：linux/darwin/windows × amd64/arm64 + deb/rpm + checksums
- 产物：`krun_<ver>_<os>_<arch>.tar.gz`（Windows zip）
- `deploy.sh`（Linux/mac）/ `deploy.ps1`（Windows）：按 OS/Arch **安装/覆盖更新或卸载** CLI（优先写回已有路径，清其它残留）；`KRUN_VERSION` 可钉版本；`--uninstall` / `-Uninstall` / `KRUN_ACTION=uninstall`
- **`rake push` / `ruby push.rb`**：有新 commit 时自动 **patch +1** 打 `vX.Y.Z` annotated tag 并 `git push` tag（触发 Release）。`KRUN_BUMP=minor|major` 可改；`SKIP_TAG=1` 跳过

**验收**：`v*` tag 发布后 `curl …/deploy.sh | bash` 得到可用 `krun`；再跑一次可覆盖到新版本；`--uninstall` 可卸；本地 `rake push` 后出现新 tag。

### FR-KRUN-WIN 远程与装机

见 `lib/ps1/`：`config_remote.ps1`（开 RDP 后 `Restart-Service TermService`；防火墙开才加规则）、`disable_firewall.ps1`、各 `install_*.ps1`。`krun install_windows_all.ps1` 由 CLI 依次跑嵌入的 `install_*.ps1`。

## 架构概览

```mermaid
flowchart TB
    I["deploy.sh / deploy.ps1"] --> R["GitHub Releases"]
    R --> BIN["krun binary"]
    BIN --> SH["embed sh"]
    BIN --> PS["embed ps1"]
```

快捷命令清单：[`COMMANDS.md`](COMMANDS.md)（`rake docs:commands` 刷新）。

## 测试验收

1. `go test ./...` && `rake build`
2. `krun list` → ~95；`krun hello_world`
3. 拷贝二进制到无仓库目录仍可跑
4. `test ! -d lib/py` && `test ! -d meta`

## 变更记录

| 日期 | 说明 |
| --- | --- |
| 2026-11-30 | 新增 `lib/sh/fix_openresty_nginx2root.sh`：OpenResty ≥1.31.9.1（nginx 1.31.9）+ restart + 禁 SCTP |
| 2026-11-19 | 新增 `lib/sh/fix_nginx2root.sh`：NGINX2Root 修复（nginx.org 升到 1.30.7/1.31.9 + restart + 禁 SCTP；Rocky/Ubuntu） |
| 2026-11-19 | 新增 `lib/sh/config_devops_user.sh`：创建 devops + NOPASSWD sudo + SSH 公钥（Rocky/Ubuntu） |
| 2026-11-11 | 提交空 `go.sum`（无第三方依赖）；CI 恢复 setup-go cache |
| 2026-11-11 | `go.mod` / Release CI → Go 1.27.x（当前最新稳定） |
| 2026-11-11 | Release CI：checkout@v5 / setup-go@v6（Node 24）、关 go.sum cache、deploy.sh |
| 2026-11-11 | 新增 `lib/ps1/install_cursor.ps1`（Cursor User 静默安装/Force 升级） |
| 2026-11-11 | deploy 安装覆盖更新：优先原路径、原子替换、清残留副本 |
| 2026-11-11 | `deploy.sh` / `deploy.ps1`（含卸载）；取代 install.sh/ps1 |
| 2026-11-11 | 删除 meta/manifest、旧 nfpm、空壳 compose deploy、lib/py；CLI 仅 embed |
| 2026-11-11 | go:embed；Go CLI + GoReleaser；config_remote TermService |

## 开发进度记录

### 2026-11-30（fix_openresty_nginx2root.sh）

- **做了什么**：新增 `lib/sh/fix_openresty_nginx2root.sh` — OpenResty 官方源强制升到 ≥**1.31.9.1**（内嵌 nginx 1.31.9，修 NGINX2Root）、`openresty -t` 后 `systemctl restart openresty`、默认禁 SCTP；`MITIGATE_ONLY=1` 仅关 HTTP/2
- **决策**：与 `fix_nginx2root.sh` 并列（OpenResty 独立包/路径）；固定 openresty.org（Rocky→rocky/openresty2.repo，Ubuntu→apt）；无 channel 参数；mac 不支持
- **验证**：`bash -n`；`rake docs:commands`；`go test ./...`；`rake build`；`krun list` 含脚本
- **遗留**：未在真实 OpenResty 主机端到端

### 2026-11-19（fix_nginx2root.sh）

- **做了什么**：新增 `lib/sh/fix_nginx2root.sh` — 针对 [NGINX2Root](https://nginx2root.com)（CVE-2026-123007 等）：加 nginx.org 源、安装/升级到 fixed（stable≥1.30.7 / mainline≥1.31.9）、`systemctl restart`（禁止只 reload）、默认写 `/etc/modprobe.d/disable-sctp.conf`；`MITIGATE_ONLY=1` 仅关 HTTP/2
- **决策**：固定 nginx.org mainline；Rocky 的 `nginx`/`nginx-core`/`nginx-mod-*` 与 ngx 文件+ABI 冲突 → 备份 `/etc/nginx` 后卸掉全部非 `.ngx` 的 `nginx*`，再 `dnf install --allowerasing`，最后还原配置；mac 不支持
- **验证**：`bash -n lib/sh/fix_nginx2root.sh`；`go test ./...`；`rake build`；`krun list` 含该脚本
- **遗留**：Rocky 主机端到端需在卸 mod 后重跑脚本确认

### 2026-11-19（config_devops_user.sh）

- **做了什么**：新增 `lib/sh/config_devops_user.sh` — 仅三件事：建 `devops` 用户、`/etc/sudoers.d/devops` NOPASSWD、幂等追加 SSH 公钥；Rocky=`wheel`，Ubuntu=`sudo`
- **决策**：不装包、不启 sshd（主机已有 OpenSSH/sudo）；不改旧 `config_ssh_authorized_keys.sh`；`DEVOPS_SSH_KEY` / `DEVOPS_USER` 可覆盖；mac 不支持
- **验证**：`bash -n lib/sh/config_devops_user.sh`；`rake docs:commands`；`go test ./...`；`rake build`；`krun list` 含该脚本
- **遗留**：未在真实 Rocky/Ubuntu 容器内跑端到端（本机 mac）

### 2026-11-11（Release workflow Node 24）

- **做了什么**：`actions/checkout@v5` + `actions/setup-go@v6`（Node 24）；`cache: false`（无 `go.sum`）；chmod 改为 `deploy.sh`（去掉已删的 `install.sh` / `scripts/`）
- **验证**：action.yml 确认 checkout v5 / setup-go ≥v6.2 为 `node24`；本地 `go build ./cmd/krun` 通过

### 2026-11-11（install_cursor.ps1）

- **做了什么**：新增 `lib/ps1/install_cursor.ps1` — 官方 `cursor.com/api/download` 拉最新 User Installer，静默安装；已装则跳过，`-Force` / `FORCE_INSTALL` 覆盖升级
- **决策**：默认 User 安装（无需 Admin），对齐桌面常见路径 `%LOCALAPPDATA%\Programs\cursor`；不走 winget（与 chrome/vscode 直链一致）
- **验证**：API 返回 `win32-x64-user` / `win32-arm64-user` JSON；`rake docs:commands`

### 2026-11-11（deploy 覆盖更新 + 文档）

- **做了什么**：`deploy.sh` / `deploy.ps1` 安装优先写回已有路径、原子替换、清残留；文档（README / COMMANDS / REQUIREMENTS）同步安装·更新·卸载与 `KRUN_VERSION`
- **决策**：升级=再跑安装，不单开 upgrade 子命令（YAGNI）
- **验证**：`bash -n deploy.sh`；`rake docs:commands` 重生成 COMMANDS

### 2026-11-11（auto tag on push）

- **做了什么**：`rake push` 在新 commit 后自动 patch 递增打 annotated `v*` tag 并推送
- **验证**：本地计算 next tag 逻辑；未对本机执行真实 push

### 2026-11-11（cleanup more）

- **做了什么**：删除 `templates/`、`scripts/`、`.editorconfig`、`.rubocop.yml`、`lib/*/README.md`；goreleaser 去掉 postinstall 脚本
- **验证**：`go test ./...`；`rake build`；`krun status`

### 2026-11-11（cleanup）

- **验证**：`go test ./...`；`krun list`；无 `meta/` / `lib/py`
