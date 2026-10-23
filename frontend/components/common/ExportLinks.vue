<script setup lang="ts">
import { Download } from 'lucide-vue-next'
import type { ExportKind } from '~/types/job'
import { exportUrl } from '~/utils/export-url'

/** Download links for an export. The server builds the file (bounded size); the browser sends its session cookie. Not offered in mock mode. */
const props = defineProps<{ kind: ExportKind; queue?: string | null }>()
const ui = useUiStore()
const base = String(useRuntimeConfig().public.apiBase ?? '')
const links = computed(() => (['csv', 'json'] as const).map((format) => ({ format, href: exportUrl(base, props.kind, format, { queue: props.queue }) })))
</script>

<template>
  <div v-if="ui.mode === 'live'" class="flex items-center gap-1" role="group" aria-label="Export">
    <Button v-for="l in links" :key="l.format" variant="outline" size="sm" as-child>
      <a :href="l.href" download><Download /> {{ l.format.toUpperCase() }}</a>
    </Button>
  </div>
</template>
