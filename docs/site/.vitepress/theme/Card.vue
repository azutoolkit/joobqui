<script setup lang="ts">
// A linked card with an icon (icons.ts), a title and a short text (the slot). Use inside <CardGrid>.
import { computed } from 'vue'
import { withBase } from 'vitepress'
import { icon as svg, page } from './icons'
const props = defineProps<{ title: string; link: string; icon?: string; tag?: string }>()
const href = computed(() => (/^https?:/.test(props.link) ? props.link : withBase(page(props.link))))
</script>

<template>
  <a class="jq-card" :href="href">
    <span class="jq-card-icon" v-html="svg(icon ?? 'book')" />
    <span class="jq-card-body">
      <span class="jq-card-title">{{ title }}<span v-if="tag" class="jq-card-tag">{{ tag }}</span></span>
      <span class="jq-card-text"><slot /></span>
    </span>
  </a>
</template>
