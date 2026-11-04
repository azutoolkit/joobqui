import { hasApi } from '~/services/api/registry'
import type { WorkerNode } from '~/types/worker'

const selectedTeamState = ref('')
const selectedServiceState = ref('')
const selectedWorkerState = ref('')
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
  'order-fulfilment': { team: 'platform-trust', service: 'core-workflow-engine', queue: 'wf_activities' },
  'ledger-close': { team: 'platform-trust', service: 'core-workflow-engine', queue: 'wf_activities' },
  'smoke-test': { team: 'platform-trust', service: 'core-workflow-engine', queue: 'wf_activities' },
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
    selectedWorkerState.value = localStorage.getItem('joobqui.scope.worker') ?? ''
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

  const workers = computed(() => {
    return workerList()
      .filter((w) => {
        if (selectedTeamState.value && resolveWorkerTeam(w) !== selectedTeamState.value) return false
        if (selectedServiceState.value && resolveWorkerService(w) !== selectedServiceState.value) return false
        return true
      })
      .map((w) => ({
        id: w.id,
        host: w.host,
        team: resolveWorkerTeam(w),
        service: resolveWorkerService(w),
        language: (w.sdk_language || 'crystal').toLowerCase(),
        queues: w.queues ?? [],
        status: w.status,
      }))
      .sort((a, b) => a.id.localeCompare(b.id))
  })

  const isFiltered = computed(() => Boolean(selectedTeamState.value || selectedServiceState.value || selectedWorkerState.value))

  function matchesWorker(w: WorkerNode): boolean {
    if (selectedTeamState.value && resolveWorkerTeam(w) !== selectedTeamState.value) return false
    if (selectedServiceState.value && resolveWorkerService(w) !== selectedServiceState.value) return false
    if (selectedWorkerState.value && w.id !== selectedWorkerState.value) return false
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
    const map: Record<string, { teams: string[]; services: string[]; languages: string[]; workers: string[] }> = {}
    for (const w of workerList()) {
      const team = resolveWorkerTeam(w)
      const svc = resolveWorkerService(w)
      const lang = (w.sdk_language || 'crystal').toLowerCase()
      for (const q of w.queues ?? []) {
        const cur = (map[q] ??= { teams: [], services: [], languages: [], workers: [] })
        if (!cur.teams.includes(team)) cur.teams.push(team)
        if (!cur.services.includes(svc)) cur.services.push(svc)
        if (!cur.languages.includes(lang)) cur.languages.push(lang)
        if (!cur.workers.includes(w.id)) cur.workers.push(w.id)
      }
    }
    return map
  })

  function matchesQueue(queueName: string): boolean {
    if (!isFiltered.value) return true
    if (scopedQueues.value.has(queueName)) return true
    const owner = queueOwnership.value[queueName]
    if (owner) {
      if (selectedTeamState.value && !owner.teams.includes(selectedTeamState.value)) return false
      if (selectedServiceState.value && !owner.services.includes(selectedServiceState.value)) return false
      if (selectedWorkerState.value && !owner.workers.includes(selectedWorkerState.value)) return false
      return true
    }
    return false
  }

  function matchesWorkflowName(name: string | undefined | null): boolean {
    if (!isFiltered.value) return true
    if (!name) return scopedQueues.value.size > 0
    const known = WORKFLOW_SERVICE_MAP[name]
    if (known) {
      if (selectedTeamState.value && known.team !== selectedTeamState.value) return false
      if (selectedServiceState.value && known.service !== selectedServiceState.value) return false
      if (selectedWorkerState.value && !scopedQueues.value.has(known.queue)) return false
      return true
    }
    return scopedQueues.value.size > 0
  }

  function matchesWorkflow(wf: { id?: string; name?: string; attributes?: Record<string, unknown> }): boolean {
    if (!isFiltered.value) return true
    const attrTeam = typeof wf.attributes?.team === 'string' ? wf.attributes.team : undefined
    const attrService = typeof wf.attributes?.service_name === 'string' ? wf.attributes.service_name : undefined
    const attrWorker = typeof wf.attributes?.worker_id === 'string' ? wf.attributes.worker_id : undefined
    if (attrTeam && selectedTeamState.value && attrTeam !== selectedTeamState.value) return false
    if (attrService && selectedServiceState.value && attrService !== selectedServiceState.value) return false
    if (attrWorker && selectedWorkerState.value && attrWorker !== selectedWorkerState.value) return false

    const known = wf.name ? WORKFLOW_SERVICE_MAP[wf.name] : undefined
    if (known) {
      if (selectedTeamState.value && known.team !== selectedTeamState.value) return false
      if (selectedServiceState.value && known.service !== selectedServiceState.value) return false
      if (selectedWorkerState.value && !scopedQueues.value.has(known.queue)) return false
      return true
    }
    for (const q of scopedQueues.value) {
      const suffix = q.split('-').at(-1)
      if (suffix && wf.id?.includes(`-${suffix}-`)) return true
    }
    return scopedQueues.value.size > 0
  }

  function matchesSchedule(schedule: { queue: string | null; name: string }): boolean {
    if (!isFiltered.value) return true
    if (schedule.queue) return matchesQueue(schedule.queue)
    return scopedQueues.value.size > 0
  }

  function matchesBuildSet(set: { set: string; builds: string[]; default_for: string[] }): boolean {
    if (!isFiltered.value) return true
    const matchingBuildIds = new Set(
      matchingWorkers.value.flatMap(w => [w.version, w.sdk_version]).filter((b): b is string => Boolean(b)),
    )
    if (matchingBuildIds.size > 0) {
      if (set.builds.some(b => matchingBuildIds.has(b)) || matchingBuildIds.has(set.set)) return true
    }
    if (set.default_for.some(w => w === '*' || matchesWorkflowName(w))) return true
    return matchingWorkers.value.length > 0
  }

  function matchesAuditEvent(event: { actor: string; action: string; target?: string | null; detail?: string | null }): boolean {
    if (!isFiltered.value) return true
    const haystack = `${event.actor} ${event.action} ${event.target ?? ''} ${event.detail ?? ''}`.toLowerCase()
    if (selectedWorkerState.value && haystack.includes(selectedWorkerState.value.toLowerCase())) return true
    if (selectedServiceState.value && haystack.includes(selectedServiceState.value.toLowerCase())) return true
    if (selectedTeamState.value && haystack.includes(selectedTeamState.value.toLowerCase())) return true
    for (const q of scopedQueues.value) {
      if (haystack.includes(q.toLowerCase())) return true
    }
    for (const w of matchingWorkers.value) {
      if (haystack.includes(w.id.toLowerCase())) return true
    }
    // Global auth/session/token events remain visible unless they explicitly target another queue
    if (/^(session|auth|token|user|mfa|GET|POST|PUT|DELETE)/.test(event.action)) return true
    return false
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
    if (normalized && selectedWorkerState.value) {
      const w = workerList().find(node => node.id === selectedWorkerState.value)
      if (w && resolveWorkerTeam(w) !== normalized) {
        selectedWorkerState.value = ''
        if (import.meta.client) localStorage.setItem('joobqui.scope.worker', '')
      }
    }
  }

  function setService(service: string | null) {
    const normalized = service ?? ''
    selectedServiceState.value = normalized
    if (import.meta.client) localStorage.setItem('joobqui.scope.service', normalized)
    if (normalized && selectedWorkerState.value) {
      const w = workerList().find(node => node.id === selectedWorkerState.value)
      if (w && resolveWorkerService(w) !== normalized) {
        selectedWorkerState.value = ''
        if (import.meta.client) localStorage.setItem('joobqui.scope.worker', '')
      }
    }
  }

  function setWorker(workerId: string | null) {
    const normalized = workerId ?? ''
    selectedWorkerState.value = normalized
    if (import.meta.client) localStorage.setItem('joobqui.scope.worker', normalized)
  }

  function clearFilter() {
    selectedTeamState.value = ''
    selectedServiceState.value = ''
    selectedWorkerState.value = ''
    if (import.meta.client) {
      localStorage.setItem('joobqui.scope.team', '')
      localStorage.setItem('joobqui.scope.service', '')
      localStorage.setItem('joobqui.scope.worker', '')
    }
  }

  return {
    selectedTeam: selectedTeamState,
    selectedService: selectedServiceState,
    selectedWorker: selectedWorkerState,
    isFiltered,
    teams,
    services,
    allServices,
    workers,
    matchingWorkers,
    scopedQueues,
    queueOwnership,
    matchesWorker,
    matchesQueue,
    matchesWorkflow,
    matchesWorkflowName,
    matchesSchedule,
    matchesBuildSet,
    matchesAuditEvent,
    setTeam,
    setService,
    setWorker,
    clearFilter,
  }
}
