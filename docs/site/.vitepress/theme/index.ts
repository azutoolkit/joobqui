import DefaultTheme from 'vitepress/theme-without-fonts'
import type { Theme } from 'vitepress'
import { inBrowser } from 'vitepress'
import '@fontsource-variable/inter'
import '@fontsource-variable/jetbrains-mono'
import ProNote from './ProNote.vue'
import Mermaid from './Mermaid.vue'
import Screenshot from './Screenshot.vue'
import Card from './Card.vue'
import CardGrid from './CardGrid.vue'
import AudienceTracks from './AudienceTracks.vue'
import './style.css'

// One language choice for every tabbed sample on every page: picking a tab picks the same language in all the code
// groups, and the choice is remembered (localStorage key joobq-docs-language). Pages without that language keep theirs.
const KEY = 'joobq-docs-language'

function choose(label: string): void {
  document.querySelectorAll<HTMLElement>('.vp-code-group').forEach((group) => {
    group.querySelectorAll<HTMLLabelElement>('.tabs label').forEach((tab) => {
      if (tab.textContent?.trim() !== label) return
      const input = document.getElementById(tab.htmlFor) as HTMLInputElement | null
      if (input && !input.checked) input.click()
    })
  })
}

function remembered(): string | null {
  try {
    return localStorage.getItem(KEY)
  } catch {
    return null
  }
}

export default {
  extends: DefaultTheme,
  enhanceApp({ app, router }) {
    app.component('ProNote', ProNote)
    app.component('Mermaid', Mermaid)
    app.component('Screenshot', Screenshot)
    app.component('Card', Card)
    app.component('CardGrid', CardGrid)
    app.component('AudienceTracks', AudienceTracks)
    if (!inBrowser) return
    document.addEventListener('click', (event) => {
      const tab = (event.target as HTMLElement).closest('.vp-code-group .tabs label') as HTMLLabelElement | null
      if (!tab || !event.isTrusted) return
      const label = tab.textContent?.trim()
      if (!label) return
      try {
        localStorage.setItem(KEY, label)
      } catch {
        /* private window: the choice holds for this page only */
      }
      setTimeout(() => choose(label), 0)
    })
    const apply = () => setTimeout(() => {
      const label = remembered()
      if (label) choose(label)
    }, 0)
    router.onAfterRouteChanged = apply
    window.addEventListener('load', apply)
  },
} satisfies Theme
