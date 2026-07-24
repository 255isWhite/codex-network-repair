#!/usr/bin/env bash

# Read-only Codex network baseline for macOS and Linux.
set -u

proxy_url=""
codex_bin="${CODEX_BIN:-}"
log_limit=40

usage() {
    cat <<'EOF'
Usage: diagnose_codex_network.sh [--proxy URL] [--codex PATH] [--log-limit N]

Examples:
  diagnose_codex_network.sh --proxy http://127.0.0.1:7890
  diagnose_codex_network.sh --codex ~/.local/bin/codex --log-limit 80
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --proxy)
            proxy_url="${2:-}"
            shift 2
            ;;
        --codex)
            codex_bin="${2:-}"
            shift 2
            ;;
        --log-limit)
            log_limit="${2:-40}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

case "$log_limit" in
    ''|*[!0-9]*)
        printf '%s\n' '--log-limit must be an integer' >&2
        exit 2
        ;;
esac

if [ -z "$codex_bin" ]; then
    codex_bin="$(command -v codex 2>/dev/null || true)"
fi

section() {
    printf '\n-- %s --\n' "$1"
}

redact_proxy() {
    sed -E 's#(https?://)[^/@:]+:[^/@]+@#\1<redacted>@#g'
}

run_with_proxy() {
    if [ -n "$proxy_url" ]; then
        env \
            http_proxy="$proxy_url" \
            https_proxy="$proxy_url" \
            HTTP_PROXY="$proxy_url" \
            HTTPS_PROXY="$proxy_url" \
            all_proxy="$proxy_url" \
            ALL_PROXY="$proxy_url" \
            no_proxy="127.0.0.1,localhost,::1" \
            NO_PROXY="127.0.0.1,localhost,::1" \
            "$@"
    else
        "$@"
    fi
}

section system
printf 'date=%s\n' "$(date -Iseconds 2>/dev/null || date)"
printf 'user=%s\n' "${USER:-unknown}"
printf 'home=%s\n' "${HOME:-unknown}"
uname -a 2>/dev/null || true

section codex
if [ -n "$codex_bin" ] && [ -x "$codex_bin" ]; then
    printf 'path=%s\n' "$codex_bin"
    "$codex_bin" --version 2>&1 || true
else
    printf '%s\n' 'Codex executable not found'
fi

section shell-proxy-environment
env | grep -iE '^(http|https|all|no)_proxy=' | sort | redact_proxy || true

if [ -n "$proxy_url" ]; then
    section candidate-proxy
    printf 'url=%s\n' "$(printf '%s\n' "$proxy_url" | redact_proxy)"
    proxy_addr="${proxy_url#*://}"
    proxy_addr="${proxy_addr##*@}"
    proxy_addr="${proxy_addr%%/*}"
    proxy_host="${proxy_addr%%:*}"
    proxy_port="${proxy_addr##*:}"

    if [ "$proxy_host" != "$proxy_port" ] && command -v nc >/dev/null 2>&1; then
        if nc -z -w 1 "$proxy_host" "$proxy_port" >/dev/null 2>&1; then
            printf 'tcp=%s:%s open\n' "$proxy_host" "$proxy_port"
        else
            printf 'tcp=%s:%s closed-or-unreachable\n' "$proxy_host" "$proxy_port"
        fi
    fi

    if command -v curl >/dev/null 2>&1; then
        curl --connect-timeout 5 --max-time 15 -sS -o /dev/null \
            -w 'codex-models http=%{http_code} connect=%{time_connect} total=%{time_total}\n' \
            -x "$proxy_url" \
            https://chatgpt.com/backend-api/codex/models 2>&1 || true
    fi
fi

section relevant-processes
ps -eo pid,ppid,etime,args 2>/dev/null \
    | grep -E '[c]odex|[m]ihomo|[c]lash|[s]ervice-launcher' \
    | head -n 100 || true

section codex-process-proxy-environments
if command -v pgrep >/dev/null 2>&1; then
    pgrep -u "$(id -u)" -f 'codex|service-launcher' 2>/dev/null | head -n 20 | while read -r pid; do
        [ -n "$pid" ] || continue
        printf 'PID %s\n' "$pid"
        if [ -r "/proc/$pid/environ" ]; then
            tr '\0' '\n' < "/proc/$pid/environ" \
                | grep -iE '^(http|https|all|no)_proxy=' \
                | sort \
                | redact_proxy || printf '%s\n' '(no proxy variables)'
        elif ps eww -p "$pid" -o command= >/dev/null 2>&1; then
            ps eww -p "$pid" -o command= 2>/dev/null \
                | tr ' ' '\n' \
                | grep -iE '^(http|https|all|no)_proxy=' \
                | sort \
                | redact_proxy || printf '%s\n' '(no proxy variables)'
        fi
    done
fi

section relevant-config
if [ -f "${HOME:-}/.codex/config.toml" ]; then
    grep -nEi 'model_provider|supports_websockets|proxy|startup_timeout|mcp_servers|features|apps' \
        "${HOME}/.codex/config.toml" | head -n 160 || true
else
    printf '%s\n' '~/.codex/config.toml not found'
fi

section doctor
if [ -n "$codex_bin" ] && [ -x "$codex_bin" ]; then
    run_with_proxy "$codex_bin" doctor --no-color --ascii --summary 2>&1 || true
else
    printf '%s\n' 'Skipped: Codex executable not found'
fi

section recent-network-log-signatures
log_db="${HOME:-}/.codex/logs_2.sqlite"
if [ -f "$log_db" ] && command -v sqlite3 >/dev/null 2>&1; then
    sqlite3 -separator ' | ' "$log_db" \
        "SELECT datetime(ts,'unixepoch','localtime'), level, target,
                substr(replace(feedback_log_body,char(10),' '),1,500), process_uuid
         FROM logs
         WHERE (
                 level IN ('WARN','ERROR')
                 AND target NOT LIKE 'codex_api::sse%'
                 AND target NOT LIKE 'codex_core::session::handlers%'
                 AND target NOT LIKE 'codex_core::stream_events_utils%'
               )
            OR (
                 target IN (
                   'codex_api::endpoint::responses_websocket',
                   'codex_core::client',
                   'codex_models_manager::manager',
                   'codex_mcp::connection_manager',
                   'hyper_util::client::legacy::connect::http'
                 )
                 AND (
                   feedback_log_body LIKE '%connecting to websocket%'
                   OR feedback_log_body LIKE '%Falling back from WebSockets%'
                   OR feedback_log_body LIKE '%startup_complete=false%'
                   OR feedback_log_body LIKE '%failed to refresh available models%'
                 )
               )
         ORDER BY id DESC LIMIT ${log_limit};" 2>/dev/null || true
else
    printf '%s\n' 'Skipped: logs DB or sqlite3 not available'
fi
