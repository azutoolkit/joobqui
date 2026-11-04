import { hasApi } from '~/services/api/registry'
import type { WorkerNode } from '~/types/worker'

const selectedTeamState = ref('')
const selectedServiceState = ref('')
let initializedFromStorage = false

const WORKFLOW_SERVICE_MAP: Record<string, { team: string; service: string; queue: string }> = {
  SubscriptionRenewalWorkflow: { team: 'payments-fintech', service: 'ai-fraud-billing-service', queue: 'billing-python' },
  TreasuryReconciliationWorkflow: { team: 'payments-fintech', service: 'ledger-settlement-service', queue: 'ledger-rust' },
  MonthlyTaxFilingWorkflow: { team: 'payments-fintech', service: 'invoice-vat-pdf-service', queue: 'invoicing-php' },
  OrderCheckoutWorkflow: { team: 'commerce-checkout', service: 'checkout-orchestrator-service', queue: 'orders-typescript' },
  CustomerOnboardingWorkflow: { team: 'commerce-checkout', service: 'customer-lifecycle-crm', queue: 'crm-ruby' },
  InternationalCustomsWorkflow: { team: 'supply-chain-ops', service: 'logistics-fulfillment-service', queue: 'fulfillment-go' },
  PurchaseOrderReplenishmentWorkflow: { team: 'supply-chain-ops', service: 'erp-inventory-sync-service', queue: 'erp-dotnet' },
  MerchantKycVerificationWorkflow: { team: 'platform-trust', service: 'risk-compliance-kyc-service', queue: 'compliance-java' },
  'Demo::OrderFulfilment': { team: 'platform-trust', service: 'core-workflow-engine', queue: 'wf_activities' },
  'Demo::LedgerClose': { team: 'platform-trust', service: 'core-workflow-engine', queue: 'wf_activities' },
}

export function resolveWorkerService(worker: Pick<WorkerNode, 'service_name' | 'sdk_language' | 'queues'>): string {
  const raw = worker.service_name?.trim()
  if (raw) {
    return raw.includes('/') ? raw.split('/').slice(1).join('/') : raw
  }
  const lang = (worker.sdk_language || 'crystal').toLowerCase()
  if (lang === 'crystal') return 'core-workflow-engine'
  return `${lang}-worker-service`
}

export function resolveWorkerTeam(worker: Pick<WorkerNode, 'team' | 'service_name' | 'sdk_language' | 'queues'>): string {
  const explicit = worker.team?.trim()
  if (explicit) return explicit
  const rawSvc = worker.service_name?.trim() ?? ''
  if (rawSvc.includes('/')) return rawSvc.split('/')[0]!

  const svc = resolveWorkerService(worker).toLowerCase()
  const queues = (worker.queues ?? []).join(' ').toLowerCase()
  if (/fraud|billing|ledger|invoic|payment|tax/.test(svc) || /billing|ledger|invoic/.test(queues)) {
    return 'payments-fintech'
  }
  if (/checkout|order|crm|customer|mailer/.test(svc) || /orders|crm/.test(queues)) {
    return 'commerce-checkout'
  }
  if (/logistic|fulfill|erp|inventory|warehouse|shipping/.test(svc) || /fulfillment|erp/.test(queues)) {
    return 'supply-chain-ops'
  }
  return 'platform-trust'
}

export function useNamespaceFilter() {
  const operationsReady = useState<boolean>('operations:ready', () => false)

  function workerList(): WorkerNode[] {
    void operationsReady.value
    if (!hasApi()) return []
    return useWorkerStore().list
  }

  function ensureWorkersLoaded() {
    if (!import.meta.client || !hasApi()) return
    const ws = useWorkerStore()
    if (ws.list.length === 0 && !ws.loaded) {
      void ws.load().catch(() => {})
    }
  }

  if (import.meta.client && !initializedFromStorage) {
    initializedFromStorage = true
    selectedTeamState.value = localStorage.getItem('joobqui.scope.team') ?? ''
    selectedServiceState.value = localStorage.getItem('joobqui.scope.service') ?? ''
  }

  onMounted(() => {
    ensureWorkersLoaded()
  })

  watch(operationsReady, (ready) => {
    if (ready) ensureWorkersLoaded()
  })

  const allServices = computed(() => {
    const map = new Map<string, { name: string; team: string; language: string; workerCount: number; queues: Set<string> }>()
    for (const w of workerList()) {
      const name = resolveWorkerService(w)
      const team = resolveWorkerTeam(w)
      const lang = (w.sdk_language || 'crystal').toLowerCase()
      let entry = map.get(name)
      if (!entry) {
        entry = { name, team, language: lang, workerCount: 0, queues: new Set<string>() }
        map.set(name, entry)
      }
      entry.workerCount += 1
      for (const q of w.queues ?? []) entry.queues.add(q)
    }
    return [...map.values()]
      .map(s => ({ ...s, queues: [...s.queues].sort() }))
      .sort((a, b) => a.name.localeCompare(b.name))
  })

  const teams = computed(() => {
    const map = new Map<string, { name: string; services: Set<string>; workerCount: number; queues: Set<string> }>()
    for (const w of workerList()) {
      const team = resolveWorkerTeam(w)
      const svc = resolveWorkerService(w)
      let entry = map.get(team)
      if (!entry) {
        entry = { name: team, services: new Set<string>(), workerCount: 0, queues: new Set<string>() }
        map.set(team, entry)
      }
      entry.workerCount += 1
      entry.services.add(svc)
      for (const q of w.queues ?? []) entry.queues.add(q)
    }
    return [...map.values()]
      .map(t => ({ name: t.name, services: [...t.services].sort(), workerCount: t.workerCount, queues: [...t.queues].sort() }))
      .sort((a, b) => a.name.localeCompare(b.name))
  })

  const services = computed(() => {
    if (!selectedTeamState.value) return allServices.value
    return allServices.value.filter(s => s.team === selectedTeamState.value)
  })

  const isFiltered = computed(() => Boolean(selectedTeamState.value || selectedServiceState.value))

  function matchesWorker(w: WorkerNode): boolean {
    if (selectedTeamState.value && resolveWorkerTeam(w) !== selectedTeamState.value) return false
    if (selectedServiceState.value && resolveWorkerService(w) !== selectedServiceState.value) return false
    return true
  }

  const matchingWorkers = computed(() => workerList().filter(matchesWorker))

  const scopedQueues = computed(() => {
    const set = new Set<string>()
    for (const w of matchingWorkers.value) {
      for (const q of w.queues ?? []) set.add(q)
    }
    return set
  })

  const queueOwnership = computed(() => {
    const map: Record<string, { teams: string[]; services: string[]; languages: string[] }> = {}
    for (const w of workerList()) {
      const team = resolveWorkerTeam(w)
      const svc = resolveWorkerService(w)
      const lang = (w.sdk_language || 'crystal').toLowerCase()
      for (const q of w.queues ?? []) {
        const cur = (map[q] ??= { teams: [], services: [], languages: [] })
        if (!cur.teams.includes(team)) cur.teams.push(team)
        if (!cur.services.includes(svc)) cur.services.push(svc)
        if (!cur.languages.includes(lang)) cur.languages.push(lang)
      }
    }
    return map
  })

  function matchesQueue(queueName: string): boolean {
    if (!isFiltered.value) return true
    if (scopedQueues.value.has(queueName)) return true
    // Fallback heuristic if worker list hasn't loaded yet
    const owner = queueOwnership.value[queueName]
    if (owner) {
      if (selectedTeamState.value && !owner.teams.includes(selectedTeamState.value)) return false
      if (selectedServiceState.value && !owner.services.includes(selectedServiceState.value)) return false
      return true
    }
    return false
  }

  function matchesWorkflow(wf: { id?: string; name?: string; attributes?: Record<string, unknown> }): boolean {
    if (!isFiltered.value) return true
    const known = wf.name ? WORKFLOW_SERVICE_MAP[wf.name] : undefined
    if (known) {
      if (selectedTeamState.value && known.team !== selectedTeamState.value) return false
      if (selectedServiceState.value && known.service !== selectedServiceState.value) return false
      return true
    }
    // Check if workflow ID encodes queue suffix (e.g. wf-python-1002-...)
    for (const q of scopedQueues.value) {
      const suffix = q.split('-').at(-1)
      if (suffix && wf.id?.includes(`-${suffix}-`)) return true
    }
    return scopedQueues.value.size > 0
  }

  function setTeam(team: string | null) {
    const normalized = team ?? ''
    selectedTeamState.value = normalized
    if (import.meta.client) localStorage.setItem('joobqui.scope.team', normalized)
    if (normalized && selectedServiceState.value) {
      const svc = allServices.value.find(s => s.name === selectedServiceState.value)
      if (svc && svc.team !== normalized) {
        selectedServiceState.value = ''
        if (import.meta.client) localStorage.setItem('joobqui.scope.service', '')
      }
    }
  }

  function setService(service: string | null) {
    const normalized = service ?? ''
    selectedServiceState.value = normalized
    if (import.meta.client) localStorage.setItem('joobqui.scope.service', normalized)
  }

  function clearFilter() {
    selectedTeamState.value = ''
    selectedServiceState.value = ''
    if (import.meta.client) {
      localStorage.setItem('joobqui.scope.team', '')
      localStorage.setItem('joobqui.scope.service', '')
    }
  }

  return {
    selectedTeam: selectedTeamState,
    selectedService: selectedServiceState,
    isFiltered,
    teams,
    services,
    allServices,
    matchingWorkers,
    scopedQueues,
    queueOwnership,
    matchesWorker,
    matchesQueue,
    matchesWorkflow,
    setTeam,
    setService,
    clearFilter,
  }
}
