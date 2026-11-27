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
// Monochrome boxes on the page's surface, like the website's schematic; amber is kept for notes and for the second kind
// of node a diagram distinguishes. The values are the site's tokens (website/src/styles/global.css, style.css here).
const light = {
  background: '#ffffff',
  primaryColor: '#ffffff',
  primaryBorderColor: '#71717a',
  primaryTextColor: '#09090b',
  secondaryColor: '#fdf1dc',
  secondaryBorderColor: '#854d0e',
  secondaryTextColor: '#3d2a00',
  tertiaryColor: '#f4f4f5',
  tertiaryBorderColor: '#a1a1aa',
  tertiaryTextColor: '#09090b',
  lineColor: '#52525b',
  textColor: '#09090b',
  clusterBkg: '#fafafa',
  clusterBorder: '#d4d4d8',
  noteBkgColor: '#fff8e6',
  noteBorderColor: '#d9a43a',
  noteTextColor: '#3d2a00',
  actorBkg: '#ffffff',
  actorBorder: '#71717a',
  actorTextColor: '#09090b',
  signalColor: '#3f3f46',
  signalTextColor: '#09090b',
  labelBoxBkgColor: '#f4f4f5',
  labelBoxBorderColor: '#71717a',
  activationBkgColor: '#e4e4e7',
  activationBorderColor: '#71717a',
  edgeLabelBackground: '#ffffff',
  attributeBackgroundColorOdd: '#ffffff',
  attributeBackgroundColorEven: '#fafafa',
  rowOdd: '#ffffff',
  rowEven: '#fafafa',
}
const dark = {
  background: '#0b0c0e',
  primaryColor: '#121417',
  primaryBorderColor: '#8e95a2',
  primaryTextColor: '#f4f4f5',
  secondaryColor: '#3a2c12',
  secondaryBorderColor: '#f59e0b',
  secondaryTextColor: '#fbe9c6',
  tertiaryColor: '#171a1e',
  tertiaryBorderColor: '#3f444c',
  tertiaryTextColor: '#f4f4f5',
  lineColor: '#8e95a2',
  textColor: '#f4f4f5',
  clusterBkg: '#0b0c0e',
  clusterBorder: '#3f444c',
  noteBkgColor: '#33290f',
  noteBorderColor: '#a17a25',
  noteTextColor: '#fbe9c6',
  actorBkg: '#121417',
  actorBorder: '#8e95a2',
  actorTextColor: '#f4f4f5',
  signalColor: '#8e95a2',
  signalTextColor: '#f4f4f5',
  labelBoxBkgColor: '#171a1e',
  labelBoxBorderColor: '#8e95a2',
  activationBkgColor: '#22252a',
  activationBorderColor: '#8e95a2',
  edgeLabelBackground: '#0b0c0e',
  attributeBackgroundColorOdd: '#121417',
  attributeBackgroundColorEven: '#171a1e',
  rowOdd: '#121417',
  rowEven: '#171a1e',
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
