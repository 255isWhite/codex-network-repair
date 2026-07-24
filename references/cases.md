# Codex Network Repair Cases

## Contents

1. Remote Linux: HTTP works but apps and bridge do not
2. macOS: first-turn WebSocket stall
3. Remote Linux: listening proxy port with broken protocol
4. General lessons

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

## 4. General lessons

- Separate DNS, TCP, proxy protocol, TLS, HTTPS, WebSocket, MCP, and model-response tests.
- Inspect the environment of the failing process, not just the current SSH shell.
- Test both lowercase and uppercase proxy variables.
- Avoid assuming a port number from historical convention.
- Prefer Codex-scoped wrappers over global shell exports.
- Use a non-reserved provider ID when changing `supports_websockets`.
- Restart long-lived app-servers after configuration changes.
- Preserve active sessions and backups.
- Finish with Doctor plus a real model request from a fresh process.
