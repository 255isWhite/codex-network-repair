# Codex Network Repair

一个用于诊断和安全修复 Codex 网络问题的个人 Skill，适用于 Codex CLI、Codex Desktop app-server、VS Code Codex 后台进程以及 `codex-bridge`。

它专门处理这类看似“网络正常”、但 Codex 仍然卡住的问题：

- 首次对话长时间停留在 `Working`
- `curl` 可以访问外网，但 Codex 请求超时
- SSH 反向代理可供 `curl` 使用，但静态 Linux Codex 仍然直连公网
- Clash 端口发生变化，Codex 仍继承历史端口
- 代理端口可以建立 TCP 连接，但 HTTP、SOCKS 或 TLS 协议实际不可用
- HTTPS 请求正常，而 Responses WebSocket 握手失败
- CLI、桌面端和 `codex-bridge` 继承了不同的代理环境
- 模型列表刷新、MCP server 或 Codex Apps 初始化超时

## 特点

- 分层诊断 DNS、TCP、代理协议、TLS、HTTPS、WebSocket、MCP 和模型请求
- 检查实际 Codex 进程的代理环境，而不只检查当前终端
- 优先使用 Codex 专用代理包装，避免不必要地修改系统全局代理
- 在有日志证据时才禁用 WebSocket、Apps 或特定 MCP server
- 支持 macOS 和远程 Linux 主机
- 修改配置前要求备份，修复后要求通过 Doctor 和真实模型请求验证
- 附带经过测试的只读诊断脚本
- 附带仅代理 `/models` 与 `/responses` 的回环流式代理脚本

## 安装

将仓库克隆到 Codex 的个人 Skills 目录：

```bash
mkdir -p ~/.codex/skills
git clone https://github.com/255isWhite/codex-network-repair.git \
  ~/.codex/skills/codex-network-repair
```

也可以下载后手动复制：

```bash
cp -R codex-network-repair ~/.codex/skills/
```

安装后新建一个 Codex 任务。如果 Skill 没有立即出现，请重启 Codex。

## 使用

直接在提示词中调用：

```text
使用 $codex-network-repair 检查为什么 curl 正常但 Codex 一直 Working
```

修复远程服务器：

```text
使用 $codex-network-repair 修复 ssh user@example-host 上的 Codex 首次对话超时
```

检查 `codex-bridge`：

```text
使用 $codex-network-repair 检查 codex-bridge 和 CLI 是否继承了不同的代理配置
```

Skill 会先执行只读检查，确认故障层级后再选择最小修复，并在修改前保留备份。

## 只读诊断脚本

在故障主机上运行：

```bash
./scripts/diagnose_codex_network.sh \
  --proxy http://127.0.0.1:7890
```

指定 Codex 路径：

```bash
./scripts/diagnose_codex_network.sh \
  --codex ~/.local/bin/codex \
  --proxy http://127.0.0.1:7890 \
  --log-limit 80
```

脚本会检查：

- Codex 路径和版本
- 当前 shell 的代理变量
- 候选代理端口的 TCP 与 HTTPS 可用性
- Codex、Clash、Mihomo 和 bridge 进程
- 各 Codex 进程实际继承的代理变量
- 与网络相关的 Codex 配置
- `codex doctor` 结果
- 日志数据库中的网络、WebSocket、模型刷新和 MCP 特征

脚本不会修改配置或终止进程，并会隐藏代理 URL 中的用户名和密码。

## 典型修复策略

### 历史代理端口

当 shell 或旧进程仍使用无效端口时，只为 `codex` 命令注入经过验证的代理变量，避免影响其他程序。

### 首轮 WebSocket 超时

当 HTTPS 正常而 WebSocket 握手持续失败时，使用非保留的自定义 provider，并设置：

```toml
model_provider = "openai-http"

[model_providers.openai-http]
name = "OpenAI HTTP"
wire_api = "responses"
requires_openai_auth = true
supports_websockets = false
```

### codex-bridge 代理不一致

修正 bridge 的 `proxy` 配置，通过 bridge 自带命令重启服务，然后检查新 app-server 进程继承的代理变量。

### MCP 或 Apps 启动超时

只有日志明确指出某个组件一直处于 `startup_complete=false` 或达到启动超时时，才禁用对应 Apps 或 MCP server，并说明功能影响。

### 静态 Linux Codex 不使用 shell 代理

如果代理后的 `curl` 正常，但定向连接日志显示 Codex 仍在直连公网，先用
`file` 和 `ldd` 判断二进制是否静态链接。静态 musl 构建无法通过
`LD_PRELOAD/proxychains` 接管。

在用户接受“远端 Codex 依赖 SSH 客户端机器”的前提下，可在可信客户端运行
`scripts/codex_loopback_reverse_proxy.mjs`，再通过 SSH `RemoteForward` 暴露到远端
回环地址，并让自定义 HTTP provider 指向该端口。代理必须由服务管理器托管，
且同时转发 `/models` 与 `/responses`。

## 实际案例

仓库总结了四个经过验证的案例：

| 环境 | 主要问题 | 修复结果 |
| --- | --- | --- |
| 远程 Linux A | CLI、Apps MCP 与 bridge 使用不同代理 | 统一有效代理，按证据处理 Apps 启动阻塞 |
| macOS | HTTPS 正常，但首轮 WebSocket 直接连接超时 | 强制 HTTPS，真实请求约 5 秒返回 |
| 远程 Linux B | 代理端口监听正常，但 HTTP/TLS 协议不可用 | Codex 专用切换到有效端口，请求 4.62 秒返回 |
| 远程 Linux C | curl 使用 SSH 代理，但静态 Codex 绕过代理直连 | 回环反向代理 + 自定义 provider，Doctor 全绿，请求 7.476 秒返回 |

详细过程见 [`references/cases.md`](references/cases.md)。

## 安全边界

- 只操作用户明确授权的本地或远程主机。
- 不会仅因为 `ping`、Google 或 Baidu 可访问就判断 Codex 网络正常。
- 不会在没有证据时关闭所有 MCP、Apps 或安全限制。
- 不会擅自终止仍在使用的交互式 Codex 会话。
- 不会擅自替换 bridge 或 Gateway 凭据。
- 修改配置前保留明确命名的备份，并在结果中报告回滚路径。

## 目录结构

```text
codex-network-repair/
├── SKILL.md
├── README.md
├── agents/
│   └── openai.yaml
├── references/
│   └── cases.md
└── scripts/
    ├── diagnose_codex_network.sh
    └── codex_loopback_reverse_proxy.mjs
```

`SKILL.md` 是 Codex 的运行说明；`README.md` 面向 GitHub 用户；`references/` 保存案例经验；`scripts/` 提供确定性的只读诊断。

## 验证 Skill

如果本机安装了 Codex 的 `skill-creator`，可以运行：

```bash
python3 ~/.codex/skills/.system/skill-creator/scripts/quick_validate.py .
bash -n scripts/diagnose_codex_network.sh
./scripts/diagnose_codex_network.sh --help
node --check scripts/codex_loopback_reverse_proxy.mjs
```

## 发布前检查

只提交这个 Skill 目录。不要把以下本机或远程文件复制进仓库：

- `~/.codex/auth.json`
- `~/.codex/logs_2.sqlite`
- `~/.codex/state_*.sqlite`
- 实际服务器地址、用户名、令牌和私有代理订阅
- `config.toml`、shell rc 或 bridge 配置的私人备份

发布前请检查：

```bash
git status --short
git diff --cached
```

确认仓库中只有 Skill 本身及你主动添加的许可证等公开文件。
