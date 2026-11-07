<script setup lang="ts">
// A ```mermaid fence (see config.mts, markdown.config) becomes <Mermaid code="..."/>. Mermaid is loaded in the browser
// only, rendered with the site's brand colours and fonts, and rendered again when the reader switches light/dark.
import { onMounted, ref, watch } from 'vue'
import { useData } from 'vitepress'

const props = defineProps<{ code: string }>()
const { isDark } = useData()
const svg = ref('')
const failed = ref('')
const source = decodeURIComponent(props.code)
const id = `mermaid-${Math.random().toString(36).slice(2, 10)}`
let renders = 0

const font = "'Inter Variable', 'Inter', ui-sans-serif, system-ui, sans-serif"
const light = {
  background: '#ffffff',
  primaryColor: '#e3f3f3',
  primaryBorderColor: '#006d6d',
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
  actorBkg: '#e3f3f3',
  actorBorder: '#006d6d',
  actorTextColor: '#0b2530',
  signalColor: '#2c4652',
  signalTextColor: '#0b2530',
  labelBoxBkgColor: '#e3f3f3',
  labelBoxBorderColor: '#006d6d',
  activationBkgColor: '#c9eceb',
  activationBorderColor: '#006d6d',
  edgeLabelBackground: '#ffffff',
  attributeBackgroundColorOdd: '#ffffff',
  attributeBackgroundColorEven: '#f1f7f8',
  rowOdd: '#ffffff',
  rowEven: '#f1f7f8',
}
const dark = {
  background: '#1b1b1f',
  primaryColor: '#0f3236',
  primaryBorderColor: '#19cec6',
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
  actorBkg: '#0f3236',
  actorBorder: '#19cec6',
  actorTextColor: '#e4f2f3',
  signalColor: '#b9d3dc',
  signalTextColor: '#e4f2f3',
  labelBoxBkgColor: '#0f3236',
  labelBoxBorderColor: '#19cec6',
  activationBkgColor: '#16494d',
  activationBorderColor: '#19cec6',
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
    failed.value = ''
  } catch (error) {
    failed.value = String((error as Error)?.message ?? error)
  }
}

onMounted(render)
watch(isDark, render)
</script>

<template>
  <figure class="mermaid-figure" :aria-busy="!svg && !failed">
    <div v-if="svg" class="mermaid-svg" role="img" v-html="svg" />
    <div v-else-if="failed" class="mermaid-failed">
      <p>The diagram could not be drawn: {{ failed }}</p>
      <pre><code>{{ source }}</code></pre>
    </div>
    <div v-else class="mermaid-loading">Drawing the diagram…</div>
  </figure>
</template>
