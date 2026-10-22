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
RUN shards install
RUN shards build --release --static --verbose

FROM alpine:latest
RUN apk --no-cache add ca-certificates
# Install tzdata
RUN apk update
RUN apk add --no-cache tzdata
# Set the timezone (optional, replace with your desired timezone)
ENV TZ=America/New_York
WORKDIR /root/
COPY --from=builder /opt/app/bin .
COPY --from=builder /opt/app/public ./public
COPY --from=console /console/.output/public ./public/ui
CMD ["./joobqui"]
