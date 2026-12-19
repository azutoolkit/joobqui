<script setup lang="ts">
// The badge and note every page of a JoobQ Pro feature carries: what the feature is part of, and that every server has it.
import { withBase } from 'vitepress'
defineProps<{ feature?: string }>()
</script>

<template>
  <div class="pro-note">
    <span class="pro-badge">Pro</span>
    <span>
      <strong>{{ feature ?? 'This feature' }}: a JoobQ Pro feature.</strong>
      JoobQ Pro ships in the open-source <code>joobq</code> shard and is on in every JoobQUI server. It needs no key.
      <a :href="withBase('/evaluate/index.html#core-and-pro')">Core and Pro</a> ·
      <a :href="withBase('/reference/pro-index.html')">Pro features index</a>
    </span>
  </div>
</template>
