<script setup lang="ts">
import type { HistoryEvent, StepView } from '~/types/workflow'

defineProps<{ open: boolean; step: StepView | null; events: HistoryEvent[]; canRetry: boolean; busy?: boolean; activeSeq: number | null }>()
const emit = defineEmits<{ 'update:open': [value: boolean]; retry: []; select: [seq: number] }>()
</script>

<template>
  <Sheet :open="open" @update:open="(v: boolean) => emit('update:open', v)">
    <SheetContent class="overflow-hidden p-0">
      <SheetHeader class="border-b p-4 pr-12">
        <SheetTitle class="font-mono">{{ step?.id }}</SheetTitle>
        <SheetDescription>Step details and its events. Click an event to see the workflow as of that moment.</SheetDescription>
      </SheetHeader>
      <ScrollArea class="flex-1 px-4 pb-6">
        <div v-if="step" class="space-y-6 pt-4">
          <StepPanel :step="step" :can-retry="canRetry" :busy="busy" @retry="emit('retry')" />
          <section aria-label="Step events">
            <h3 class="mb-2 text-sm font-semibold">Events</h3>
            <HistoryTimeline :events="events" :active-seq="activeSeq" :step-filter="step.id" @select="(seq: number) => emit('select', seq)" />
          </section>
        </div>
      </ScrollArea>
    </SheetContent>
  </Sheet>
</template>
