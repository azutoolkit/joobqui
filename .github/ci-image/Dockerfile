# The image joobqui's CI jobs run in: the Crystal compiler plus every system package the jobs used to install with
# apt at the start of a run, and the system libraries Playwright's Chromium needs. A run then downloads no system
# packages, so an outage of Ubuntu's mirrors (11 Nov 2026: GitHub's runners could not resolve them for hours) no
# longer fails the specs, the control-plane checks, the console's browser tests and the real-stack run.
#
# Built and pushed by .github/workflows/ci-image.yml as ghcr.io/azutoolkit/joobqui-ci:<TAG>. After changing this file
# (or moving to a Playwright version that needs other libraries), raise the number in TAG and the tag in ci.yml.
FROM crystallang/crystal:1.22.2
LABEL org.opencontainers.image.source=https://github.com/azutoolkit/joobqui
LABEL org.opencontainers.image.description="joobqui CI: Crystal 1.22.2, system libraries, Node 22, Chromium's libraries"
ARG NODE_VERSION=22.22.0
ARG PLAYWRIGHT_VERSION=1.64.1
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libxml2-dev libevent-dev libgmp-dev libssl-dev libyaml-dev libpcre2-dev libreadline-dev \
      postgresql-client redis-server redis-tools openssl python3 python3-venv \
      curl ca-certificates git xz-utils \
 && curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" \
      | tar -xJ -C /usr/local --strip-components=1 \
 && npx --yes "playwright@${PLAYWRIGHT_VERSION}" install-deps chromium \
 && rm -rf /var/lib/apt/lists/* /root/.npm
