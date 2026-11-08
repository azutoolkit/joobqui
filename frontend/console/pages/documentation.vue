<script setup lang="ts">
import { useHead } from '#imports'

useHead({ title: 'License & Deployment Guide · JoobQUI' })
</script>

<template>
  <section class="space-y-6">
    <div>
      <p class="text-[10px] uppercase tracking-wider text-primary">Self-Hosted Deployment Guide</p>
      <h1 class="mt-2 text-2xl font-semibold">Running JoobQUI Self-Hosted</h1>
      <p class="console-muted mt-1 text-xs">Start the image, open it, sign in with JoobQ. There is no licence key to copy or configure.</p>
    </div>

    <div class="grid gap-4 md:grid-cols-2">
      <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
        <h2 class="text-sm font-semibold">1. Start the server with a data volume</h2>
        <p class="console-muted text-xs">The server keeps its settings, encrypted, on the volume at /data. Its log prints a one-time setup code.</p>
        <pre class="overflow-x-auto rounded-lg bg-base-200 p-3 font-mono text-[11px]">docker run -d --name joobqui -p 4000:4000 \
  -v joobqui-data:/data \
  ghcr.io/azutoolkit/joobqui-selfhosted:latest
docker logs joobqui</pre>
      </div>

      <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
        <h2 class="text-sm font-semibold">2. Open it and sign in with JoobQ</h2>
        <p class="console-muted text-xs">Open the server at its https address, enter the setup code, then choose Sign in with JoobQ as an admin of this organization. The server registers itself here, fetches its licence and checks in every 15 minutes; renewals and Pro keys follow automatically. Then give it your Redis and PostgreSQL.</p>
      </div>
    </div>

    <div class="rounded-xl border border-base-300 bg-base-100 p-5 space-y-3">
      <h2 class="text-sm font-semibold">3. People and workers</h2>
      <p class="console-muted text-xs">Members of this organization sign in to the server with their JoobQ account and keep their role; the server can also have local accounts (viewer, operator, admin) with two-factor authentication and single sign-on. Queue workers run from the same image with <code>--worker</code>.</p>
    </div>
  </section>
</template>
