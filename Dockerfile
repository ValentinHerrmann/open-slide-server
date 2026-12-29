# syntax=docker/dockerfile:1
# Two images:
#   gateway: stock Caddy + Squid -> services "gateway", "claude-proxy" and "egress-proxy"
#   app:     Node + Claude Code CLI + git + python -> "editor", "admin", "worker", "builder", "deps"
# All code of this repo is baked in (read-only at runtime); data lives in ./data.
# Base images are pinned by digest, for the tag in the comment above each FROM (get the current one:
# docker buildx imagetools inspect <tag>); the package upgrades below add the
# security fixes released since that base image was built.

# caddy:2.11.9
FROM caddy@sha256:ba5419d52b77fc3e52d78418342ed27f009d9d36dbae790d12a5dfbbde1b4ab7 AS gateway
# The official binary carries a file capability (bind :80). We listen on 8080 and run with
# no-new-privileges + no capabilities, where such a binary can't be executed: copy it to drop it.
RUN cp /usr/bin/caddy /usr/bin/caddy.new && mv /usr/bin/caddy.new /usr/bin/caddy \
 && apk upgrade --no-cache && apk add --no-cache squid
COPY gateway/ /etc/open-slide/gateway/
COPY proxy/ /etc/open-slide/proxy/
COPY egress/ /etc/open-slide/egress/
ENV XDG_DATA_HOME=/tmp XDG_CONFIG_HOME=/tmp
ENTRYPOINT ["/bin/sh", "/etc/open-slide/gateway/entrypoint.sh"]

# node:22-bookworm-slim
FROM node@sha256:c88745c2d38bc82ba20d2bdfdb18423b1d2b8968dbcfc6dbae140044ed14b31e AS app
# npm is updated because the copy in the Node image bundles outdated packages. Install scripts are off;
# Claude Code needs only its own (install.cjs sets up the native binary).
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
