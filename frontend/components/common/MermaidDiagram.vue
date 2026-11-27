<script setup lang="ts">
import { computed, ref } from 'vue'
import { Code2, GitBranch, ZoomIn, ZoomOut } from 'lucide-vue-next'
import { buildMermaidLayout } from '~/utils/mermaidSvg'

const props = defineProps<{
  code: string
}>()

const showSource = ref(false)
const zoom = ref(1)

const uid = Math.random().toString(36).slice(2, 9)
const arrowId = `mermaid-arrow-${uid}`
const arrowDashId = `mermaid-arrow-dash-${uid}`

const layout = computed(() => buildMermaidLayout(props.code))

function diamondPoints(x: number, y: number, w: number, h: number): string {
  const hw = w / 2
  const hh = h / 2
  return `${x},${y - hh} ${x + hw},${y} ${x},${y + hh} ${x - hw},${y}`
}
</script>

<template>
  <div
    data-testid="mermaid-diagram"
    class="overflow-hidden rounded-lg border border-border bg-card"
  >
    <!-- Header Bar -->
    <div class="flex flex-wrap items-center justify-between gap-2 border-b border-border/70 bg-secondary/50 px-4 py-2.5">
      <div class="flex items-center gap-2">
        <GitBranch class="size-4 text-muted-foreground" />
        <span class="text-xs font-semibold text-foreground">
          {{ layout.title }}
        </span>
      </div>
      <div class="flex items-center gap-1.5">
        <template v-if="!showSource">
          <button
            type="button"
            title="Zoom out"
            aria-label="Zoom out diagram"
            class="rounded-md border border-border bg-background/80 p-1 text-muted-foreground transition-colors hover:text-foreground"
            @click="zoom = Math.max(0.65, +(zoom - 0.15).toFixed(2))"
          >
            <ZoomOut class="size-3.5" />
          </button>
          <button
            type="button"
            title="Reset zoom"
            class="rounded-md border border-border bg-background/80 px-2 py-0.5 font-mono text-[10px] text-muted-foreground hover:text-foreground"
            @click="zoom = 1"
          >
            {{ Math.round(zoom * 100) }}%
          </button>
          <button
            type="button"
            title="Zoom in"
            aria-label="Zoom in diagram"
            class="rounded-md border border-border bg-background/80 p-1 text-muted-foreground transition-colors hover:text-foreground"
            @click="zoom = Math.min(1.6, +(zoom + 0.15).toFixed(2))"
          >
            <ZoomIn class="size-3.5" />
          </button>
        </template>

        <button
          type="button"
          class="inline-flex items-center gap-1 rounded-md border border-border bg-background/80 px-2.5 py-1 text-[11px] font-medium text-muted-foreground transition-colors hover:text-foreground"
          @click="showSource = !showSource"
        >
          <Code2 class="size-3" />
          <span>{{ showSource ? 'Render Diagram' : 'Source' }}</span>
        </button>
      </div>
    </div>

    <!-- Rendered SVG Diagram -->
    <div
      v-if="!showSource"
      class="overflow-x-auto bg-background/45 p-4"
    >
      <!-- 1. Flowchart / State Machine SVG -->
      <svg
        v-if="layout.kind === 'flow'"
        :viewBox="`0 0 ${layout.width} ${layout.height}`"
        :style="{
          width: `${Math.round(layout.width * zoom)}px`,
          minWidth: '100%',
          maxWidth: zoom === 1 ? '100%' : 'none',
          height: 'auto',
        }"
        class="mx-auto block select-none"
        role="img"
        :aria-label="layout.title"
      >
        <defs>
          <marker
            :id="arrowId"
            viewBox="0 0 10 10"
            refX="8.5"
            refY="5"
            markerWidth="6.5"
            markerHeight="6.5"
            orient="auto-start-reverse"
          >
            <path d="M 0 1.5 L 10 5 L 0 8.5 z" fill="var(--foreground)" />
          </marker>
          <marker
            :id="arrowDashId"
            viewBox="0 0 10 10"
            refX="8.5"
            refY="5"
            markerWidth="6.5"
            markerHeight="6.5"
            orient="auto-start-reverse"
          >
            <path d="M 0 1.5 L 10 5 L 0 8.5 z" fill="var(--muted-foreground)" />
          </marker>
        </defs>

        <!-- Subgraph Containers -->
        <g v-for="sg in layout.subgraphs" :key="sg.id">
          <rect
            :x="sg.x"
            :y="sg.y"
            :width="sg.width"
            :height="sg.height"
            rx="12"
            fill="var(--secondary)"
            fill-opacity="0.35"
            stroke="var(--ui-border)"
            stroke-width="1.5"
            stroke-dasharray="5 4"
          />
          <text
            :x="sg.x + 14"
            :y="sg.y + 20"
            fill="var(--foreground)"
            font-size="11.5"
            font-weight="600"
          >
            {{ sg.title }}
          </text>
        </g>

        <!-- Edges -->
        <g v-for="edge in layout.edges" :key="edge.id">
          <path
            :d="edge.pathD"
            fill="none"
            :stroke="edge.dashed ? 'var(--muted-foreground)' : 'var(--foreground)'"
            stroke-width="1.75"
            :stroke-dasharray="edge.dashed ? '5 4' : undefined"
            :marker-end="`url(#${edge.dashed ? arrowDashId : arrowId})`"
          />

          <g v-if="edge.labelLines.length > 0">
            <rect
              :x="edge.labelX - edge.labelWidth / 2"
              :y="edge.labelY - edge.labelHeight / 2"
              :width="edge.labelWidth"
              :height="edge.labelHeight"
              rx="6"
              fill="var(--background)"
              stroke="var(--ui-border)"
              stroke-width="1"
            />
            <text
              :x="edge.labelX"
              :y="edge.labelY - ((edge.labelLines.length - 1) * 13) / 2 + 3.5"
              text-anchor="middle"
              fill="var(--muted-foreground)"
              font-size="10.5"
              font-weight="500"
            >
              <tspan
                v-for="(line, lIdx) in edge.labelLines"
                :key="lIdx"
                :x="edge.labelX"
                :dy="lIdx === 0 ? 0 : 13"
              >
                {{ line }}
              </tspan>
            </text>
          </g>
        </g>

        <!-- Nodes -->
        <g v-for="node in layout.nodes" :key="node.id">
          <!-- State Start/End Circle -->
          <template v-if="node.shape === 'state-circle'">
            <circle
              :cx="node.x"
              :cy="node.y"
              r="11"
              fill="var(--foreground)"
              stroke="var(--background)"
              stroke-width="2.5"
            />
          </template>

          <!-- Decision Diamond -->
          <template v-else-if="node.shape === 'diamond'">
            <polygon
              :points="diamondPoints(node.x, node.y, node.width, node.height)"
              fill="var(--card)"
              stroke="var(--foreground)"
              stroke-width="1.75"
            />
          </template>

          <!-- Database Cylinder / Rounded Box -->
          <template v-else>
            <rect
              :x="node.x - node.width / 2"
              :y="node.y - node.height / 2"
              :width="node.width"
              :height="node.height"
              :rx="node.shape === 'cylinder' ? 16 : 9"
              fill="var(--card)"
              :stroke="node.shape === 'cylinder' ? 'var(--active)' : 'var(--ui-border)'"
              stroke-width="1.5"
            />
          </template>

          <!-- Node Label Lines -->
          <text
            v-if="node.shape !== 'state-circle'"
            :x="node.x"
            :y="node.y - ((node.lines.length - 1) * 15) / 2 + 4"
            text-anchor="middle"
            fill="var(--foreground)"
            font-size="11.5"
            font-weight="500"
          >
            <tspan
              v-for="(line, lIdx) in node.lines"
              :key="lIdx"
              :x="node.x"
              :dy="lIdx === 0 ? 0 : 15"
              :font-weight="lIdx === 0 && node.lines.length > 1 ? '600' : '500'"
            >
              {{ line }}
            </tspan>
          </text>
        </g>
      </svg>

      <!-- 2. Sequence Diagram SVG -->
      <svg
        v-else
        :viewBox="`0 0 ${layout.width} ${layout.height}`"
        :style="{
          width: `${Math.round(layout.width * zoom)}px`,
          minWidth: '100%',
          maxWidth: zoom === 1 ? '100%' : 'none',
          height: 'auto',
        }"
        class="mx-auto block select-none"
        role="img"
        :aria-label="layout.title"
      >
        <defs>
          <marker
            :id="arrowId"
            viewBox="0 0 10 10"
            refX="8.5"
            refY="5"
            markerWidth="6.5"
            markerHeight="6.5"
            orient="auto-start-reverse"
          >
            <path d="M 0 1.5 L 10 5 L 0 8.5 z" fill="var(--foreground)" />
          </marker>
          <marker
            :id="arrowDashId"
            viewBox="0 0 10 10"
            refX="8.5"
            refY="5"
            markerWidth="6.5"
            markerHeight="6.5"
            orient="auto-start-reverse"
          >
            <path d="M 0 1.5 L 10 5 L 0 8.5 z" fill="var(--muted-foreground)" />
          </marker>
        </defs>

        <!-- Lifelines & Top/Bottom Participant Boxes -->
        <g v-for="p in layout.participants" :key="p.id">
          <!-- Vertical Lifeline -->
          <line
            :x1="p.x"
            y1="56"
            :x2="p.x"
            :y2="layout.height - 52"
            stroke="var(--ui-border)"
            stroke-width="1.5"
            stroke-dasharray="5 5"
          />

          <!-- Top Box -->
          <rect
            :x="p.x - 92"
            y="14"
            width="184"
            height="38"
            rx="8"
            fill="var(--card)"
            stroke="var(--foreground)"
            stroke-width="1.5"
          />
          <text
            :x="p.x"
            y="37"
            text-anchor="middle"
            fill="var(--foreground)"
            font-size="11.5"
            font-weight="600"
          >
            {{ p.isActor ? `👤 ${p.label}` : p.label }}
          </text>

          <!-- Bottom Box -->
          <rect
            :x="p.x - 92"
            :y="layout.height - 48"
            width="184"
            height="34"
            rx="8"
            fill="var(--secondary)"
            stroke="var(--ui-border)"
            stroke-width="1.2"
          />
          <text
            :x="p.x"
            :y="layout.height - 27"
            text-anchor="middle"
            fill="var(--muted-foreground)"
            font-size="11"
            font-weight="500"
          >
            {{ p.label }}
          </text>
        </g>

        <!-- Sequence Events -->
        <g v-for="(ev, eIdx) in layout.events" :key="eIdx">
          <!-- Note over -->
          <template v-if="ev.type === 'note'">
            <rect
              :x="(layout.participants[ev.fromIdx]?.x ?? 120) - 96"
              :y="ev.y"
              :width="
                ((layout.participants[ev.toIdx]?.x ?? 120) -
                  (layout.participants[ev.fromIdx]?.x ?? 120)) +
                  192
              "
              :height="ev.height - 6"
              rx="8"
              fill="var(--secondary)"
              stroke="var(--foreground)"
              stroke-width="1.2"
            />
            <text
              :x="
                ((layout.participants[ev.fromIdx]?.x ?? 120) +
                  (layout.participants[ev.toIdx]?.x ?? 120)) /
                  2
              "
              :y="ev.y + 18"
              text-anchor="middle"
              fill="var(--foreground)"
              font-size="11"
              font-weight="500"
            >
              <tspan
                v-for="(line, lIdx) in ev.lines"
                :key="lIdx"
                :x="
                  ((layout.participants[ev.fromIdx]?.x ?? 120) +
                    (layout.participants[ev.toIdx]?.x ?? 120)) /
                    2
                "
                :dy="lIdx === 0 ? 0 : 15"
              >
                {{ line }}
              </tspan>
            </text>
          </template>

          <!-- Self Call Message -->
          <template v-else-if="ev.type === 'self'">
            <path
              :d="`M ${layout.participants[ev.fromIdx]?.x ?? 120} ${ev.y + 8} H ${(layout.participants[ev.fromIdx]?.x ?? 120) + 34} V ${ev.y + ev.height - 8} H ${(layout.participants[ev.fromIdx]?.x ?? 120) + 4}`"
              fill="none"
              stroke="var(--foreground)"
              stroke-width="1.6"
              :marker-end="`url(#${arrowId})`"
            />
            <rect
              :x="(layout.participants[ev.fromIdx]?.x ?? 120) + 42"
              :y="ev.y + 2"
              width="250"
              :height="ev.height - 8"
              rx="6"
              fill="var(--card)"
              stroke="var(--ui-border)"
              stroke-width="1"
            />
            <text
              :x="(layout.participants[ev.fromIdx]?.x ?? 120) + 52"
              :y="ev.y + 18"
              fill="var(--foreground)"
              font-size="10.5"
              font-weight="500"
            >
              <tspan
                v-for="(line, lIdx) in ev.lines"
                :key="lIdx"
                :x="(layout.participants[ev.fromIdx]?.x ?? 120) + 52"
                :dy="lIdx === 0 ? 0 : 14"
              >
                {{ lIdx === 0 && ev.stepNumber ? `[${ev.stepNumber}] ${line}` : line }}
              </tspan>
            </text>
          </template>

          <!-- Cross-Participant Message -->
          <template v-else>
            <line
              :x1="layout.participants[ev.fromIdx]?.x ?? 120"
              :y1="ev.y + ev.height - 10"
              :x2="layout.participants[ev.toIdx]?.x ?? 340"
              :y2="ev.y + ev.height - 10"
              :stroke="ev.dashed ? 'var(--muted-foreground)' : 'var(--foreground)'"
              stroke-width="1.75"
              :stroke-dasharray="ev.dashed ? '5 4' : undefined"
              :marker-end="`url(#${ev.dashed ? arrowDashId : arrowId})`"
            />
            <text
              :x="
                ((layout.participants[ev.fromIdx]?.x ?? 120) +
                  (layout.participants[ev.toIdx]?.x ?? 340)) /
                  2
              "
              :y="ev.y + 13"
              text-anchor="middle"
              fill="var(--foreground)"
              font-size="11"
              font-weight="500"
            >
              <tspan
                v-for="(line, lIdx) in ev.lines"
                :key="lIdx"
                :x="
                  ((layout.participants[ev.fromIdx]?.x ?? 120) +
                    (layout.participants[ev.toIdx]?.x ?? 340)) /
                    2
                "
                :dy="lIdx === 0 ? 0 : 14"
              >
                {{ lIdx === 0 && ev.stepNumber ? `${ev.stepNumber}. ${line}` : line }}
              </tspan>
            </text>
          </template>
        </g>
      </svg>
    </div>

    <!-- Raw Mermaid Source View -->
    <pre
      v-else
      class="overflow-x-auto bg-slate-950/90 p-4 font-mono text-xs leading-relaxed text-slate-200"
    ><code>{{ code }}</code></pre>
  </div>
</template>
