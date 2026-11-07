<script setup lang="ts">
// The badge and note every Pro page carries: what the feature needs and what happens without it.
import { withBase } from 'vitepress'
defineProps<{ feature?: string }>()
</script>

<template>
  <div class="pro-note">
    <span class="pro-badge">Pro</span>
    <span>
      <strong>{{ feature ?? 'This feature' }} needs a JoobQ Pro key.</strong>
      Without one every Core feature keeps working: the Pro routes of the SDK gateway answer
      <code>402 pro_required</code> and the console's Pro routes are not served.
      <a href="https://app.joobq.io">Get a licence</a> ·
      <a :href="withBase('/evaluate/licensing.html')">Core and Pro</a> ·
      <a :href="withBase('/reference/pro-index.html')">Pro features index</a>
    </span>
  </div>
</template>
