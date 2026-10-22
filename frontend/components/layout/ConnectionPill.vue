<script setup lang="ts">
const { status, label } = useRealtimeStream()
const tone = computed(() => ({ open: 'bg-success', connecting: 'bg-warning', reconnecting: 'bg-warning', closed: 'bg-danger' })[status.value])
</script>

<template>
  <div class="inline-flex items-center gap-2 rounded-full border px-2 py-1 text-xs font-medium sm:px-2.5" role="status">
    <span class="relative flex size-2">
      <span v-if="status === 'open'" class="absolute inline-flex size-full animate-ping rounded-full opacity-60 motion-reduce:animate-none" :class="tone" />
      <span class="relative inline-flex size-2 rounded-full" :class="tone" />
    </span>
    <span class="sr-only sm:not-sr-only"><span class="sr-only">Realtime connection: </span>{{ label }}</span>
  </div>
</template>
