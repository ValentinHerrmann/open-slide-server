# syntax=docker/dockerfile:1
# Two images:
#   gateway: Caddy + Squid -> services "gateway", "claude-proxy" and "egress-proxy"
#   app:     Node + Claude Code CLI + git + python -> "editor", "admin", "worker", "builder", "deps"
# All code of this repo is baked in (read-only at runtime); data lives in ./data.
# Base images are pinned by digest, for the tag in the comment above each FROM (get the current one:
# docker buildx imagetools inspect <tag>); the package upgrades below add the
# security fixes released since that base image was built.

# caddy:2.11.9-builder
# Same Caddy release, compiled with a current Go: the official 2.11.9 binary was built with Go 1.27.3 and
# older libraries that have known CVEs. Remove this stage (and the COPY below) once a Caddy release is
# built with Go >= 1.27.5, x/net >= 0.64.0, klauspost/compress >= 1.20.2 and OpenTelemetry (otel, otel/sdk,
# otel/sdk/log) >= 1.47.0 (check: go version -m caddy).
FROM --platform=$BUILDPLATFORM caddy@sha256:409a9e515de42fb07fda78ac23b0c37f75d6a039858c399cad3de5c1c97eeeeb AS caddy-build
ARG TARGETOS TARGETARCH
# No file capability on the binary: we listen on 8080 and run with no-new-privileges + no capabilities,
# where a binary that carries one can't be executed.
RUN GOOS=$TARGETOS GOARCH=$TARGETARCH XCADDY_SETCAP=0 xcaddy build v2.11.9 --output /caddy \
      --replace golang.org/x/net=golang.org/x/net@v0.65.0 \
      --replace github.com/klauspost/compress=github.com/klauspost/compress@v1.20.2 \
      --replace go.opentelemetry.io/otel=go.opentelemetry.io/otel@v1.47.0 \
      --replace go.opentelemetry.io/otel/trace=go.opentelemetry.io/otel/trace@v1.47.0 \
      --replace go.opentelemetry.io/otel/metric=go.opentelemetry.io/otel/metric@v1.47.0 \
      --replace go.opentelemetry.io/otel/log=go.opentelemetry.io/otel/log@v1.47.0 \
      --replace go.opentelemetry.io/otel/sdk=go.opentelemetry.io/otel/sdk@v1.47.0 \
      --replace go.opentelemetry.io/otel/sdk/log=go.opentelemetry.io/otel/sdk/log@v1.47.0 \
      --replace go.opentelemetry.io/otel/sdk/metric=go.opentelemetry.io/otel/sdk/metric@v1.47.0

# caddy:2.11.9
FROM caddy@sha256:ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7 AS gateway
COPY --from=caddy-build /caddy /usr/bin/caddy
RUN apk upgrade --no-cache && apk add --no-cache squid
COPY gateway/ /etc/open-slide/gateway/
COPY proxy/ /etc/open-slide/proxy/
COPY egress/ /etc/open-slide/egress/
ENV XDG_DATA_HOME=/tmp XDG_CONFIG_HOME=/tmp
ENTRYPOINT ["/bin/sh", "/etc/open-slide/gateway/entrypoint.sh"]

# node:22-bookworm-slim
FROM node@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e AS app
# npm is updated because the copy in the Node image bundles outdated packages. Install scripts are off;
# Claude Code needs only its own (install.cjs sets up the native binary).
# Scanners still report tar, glob, minimatch and postcss-selector-parser: these are bundled inside npm, and no
# npm release has the patched versions yet (12.2.3 bundles the same ones). Update npm once one does.
RUN apt-get update \
 && apt-get upgrade -y \
 && apt-get install -y --no-install-recommends ca-certificates git openssh-client python3 \
 && rm -rf /var/lib/apt/lists/* \
 && npm install -g --ignore-scripts npm@11.21.3 \
 && npm install -g --ignore-scripts @anthropic-ai/claude-code@2.1.330 \
 && node /usr/local/lib/node_modules/@anthropic-ai/claude-code/install.cjs \
 && npm cache clean --force
COPY editor/ /opt/open-slide/editor/
COPY admin/ /opt/open-slide/admin/
COPY worker/ /opt/open-slide/worker/
COPY runner/ /opt/open-slide/runner/
COPY templates/ /opt/open-slide/templates/
USER node
WORKDIR /workspace
