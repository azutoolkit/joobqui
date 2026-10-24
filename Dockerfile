# syntax=docker/dockerfile:1
# The console (Nuxt) is generated as static files and served by joobqui under /ui/.
FROM node:22-alpine AS console
WORKDIR /console
RUN corepack enable
COPY frontend/package.json frontend/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY frontend/ ./
RUN NUXT_APP_BASE_URL=/ui/ NUXT_PUBLIC_MOCK_MODE=false pnpm exec nuxt generate

FROM crystallang/crystal:1.22.0-alpine AS builder
WORKDIR /opt/app
COPY . /opt/app
RUN apk update
RUN apk add --no-cache openssh-client git
# azutoolkit/joobq-pro is private: pass a token that can read it as a build secret, which is never stored in
# the image (`docker build --secret id=github_token,env=GITHUB_TOKEN .`, `fly deploy --build-secret github_token=...`).
RUN --mount=type=secret,id=github_token \
    set -e; \
    if [ -s /run/secrets/github_token ]; then \
      export GIT_CONFIG_COUNT=1 GIT_CONFIG_VALUE_0="https://github.com/" \
        GIT_CONFIG_KEY_0="url.https://x-access-token:$(cat /run/secrets/github_token)@github.com/.insteadOf"; \
    fi; \
    shards install --ignore-crystal-version
# Only the server: the demo worker is not part of the image.
RUN shards build joobqui --release --static --ignore-crystal-version --verbose

FROM alpine:latest
RUN apk --no-cache add ca-certificates tzdata
# Set the timezone (optional, replace with your desired timezone)
ENV TZ=America/New_York
# The image runs in production mode: JoobQ's YAML settings, the session secret rules and the start-up checks apply.
# Set CRYSTAL_ENV=development when you really want the defaults.
ENV CRYSTAL_ENV=production
# Not as root: the process only reads its own files and talks to Redis and Postgres.
RUN addgroup -S joobqui && adduser -S -G joobqui -h /app joobqui
WORKDIR /app
COPY --from=builder --chown=joobqui:joobqui /opt/app/bin .
COPY --from=builder --chown=joobqui:joobqui /opt/app/public ./public
# JoobQ's queue settings, read relative to the working directory when CRYSTAL_ENV=production
COPY --from=builder --chown=joobqui:joobqui /opt/app/config ./config
COPY --from=console --chown=joobqui:joobqui /console/.output/public ./public/ui
USER joobqui
# Azu's default port; set PORT to change it. A worker (`./joobqui --worker`) serves no HTTP, so the image declares no
# HEALTHCHECK: use the platform's check (Fly checks /joobq/health/check) for the web process.
EXPOSE 4000
CMD ["./joobqui"]
