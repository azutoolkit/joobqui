<script setup lang="ts">
import { useHead } from '#imports'

useHead({ title: 'License & Deployment Guide · JoobQUI' })
</script>

<template>
  <section class="space-y-6">
    <div>
      <p class="text-[10px] uppercase tracking-wider text-primary">Self-Hosted Deployment Guide</p>
      <h1 class="mt-2 text-2xl font-semibold">Deploying & renewing JoobQUI Self-Hosted</h1>
      <p class="console-muted mt-1 text-xs">How to embed your Smart License Key (`jq_lic_...`) into custom Docker images, override it via environment variables, and manage local users.</p>
    </div>

    <div class="grid gap-4 md:grid-cols-2">
      <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
        <h2 class="text-sm font-semibold">1. Bake license into a custom Docker image</h2>
        <p class="console-muted text-xs">Embed your Smart License Key into `/app/config/license.key` at build time using `--build-arg JOOBQUI_LICENSE` or BuildKit `--secret id=joobqui_license`:</p>
        <pre class="overflow-x-auto rounded-lg bg-base-200 p-3 font-mono text-[11px]">docker build -f Dockerfile.selfhosted \
  --build-arg JOOBQUI_LICENSE="jq_lic_..." \
  -t my-org/joobqui-selfhosted:latest .</pre>
      </div>

      <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
        <h2 class="text-sm font-semibold">2. Pain-free renewals & overrides</h2>
        <p class="console-muted text-xs">Your self-hosted instance automatically renews its license via periodic heartbeats (`POST /v1/licensing/heartbeat`) and stores the renewed token in Redis (`joobqui:license:active_token:&lt;id&gt;`). For air-gapped or manual overrides, set `JOOBQUI_LICENSE` or `JOOBQUI_LICENSE_FILE` without rebuilding your image:</p>
        <pre class="overflow-x-auto rounded-lg bg-base-200 p-3 font-mono text-[11px]">JOOBQUI_LICENSE="jq_lic_..." ./bin/joobqui-selfhosted
./bin/joobqui-selfhosted license:status
./bin/joobqui-selfhosted license:refresh</pre>
      </div>
    </div>

    <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
      <h2 class="text-sm font-semibold">3. Managing local self-hosted users & workers</h2>
      <p class="console-muted text-xs">Self-hosted deployments manage their own accounts (`viewer`, `operator`, `admin`), API tokens, TOTP 2FA, and OIDC SSO locally using the single `joobqui-selfhosted` binary:</p>
      <pre class="overflow-x-auto rounded-lg bg-base-200 p-3 font-mono text-[11px]">./bin/joobqui-selfhosted migrate
./bin/joobqui-selfhosted accounts:create admin@company.com admin --role admin
./bin/joobqui-selfhosted --worker</pre>
    </div>
  </section>
</template>
