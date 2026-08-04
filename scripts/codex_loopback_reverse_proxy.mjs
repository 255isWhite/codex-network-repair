#!/usr/bin/env node

import http from "node:http";
import https from "node:https";

const listenHost = process.env.CODEX_PROXY_LISTEN_HOST ?? "127.0.0.1";
const listenPort = Number.parseInt(
  process.env.CODEX_PROXY_LISTEN_PORT ?? "17891",
  10,
);
const upstreamBase = new URL(
  process.env.CODEX_PROXY_UPSTREAM_BASE ??
    "https://chatgpt.com/backend-api/codex/",
);

if (!Number.isInteger(listenPort) || listenPort < 1 || listenPort > 65535) {
  throw new Error("CODEX_PROXY_LISTEN_PORT must be an integer from 1 to 65535");
}

const loopbackHosts = new Set(["127.0.0.1", "::1", "localhost"]);
if (
  !loopbackHosts.has(listenHost) &&
  process.env.CODEX_PROXY_ALLOW_NON_LOOPBACK !== "1"
) {
  throw new Error(
    "Refusing a non-loopback listener; set CODEX_PROXY_ALLOW_NON_LOOPBACK=1 only after a security review",
  );
}

if (upstreamBase.protocol !== "https:") {
  throw new Error("CODEX_PROXY_UPSTREAM_BASE must use HTTPS");
}

const hopByHopHeaders = new Set([
  "connection",
  "keep-alive",
  "proxy-authenticate",
  "proxy-authorization",
  "te",
  "trailer",
  "transfer-encoding",
  "upgrade",
]);

function copyHeaders(source, includeHost = false) {
  const result = {};
  for (const [name, value] of Object.entries(source)) {
    if (!hopByHopHeaders.has(name.toLowerCase()) && value !== undefined) {
      result[name] = value;
    }
  }
  if (includeHost) {
    result.host = upstreamBase.host;
  }
  return result;
}

function upstreamPath(pathname, search) {
  const prefix = upstreamBase.pathname.endsWith("/")
    ? upstreamBase.pathname.slice(0, -1)
    : upstreamBase.pathname;
  return `${prefix}${pathname}${search}`;
}

const server = http.createServer((clientRequest, clientResponse) => {
  if (clientRequest.method === "GET" && clientRequest.url === "/healthz") {
    clientResponse.writeHead(200, { "content-type": "text/plain" });
    clientResponse.end("ok\n");
    return;
  }

  const requestUrl = new URL(clientRequest.url ?? "/", "http://localhost");
  const allowed =
    (clientRequest.method === "GET" && requestUrl.pathname === "/models") ||
    (clientRequest.method === "POST" && requestUrl.pathname === "/responses");

  if (!allowed) {
    clientResponse.writeHead(404, { "content-type": "text/plain" });
    clientResponse.end("not found\n");
    return;
  }

  const upstreamRequest = https.request(
    {
      hostname: upstreamBase.hostname,
      port: upstreamBase.port || 443,
      method: clientRequest.method,
      path: upstreamPath(requestUrl.pathname, requestUrl.search),
      headers: copyHeaders(clientRequest.headers, true),
    },
    (upstreamResponse) => {
      clientResponse.writeHead(
        upstreamResponse.statusCode ?? 502,
        copyHeaders(upstreamResponse.headers),
      );
      upstreamResponse.pipe(clientResponse);
    },
  );

  upstreamRequest.on("error", (error) => {
    if (!clientResponse.headersSent) {
      clientResponse.writeHead(502, { "content-type": "text/plain" });
    }
    clientResponse.end("upstream request failed\n");
    process.stderr.write(`${new Date().toISOString()} ${error.message}\n`);
  });

  clientRequest.on("aborted", () => upstreamRequest.destroy());
  clientRequest.pipe(upstreamRequest);
});

server.requestTimeout = 0;
server.headersTimeout = 30_000;
server.keepAliveTimeout = 5_000;

server.listen(listenPort, listenHost, () => {
  process.stdout.write(`listening on http://${listenHost}:${listenPort}\n`);
});

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.on(signal, () => server.close(() => process.exit(0)));
}
