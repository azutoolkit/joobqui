# syntax=docker/dockerfile:1
FROM node:22.22.0-alpine@sha256:e4bf2a82ad0a4037d28035ae71529873c069b13eb0455466ae0bc13363826e34 AS console-deps
WORKDIR /console
RUN corepack enable
COPY frontend/package.json frontend/pnpm-lock.yaml ./
RUN --mount=type=secret,id=proxy_ca \
    set -eu; if [ -s /run/secrets/proxy_ca ]; then export NODE_EXTRA_CA_CERTS=/run/secrets/proxy_ca; fi; pnpm install --frozen-lockfile
FROM console-deps AS console
COPY frontend/ ./
RUN NUXT_CONTROL_PLANE=true NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm exec nuxt generate

FROM crystallang/crystal:1.22.2-alpine@sha256:a0c2fb92a6ce855e8d40bdffe729e2fcccf98dac929d0f9f589fad8c88e297a1 AS builder
WORKDIR /app
# Never embed private repository credentials in image layers or build arguments.
COPY shard.yml shard.lock ./
RUN --mount=type=secret,id=github_token --mount=type=secret,id=proxy_ca \
    set -eu; \
    if [ -s /run/secrets/proxy_ca ]; then export SSL_CERT_FILE=/run/secrets/proxy_ca GIT_SSL_CAINFO=/run/secrets/proxy_ca; fi; \
    if [ -s /run/secrets/github_token ]; then \
      export GIT_CONFIG_COUNT=1 GIT_CONFIG_VALUE_0="https://github.com/" \
        GIT_CONFIG_KEY_0="url.https://x-access-token:$(cat /run/secrets/github_token)@github.com/.insteadOf"; \
    fi; \
    shards install --frozen
COPY src/ ./src/
RUN crystal build src/control.cr --release --static -o /app/joobqui && rm -rf /root/.cache/crystal

# Separate test artifact: private fixture routing lives in specs, not production.
FROM builder AS integration-builder
COPY spec/ ./spec/
COPY scripts/check-recovery.cr ./scripts/check-recovery.cr
RUN crystal build scripts/check-recovery.cr --static -o /app/recovery-check
RUN crystal build spec/compose_runner.cr -Dcompose_smoke --static -o /app/control-spec

FROM alpine:3.24.3@sha256:be2656061b536c1883c4034790e21d0a09c5aaaf51968b89368a3c0371ea2c9a AS integration
COPY --from=integration-builder /app/control-spec /usr/local/bin/control-spec
COPY --from=integration-builder /app/recovery-check /usr/local/bin/recovery-check
COPY --from=integration-builder /usr/share/zoneinfo /usr/share/zoneinfo
ENTRYPOINT ["control-spec"]
CMD []

FROM alpine:3.24.3@sha256:be2656061b536c1883c4034790e21d0a09c5aaaf51968b89368a3c0371ea2c9a AS runtime
# Builder already contains the public CA bundle. No runtime package-manager
# downloads, build tools, credentials or session-specific proxy CA are retained.
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN addgroup -S joobqui && adduser -S -u 10001 -G joobqui -h /app joobqui
WORKDIR /app
ENV CRYSTAL_ENV=production TZ=UTC PORT=4000
COPY --from=builder /app/joobqui /usr/local/bin/joobqui
COPY --from=console --chown=joobqui:joobqui /console/.output/public /app/public/ui
USER joobqui
EXPOSE 4000
HEALTHCHECK --interval=15s --timeout=3s --start-period=15s --retries=3 \
    CMD ["joobqui", "healthcheck"]
ENTRYPOINT ["joobqui"]
CMD ["serve"]
