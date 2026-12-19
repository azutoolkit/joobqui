<script setup lang="ts">
// The badge and note every page of a JoobQ Pro feature carries: what the feature is part of, and that it needs no key.
import { withBase } from 'vitepress'
defineProps<{ feature?: string }>()
</script>

<template>
  <div class="pro-note">
    <span class="pro-badge">Pro</span>
    <span>
      <strong>{{ feature ?? 'This feature' }}: a JoobQ Pro feature.</strong>
      JoobQ Pro is part of the open-source <code>joobq</code> shard from JoobQ 0.9.0 and needs no key. A JoobQUI server
      before 0.9.0 needs a JoobQ Pro key for it.
      <a :href="withBase('/licensing/pro-keys.html#servers-before-0-9-0')">Servers before 0.9.0</a> ·
      <a :href="withBase('/evaluate/licensing.html')">Core and Pro</a> ·
      <a :href="withBase('/reference/pro-index.html')">Pro features index</a>
    </span>
  </div>
</template>
