<script setup lang="ts">
// A console screenshot with its caption. `name` is a file pair in public/screenshots/: <name>-light.webp and
// <name>-dark.webp (docs/scripts/screenshots.mjs takes them); the one matching the reader's theme is shown.
import { withBase } from 'vitepress'
const props = defineProps<{ name: string; alt: string; caption?: string }>()
const light = withBase(`/screenshots/${props.name}-light.webp`)
const dark = withBase(`/screenshots/${props.name}-dark.webp`)
</script>

<template>
  <figure class="jq-shot">
    <a class="jq-shot-frame" :href="light" target="_blank" rel="noopener">
      <img class="jq-shot-light" :src="light" :alt="alt" width="1440" height="900" loading="lazy" decoding="async" />
      <img class="jq-shot-dark" :src="dark" :alt="alt" width="1440" height="900" loading="lazy" decoding="async" />
    </a>
    <figcaption v-if="caption">{{ caption }}</figcaption>
  </figure>
</template>
