# Codex Network Repair Cases

## Contents

1. Remote Linux: HTTP works but apps and bridge do not
2. macOS: first-turn WebSocket stall
3. Remote Linux: listening proxy port with broken protocol
4. Remote Linux: curl uses an SSH proxy but static Codex connects directly
5. General lessons

## 1. Remote Linux: HTTP works but apps and bridge do not

### Symptom

`curl` could access public websites through Clash, but Codex CLI conversations timed out. An old proxy port remained in part of the environment.

### Evidence

- Clash's verified mixed endpoint was `127.0.0.1:7890`.
- The Codex apps MCP remained in startup state and delayed tool-list construction.
- The managed bridge app-server did not initially inherit the verified proxy.
- Ordinary website access did not prove the Codex model or apps endpoints were usable.

### Repair

- Point bridge proxy configuration and its child environment at the verified endpoint.
- Restart the bridge through its service CLI.
- Disable apps only after logs proved the apps MCP was the remaining blocker.
- Validate with a real `hello` request, not only `curl`.

### Lesson

Treat CLI model traffic, apps/connectors MCP traffic, and bridge traffic as separate consumers. One successful `curl` does not establish that all three received the same proxy.

## 2. macOS: first-turn WebSocket stall

### Symptom

Later turns worked, but the first conversation stayed in Working for a long time.

### Evidence

- HTTPS model-list requests through `127.0.0.1:7890` returned successfully.
- The first turn logged `connecting to websocket` without a successful handshake.
- The app-server had proxied HTTPS sockets and a separate direct TCP connection stuck in `SYN_SENT`.
- After the failed first attempt, subsequent requests used HTTPS and became responsive.

### Repair

- Add a custom `openai-http` provider with `supports_websockets = false`.
- Add a zsh `codex` wrapper that injects the verified Clash proxy only for Codex.
- Restart the desktop app for new threads and validate in a fresh shell.

### Result

Doctor reported WebSocket intentionally disabled and provider endpoints reachable. A real `OK` request completed in about five seconds.

### Lesson

If HTTPS is healthy and only the WebSocket handshake stalls, waiting for automatic fallback is unnecessary. Force HTTPS rather than broadening global proxy settings.

## 3. Remote Linux: listening proxy port with broken protocol

### Symptom

A running Codex process repeatedly failed model refreshes even though its configured proxy port accepted TCP connections.

### Evidence

- The stuck process inherited `127.0.0.1:7893` from a proxy manager.
- Port 7893 accepted TCP, but an HTTP proxy request produced TLS EOF and HTTP `000`.
- A different existing endpoint, `127.0.0.1:7890`, returned from the Codex models URL in under a second.
- The bridge already referenced 7890, while interactive shells restored 7893.

### Repair

- Keep the proxy manager unchanged for unrelated applications.
- Override proxy variables only inside Bash and zsh `codex` functions.
- Force HTTPS with the custom provider.
- Restart the long-running bridge and verify the new app-server environment.

### Result

Doctor reported all connectivity checks healthy. A fresh-shell `OK` request completed in 4.62 seconds instead of incurring the earlier model-refresh delay.

### Lesson

`LISTEN` and `/dev/tcp` checks establish only transport acceptance. Always run a TLS/HTTP request through the declared proxy protocol before choosing a port.

## 4. Remote Linux: curl uses an SSH proxy but static Codex connects directly

### Symptom

A remote GPU server had no Codex installation and could not connect directly to
the ChatGPT model endpoint. A local macOS machine could reach ChatGPT through
Clash. After installing Codex CLI 0.146.0 and completing device authentication,
an SSH reverse-forwarded HTTP proxy made `curl` return the expected `401`, but
real Codex conversations still timed out and retried.

### Why this took longer than expected

Several individually plausible checks described different network consumers:

- Doctor reported HTTP reachability when proxy variables were present, but the
  model client still connected directly.
- Disabling Apps and WebSockets removed secondary delays without repairing the
  main model route.
- Authenticated `/models` requests through `curl` returned `200`, proving the
  account, token, proxy, and SSH tunnel were healthy.
- Targeted `RUST_LOG` output showed Codex connecting to public IP addresses
  instead of the reverse-forwarded loopback proxy.
- Proxychains successfully intercepted dynamic `curl`, but the installed Codex
  artifact was a statically linked musl binary. `LD_PRELOAD` therefore could not
  affect it.
- The official release did not provide a dynamically linked GNU/Linux Codex
  binary suitable for this interception path.

The long path came from treating `curl`, Doctor, login, model refresh, Apps,
WebSockets, and the model response stream as if they shared one HTTP stack.
They did not.

### Repair

- Run a minimal reverse proxy on the trusted macOS client, bound only to
  `127.0.0.1`. Allow only `GET /models`, `POST /responses`, and a local health
  check; stream bodies without logging credentials or content.
- Expose that service on the remote host through an SSH `RemoteForward` bound to
  remote loopback.
- Configure a non-reserved `ssh-local` provider whose `base_url` is the remote
  loopback port and whose WebSocket support is disabled.
- Keep a separate Codex-scoped HTTP proxy wrapper for Doctor's built-in ChatGPT
  reachability probe, with `NO_PROXY=127.0.0.1,localhost,::1` so model traffic
  continues to use the loopback provider.
- Disable Apps only after repeated failures to the Apps/MCP endpoint proved it
  was an independent delay. Disclose that connector functionality is lost.
- Install the reverse proxy as a user service. A `nohup` process and a child
  launched from SSH `LocalCommand` were both reaped by their launch environment.
- Forward `/models` as well as `/responses`; the first implementation omitted
  `/models` and caused immediate model-refresh 404s.

### Result

A cold SSH login resolved `codex` to the intended wrapper. Doctor reported
`17 ok`, `0 warn`, and `0 fail`. A real low-reasoning request returned exactly
`OK` in 7.476 seconds.

### Faster decision path

1. Prove the SSH tunnel and proxy protocol with the exact Codex models URL.
2. If `curl` succeeds but Codex hangs, enable targeted connection debug logging
   immediately and compare destinations.
3. If Codex still connects directly, inspect `file` and `ldd` before attempting
   proxychains. Skip `LD_PRELOAD` for static binaries.
4. Use a loopback reverse proxy plus a custom HTTP provider; route both models
   and responses.
5. Supervise the proxy from the start and validate from a new SSH master.
6. Treat Doctor's built-in reachability probe as a separate consumer from the
   active custom provider.

### Lesson

The strongest evidence is the destination used by the failing Codex process.
Neither a healthy curl, a successful login, nor a green Doctor proxy probe proves
that the model client consumed the same proxy.

## 5. General lessons

- Separate DNS, TCP, proxy protocol, TLS, HTTPS, WebSocket, MCP, and model-response tests.
- Inspect the environment of the failing process, not just the current SSH shell.
- Test both lowercase and uppercase proxy variables.
- Prove that the failing Codex process consumed the proxy; do not infer it from curl or Doctor.
- Check static versus dynamic linkage before proposing `LD_PRELOAD` interception.
- Route both `/models` and `/responses` when using a narrow reverse proxy.
- Supervise helper daemons instead of relying on `nohup` inside an automation process.
- Avoid assuming a port number from historical convention.
- Prefer Codex-scoped wrappers over global shell exports.
- Use a non-reserved provider ID when changing `supports_websockets`.
- Restart long-lived app-servers after configuration changes.
- Preserve active sessions and backups.
- Finish with Doctor plus a real model request from a fresh process.
