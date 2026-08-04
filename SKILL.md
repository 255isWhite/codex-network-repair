---
name: codex-network-repair
description: Diagnose and safely repair Codex CLI, Codex desktop app-server, and codex-bridge connectivity failures. Use for first-turn Working hangs, response timeouts, curl working while Codex fails, stale Clash or proxy ports, WebSocket handshake failures, proxy variables not inherited or consumed by Codex, static Linux binaries that bypass proxychains, SSH reverse-tunnel setups, model-list refresh timeouts, or MCP/apps startup delays on macOS or remote Linux hosts.
---

# Codex Network Repair

Resolve the failing layer instead of treating every timeout as a generic network problem. Preserve user configuration, avoid global proxy changes when a Codex-scoped fix is sufficient, and verify with a fresh process plus a real model request.

## Start safely

1. Confirm the target host and that the user authorized access.
2. Use read-only inspection first. Do not kill an active Codex session, replace credentials, or change global/system proxy settings without specific need and authority.
3. Back up every file immediately before editing it. Use an explicit, collision-checked backup name.
4. Keep secrets out of output. When inspecting process environments, print only proxy variables and redact proxy URL userinfo.
5. Run `scripts/diagnose_codex_network.sh` on the affected host when shell access is available. Pass each plausible proxy URL separately; a listening TCP port is not proof that it implements a working HTTP or SOCKS proxy.

## Diagnose by layer

### 1. Establish the symptom and process surface

Identify whether the failure affects:

- a fresh interactive CLI;
- `codex exec`;
- the desktop app/app-server;
- a VS Code app-server; or
- a `codex-bridge` managed app-server.

Record the Codex version, executable path, process age, parent process, and current `~/.codex/config.toml`. Long-lived app-servers can retain stale environment or configuration.

### 2. Prove the proxy protocol

For every candidate port:

1. Check its listener with `ss -lntp` on Linux or `lsof -nP -iTCP` on macOS.
2. Test the actual protocol, not only TCP acceptance:

```bash
curl -sS -o /dev/null -w 'http=%{http_code} total=%{time_total}\n' \
  -x http://127.0.0.1:PORT \
  https://chatgpt.com/backend-api/codex/models
```

Treat HTTP `200` or `401` as network success; authentication determines which one appears. TLS EOF, timeout, connection refusal, or HTTP `000` means that URL/port/protocol is unusable. Test `socks5h://` separately only when the proxy claims SOCKS support.

Do not use `ping`, Google, or Baidu alone as proof. ICMP may be blocked, and ordinary websites do not exercise the Codex endpoint or WebSocket path.

### 3. Compare effective environments

Compare the fresh shell, stuck CLI PID, desktop/app-server PID, and bridge app-server PID. On Linux, read only proxy entries from `/proc/PID/environ`; on macOS, filter `ps eww` output before displaying it.

Look for:

- an old port inherited by an already-running terminal;
- lowercase variables set but uppercase variables absent, or the reverse;
- `ALL_PROXY` using an unsupported scheme;
- a bridge configured for one port while its child inherited another; and
- a GUI app launched without shell proxy variables.

### 4. Prove the model client consumed the proxy

A successful proxied `curl` proves the tunnel and proxy, not that the Codex
model client used either one. When `curl` succeeds but `codex exec` still
times out, run one short request with targeted connection logging:

```bash
RUST_LOG='codex_api=debug,codex_core::client=debug,hyper_util::client::legacy::connect::http=debug' \
  timeout 25s codex exec --skip-git-repo-check \
  -c model_reasoning_effort=low 'Reply exactly OK'
```

Do not enable broad trace logging that could include headers or bodies. If the
connection logs repeatedly show direct public destinations while the verified
proxy receives no traffic, treat proxy non-consumption as the primary failure;
do not spend more turns tuning WebSockets or Apps.

Before trying `proxychains`, `tsocks`, or any `LD_PRELOAD` interception, inspect
the executable:

```bash
file "$(command -v codex)"
ldd "$(command -v codex)" 2>&1 || true
```

`LD_PRELOAD` cannot intercept a statically linked executable. Official Linux
standalone releases may be static musl binaries, so verify the artifact instead
of assuming proxychains will affect it. A proxychains-wrapped dynamic `curl`
succeeding says nothing about a static Codex binary.

### 5. Use Codex-native evidence

Run:

```bash
codex doctor --no-color --ascii --summary
codex --version
codex mcp list
```

Query `~/.codex/logs_2.sqlite` read-only when necessary. Focus on timestamps and targets rather than conversation text. Useful signatures include:

- `connecting to websocket` without `successfully connected`;
- repeated connections to a stale proxy port;
- `Falling back from WebSockets to HTTPS transport`;
- `failed to refresh available models`;
- `waiting for MCP server tools ... startup_complete=false`;
- remote-control WebSocket timeouts; and
- request completion for `/models` or `/responses`.

Read `references/cases.md` when matching a known failure pattern or explaining why a proposed repair is justified.

## Choose the narrowest repair

### Stale or bad proxy port

Prefer a shell function that scopes the verified proxy to Codex instead of exporting it globally:

```bash
codex() {
    local codex_proxy="http://127.0.0.1:VERIFIED_PORT"
    if ! nc -z -w 1 127.0.0.1 VERIFIED_PORT >/dev/null 2>&1; then
        printf '%s\n' "Codex proxy is unavailable at 127.0.0.1:VERIFIED_PORT" >&2
        return 1
    fi
    http_proxy="$codex_proxy" https_proxy="$codex_proxy" \
    HTTP_PROXY="$codex_proxy" HTTPS_PROXY="$codex_proxy" \
    all_proxy="$codex_proxy" ALL_PROXY="$codex_proxy" \
    no_proxy="127.0.0.1,localhost,::1" \
    NO_PROXY="127.0.0.1,localhost,::1" \
    command codex "$@"
}
```

Place it after proxy-manager initialization in the active shell rc file. Adapt the port-check command for platforms without `nc`. Do not set `ALL_PROXY=socks5://...` unless SOCKS was tested successfully.

### HTTPS works but first WebSocket stalls

Create a non-reserved provider and disable WebSockets:

```toml
model_provider = "openai-http"

[model_providers.openai-http]
name = "OpenAI HTTP"
wire_api = "responses"
requires_openai_auth = true
supports_websockets = false
```

Do not attempt to override the reserved built-in `openai` provider. Test this configuration with command-line overrides before persisting it. This repair trades WebSocket transport for predictable HTTPS behavior and is appropriate only when logs or Doctor show the WebSocket path is the delay.

### Remote model client bypasses the shell proxy

Use this only when targeted logs prove that the model client still connects
directly, the remote host cannot reach ChatGPT, and the user accepts a dependency
on the SSH client machine.

1. Run a narrow HTTP reverse proxy on the trusted client machine. Bind it to
   loopback, forward only `GET /models` and `POST /responses`, stream responses,
   and never log authorization headers or request bodies. Use
   `scripts/codex_loopback_reverse_proxy.mjs` when Node.js is available.
2. Use SSH `RemoteForward` to expose that client loopback service only as a
   remote loopback port. Do not bind either end to a LAN address.
3. Point a non-reserved Codex provider at the remote loopback port:

```toml
model_provider = "ssh-local"

[model_providers.ssh-local]
name = "OpenAI via local SSH tunnel"
base_url = "http://127.0.0.1:17891"
wire_api = "responses"
requires_openai_auth = true
supports_websockets = false
```

4. Supervise the client-side reverse proxy with the platform service manager
   (`launchd`, systemd, or an equivalent). Do not assume `nohup` or an SSH
   `LocalCommand` child will survive the launching process or automation sandbox.
5. If Doctor separately probes the built-in ChatGPT base URL, retain a
   Codex-scoped shell proxy for diagnostics and set `NO_PROXY` for the loopback
   provider. The real model request and Doctor reachability probe can require
   different routes.

Forward both `/models` and `/responses`. Forwarding only `/responses` causes
model refresh 404s or startup warnings even when conversations eventually work.
Do not copy ChatGPT tokens to the client proxy; pass the incoming authorization
headers through in memory and keep the service loopback-only.

### codex-bridge does not inherit the proxy

If the existing bridge schema supports it, set its verified endpoint:

```yaml
proxy:
  enabled: true
  host: 127.0.0.1
  port: VERIFIED_PORT
  bypass:
    - 127.0.0.1
    - localhost
    - ::1
```

Restart through the installed bridge CLI rather than killing its process tree manually:

```bash
codex-bridge --config ~/.config/codex-bridge/config.yaml restart
codex-bridge --config ~/.config/codex-bridge/config.yaml status
```

Then verify the new app-server PID and its proxy-only environment. Treat gateway credential rejection as a separate authentication problem; do not re-enroll or replace credentials without user/admin direction.

### MCP or apps startup blocks tool construction

Disable only the component named in logs. If `codex_apps` repeatedly remains `startup_complete=false`, temporarily set `features.apps = false`; disclose that connectors/apps become unavailable. If one configured MCP server hits its startup timeout, fix its command/environment or disable only that server. Do not disable all MCP or apps merely because a network request is slow.

### Stale app-server

After persisting configuration, restart the owning desktop app or managed bridge so it reloads settings. Preserve active work: ask before terminating an interactive session, and prefer a fresh terminal for CLI validation.

## Validate the repair

Use a brand-new login or interactive shell without manually exporting proxy variables.

1. Confirm `type codex` resolves to the intended wrapper when one was installed.
2. Run Doctor. Require HTTP reachability and no WebSocket warning when WebSockets were intentionally disabled.
3. Send a real low-reasoning request and time it:

```bash
/usr/bin/time -p codex exec --skip-git-repo-check \
  -c model_reasoning_effort=low \
  "Reply exactly OK"
```

4. Require a completed response containing `OK`; report elapsed time and any remaining warnings.
5. For bridge repairs, confirm the restarted app-server process inherited the verified proxy.
6. Report file changes, backup paths, functional tradeoffs, and whether an already-running old process still needs to be exited.

## Resources

- Run `scripts/diagnose_codex_network.sh` for a redacted, read-only baseline on macOS or Linux.
- Run `scripts/codex_loopback_reverse_proxy.mjs` only for the proven remote-static-client case. Keep it loopback-only and supervise it.
- Read `references/cases.md` for the distilled cases that motivated the decision rules.
