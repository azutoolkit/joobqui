<script setup lang="ts">
// The three "start here" tracks of the home page. Each links to its audience page and to the pages it starts with.
import { withBase } from 'vitepress'
import { icon, page } from './icons'

const tracks = [
  {
    icon: 'code',
    who: 'Developers',
    lead: 'Write jobs and workflows in the language you already use.',
    start: '/start/developers',
    links: [
      ['Quickstart', '/quickstart'],
      ['Install an SDK and connect', '/develop/'],
      ['Jobs, retries and schedules', '/develop/jobs'],
      ['Durable workflows', '/develop/workflows/'],
    ],
  },
  {
    icon: 'server',
    who: 'Infra and platform teams',
    lead: 'Run it on your own PostgreSQL and Redis, and keep it healthy.',
    start: '/start/platform',
    links: [
      ['Self-hosted server', '/operate/'],
      ['Configuration', '/reference/configuration'],
      ['Scale the server', '/operate/scale/'],
      ['Workers', '/workers/'],
      ['Monitoring and upgrades', '/operate/monitoring'],
    ],
  },
  {
    icon: 'briefcase',
    who: 'Tech directors and managers',
    lead: 'What JoobQ is, what it takes to run, and who controls what.',
    start: '/start/leaders',
    links: [
      ['Understanding JoobQ', '/evaluate/'],
      ['Architecture at a glance', '/evaluate/architecture'],
      ['Feature matrix', '/reference/feature-matrix'],
      ['Security model', '/evaluate/security'],
    ],
  },
]
</script>

<template>
  <section class="jq-tracks" aria-label="Start here">
    <div v-for="t in tracks" :key="t.who" class="jq-track">
      <div class="jq-track-head">
        <span class="jq-track-icon" v-html="icon(t.icon, 24)" />
        <div>
          <p class="jq-track-eyebrow">Start here</p>
          <h2 class="jq-track-title">{{ t.who }}</h2>
        </div>
      </div>
      <p class="jq-track-lead">{{ t.lead }}</p>
      <ul class="jq-track-links">
        <li v-for="[label, link] in t.links" :key="link">
          <a :href="withBase(page(link))">{{ label }}</a>
        </li>
      </ul>
      <a class="jq-track-cta" :href="withBase(page(t.start))">Read the guide &rarr;</a>
    </div>
  </section>
</template>
