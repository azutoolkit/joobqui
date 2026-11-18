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
# Never embed private repository credentials in image layers. The joobq-pro token comes from the BuildKit secret
# `github_token` (docker build --secret, compose) or, where a platform only offers build arguments (Render passes
# service environment variables as build args), from GITHUB_TOKEN. The ARG is declared in this stage only: the
# runtime stage never sees it, so it is not in the deployed image. Read it with `printenv`, never as a shell
# variable reference: Render prints the RUN line with build-arg references expanded, which put the token in the log.
ARG GITHUB_TOKEN
COPY shard.yml shard.lock ./
RUN --mount=type=secret,id=github_token --mount=type=secret,id=proxy_ca \
    set -eu; \
    if [ -s /run/secrets/proxy_ca ]; then export SSL_CERT_FILE=/run/secrets/proxy_ca GIT_SSL_CAINFO=/run/secrets/proxy_ca; fi; \
    token=""; source=none; \
    if [ -s /run/secrets/github_token ]; then token="$(cat /run/secrets/github_token)"; source="build secret"; \
    elif token="$(printenv GITHUB_TOKEN || true)" && [ -n "$token" ]; then source="build arg"; fi; \
    echo "joobq-pro credentials: $source"; \
    if [ -z "$token" ]; then echo "No GitHub token for azutoolkit/joobq-pro: pass --secret id=github_token or GITHUB_TOKEN" >&2; exit 1; fi; \
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_VALUE_0="https://github.com/" \
      GIT_CONFIG_KEY_0="url.https://x-access-token:${token}@github.com/.insteadOf"; \
    shards install --frozen
COPY src/ ./src/
COPY config/ ./config/
COPY db/ ./db/
COPY errors/ ./errors/
RUN crystal build src/control.cr --release --static -o /app/joobqui-control-plane && rm -rf /root/.cache/crystal

# Separate test artifact: private fixture routing lives in specs, not production.
FROM builder AS integration-builder
COPY spec/ ./spec/
# Without debug info and with two compiler threads: the default build ran out of memory on a CI runner
# ("cannot allocate memory"). A test artifact; the production binary above is unchanged.
RUN crystal build --no-debug --threads 2 spec/compose_runner.cr -Dcompose_smoke --static -o /app/control-spec
# The pricing parity spec (spec/control_plane/pricing_catalog_spec.cr) reads these at their build-time paths; after the build so its cache is kept.
COPY catalog/ ./catalog/
COPY OPERATIONS.md ./

FROM alpine:3.24.3@sha256:be2656061b536c1883c4034790e21d0a09c5aaaf51968b89368a3c0371ea2c9a AS integration
COPY --from=integration-builder /app/control-spec /usr/local/bin/control-spec
COPY --from=integration-builder /usr/share/zoneinfo /usr/share/zoneinfo
# The OpenAPI drift specs compare against the checked-in documents, found at their build-time paths.
COPY --from=integration-builder /app/src/services/control_plane/openapi.json /app/src/services/control_plane/openapi.json
COPY --from=integration-builder /app/spec/golden/openapi.json /app/spec/golden/openapi.json
COPY --from=integration-builder /app/catalog/pricing.json /app/catalog/pricing.json
COPY --from=integration-builder /app/OPERATIONS.md /app/OPERATIONS.md
ENTRYPOINT ["control-spec"]
CMD []

FROM alpine:3.24.3@sha256:be2656061b536c1883c4034790e21d0a09c5aaaf51968b89368a3c0371ea2c9a AS runtime
# Builder already contains the public CA bundle. No runtime package-manager
# downloads, build tools, credentials or session-specific proxy CA are retained.
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
RUN addgroup -S joobqui && adduser -S -u 10001 -G joobqui -h /app joobqui
WORKDIR /app
ENV CRYSTAL_ENV=production TZ=UTC PORT=4000
COPY --from=builder /app/joobqui-control-plane /usr/local/bin/joobqui-control-plane
RUN ln -s /usr/local/bin/joobqui-control-plane /usr/local/bin/joobqui
COPY --from=console --chown=joobqui:joobqui /console/.output/public /app/public/ui
USER joobqui
EXPOSE 4000
HEALTHCHECK --interval=15s --timeout=3s --start-period=15s --retries=3 \
    CMD ["joobqui-control-plane", "healthcheck"]
ENTRYPOINT ["joobqui-control-plane"]
CMD ["serve"]
