<script setup lang="ts">
// A ```mermaid fence (see config.mts, markdown.config) becomes <Mermaid code="..."/>. Mermaid is loaded in the browser
// only, rendered with the site's brand colours and fonts, and rendered again when the reader switches light/dark.
// On a narrow screen a wide diagram is not shrunk to fit (its labels would be a few pixels high): it keeps most of its
// size and scrolls sideways in its frame, which then says so (style.css, "Diagrams").
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useData } from 'vitepress'

const props = defineProps<{ code: string }>()
const { isDark } = useData()
const svg = ref('')
const failed = ref('')
const figure = ref<HTMLElement | null>(null)
// The width the diagram was drawn at, where its labels are 15px, and whether the frame has to scroll to show it.
const natural = ref(0)
const scrolls = ref(false)
const source = decodeURIComponent(props.code)
const id = `mermaid-${Math.random().toString(36).slice(2, 10)}`
let renders = 0

const font = "'Inter Variable', 'Inter', ui-sans-serif, system-ui, sans-serif"
const light = {
  background: '#ffffff',
  primaryColor: '#e6f4f8',
  primaryBorderColor: '#0e7490',
  primaryTextColor: '#0b2530',
  secondaryColor: '#fdf1dc',
  secondaryBorderColor: '#b26b00',
  secondaryTextColor: '#3d2a00',
  tertiaryColor: '#f3f6f8',
  tertiaryBorderColor: '#9fb2bf',
  tertiaryTextColor: '#0b2530',
  lineColor: '#4f6b7a',
  textColor: '#0b2530',
  clusterBkg: '#f6fafb',
  clusterBorder: '#b8cbd3',
  noteBkgColor: '#fff8e6',
  noteBorderColor: '#d9a43a',
  noteTextColor: '#3d2a00',
  actorBkg: '#e6f4f8',
  actorBorder: '#0e7490',
  actorTextColor: '#0b2530',
  signalColor: '#2c4652',
  signalTextColor: '#0b2530',
  labelBoxBkgColor: '#e6f4f8',
  labelBoxBorderColor: '#0e7490',
  activationBkgColor: '#cde9f0',
  activationBorderColor: '#0e7490',
  edgeLabelBackground: '#ffffff',
  attributeBackgroundColorOdd: '#ffffff',
  attributeBackgroundColorEven: '#f1f7f8',
  rowOdd: '#ffffff',
  rowEven: '#f1f7f8',
}
const dark = {
  background: '#1b1b1f',
  primaryColor: '#0b2f3a',
  primaryBorderColor: '#22d3ee',
  primaryTextColor: '#e4f2f3',
  secondaryColor: '#3a2c12',
  secondaryBorderColor: '#e0a840',
  secondaryTextColor: '#fbe9c6',
  tertiaryColor: '#22262c',
  tertiaryBorderColor: '#4b5a66',
  tertiaryTextColor: '#e4f2f3',
  lineColor: '#8fb1bd',
  textColor: '#e4f2f3',
  clusterBkg: '#1f2429',
  clusterBorder: '#3d4d57',
  noteBkgColor: '#33290f',
  noteBorderColor: '#a17a25',
  noteTextColor: '#fbe9c6',
  actorBkg: '#0b2f3a',
  actorBorder: '#22d3ee',
  actorTextColor: '#e4f2f3',
  signalColor: '#b9d3dc',
  signalTextColor: '#e4f2f3',
  labelBoxBkgColor: '#0b2f3a',
  labelBoxBorderColor: '#22d3ee',
  activationBkgColor: '#0f4352',
  activationBorderColor: '#22d3ee',
  edgeLabelBackground: '#1b1b1f',
  attributeBackgroundColorOdd: '#1b1f24',
  attributeBackgroundColorEven: '#222a30',
  rowOdd: '#1b1f24',
  rowEven: '#222a30',
}

async function render(): Promise<void> {
  try {
    // Labels are measured when drawn: wait for the site's fonts, or the boxes are sized for a fallback face and clip.
    await Promise.all([document.fonts.load("15px 'Inter Variable'"), document.fonts.ready]).catch(() => undefined)
    const { default: mermaid } = await import('mermaid')
    mermaid.initialize({
      startOnLoad: false,
      securityLevel: 'strict',
      theme: 'base',
      fontFamily: font,
      themeVariables: { ...(isDark.value ? dark : light), fontFamily: font, fontSize: '15px' },
      flowchart: { curve: 'basis', padding: 14, htmlLabels: true },
      sequence: { mirrorActors: false, actorMargin: 60, boxMargin: 8, noteMargin: 10, messageMargin: 34 },
    })
    const out = await mermaid.render(`${id}-${renders++}`, source)
    svg.value = out.svg
    natural.value = Number(/viewBox="[-\d.]+ [-\d.]+ ([\d.]+) /.exec(out.svg)?.[1] ?? 0)
    failed.value = ''
    await nextTick()
    measure()
  } catch (error) {
    failed.value = String((error as Error)?.message ?? error)
  }
}

function measure(): void {
  const el = figure.value
  scrolls.value = !!el && el.scrollWidth > el.clientWidth + 1
}

onMounted(() => {
  render()
  window.addEventListener('resize', measure, { passive: true })
})
onBeforeUnmount(() => window.removeEventListener('resize', measure))
watch(isDark, render)
</script>

<template>
  <figure ref="figure" class="mermaid-figure" :aria-busy="!svg && !failed" :tabindex="scrolls ? 0 : undefined">
    <div
      v-if="svg"
      class="mermaid-svg"
      role="img"
      :style="natural ? { '--mermaid-natural': `${natural}px` } : undefined"
      v-html="svg"
    />
    <div v-else-if="failed" class="mermaid-failed">
      <p>The diagram could not be drawn: {{ failed }}</p>
      <pre><code>{{ source }}</code></pre>
    </div>
    <div v-else class="mermaid-loading">Drawing the diagram…</div>
    <p v-if="scrolls" class="mermaid-scrolls" aria-hidden="true">Scroll sideways for the whole diagram →</p>
  </figure>
</template>
