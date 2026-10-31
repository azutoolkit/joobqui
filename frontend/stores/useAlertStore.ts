import { defineStore } from 'pinia'
import { ref } from 'vue'
import { getApi } from '~/services/api/registry'
import type { AlertOptions, AlertOverview, AlertRule, ChannelInput, ChannelTestResult, NewAlertRule, NotificationChannel } from '~/types/alert'

/** Alert rules, what is firing, and (for admins) where alerts go. Alerts are polled by the page; the server has no event for them. */
export const useAlertStore = defineStore('alerts', () => {
  const environmentApi = getApi()
  const overview = ref<AlertOverview | null>(null)
  const rules = ref<AlertRule[]>([])
  const options = ref<AlertOptions | null>(null)
  const channels = ref<NotificationChannel[]>([])
  const loaded = ref(false)
  const channelsLoaded = ref(false)
  const error = ref<string | null>(null)
  const channelsError = ref<string | null>(null)

  async function load(): Promise<void> {
    const api = environmentApi.alerts
    try {
      const [o, r] = await Promise.all([api.overview(), api.rules()])
      overview.value = o
      rules.value = r
      options.value ??= await api.options()
      error.value = null
      loaded.value = true
    } catch (e) {
      error.value = e instanceof Error ? e.message : 'Could not load alerts'
    }
  }

  async function createRule(rule: NewAlertRule): Promise<void> {
    await environmentApi.alerts.createRule(rule)
    await load()
  }

  async function setRuleEnabled(id: string, enabled: boolean): Promise<void> {
    const before = rules.value
    rules.value = rules.value.map((r) => (r.id === id ? { ...r, enabled } : r))
    try {
      await environmentApi.alerts.setRuleEnabled(id, enabled)
    } catch (e) {
      rules.value = before
      throw e
    }
  }

  async function deleteRule(id: string): Promise<void> {
    await environmentApi.alerts.deleteRule(id)
    await load()
  }

  async function acknowledge(alertId: string): Promise<void> {
    await environmentApi.alerts.acknowledge(alertId)
    await load()
  }

  async function loadChannels(): Promise<void> {
    try {
      channels.value = await environmentApi.notificationChannels.list()
      channelsError.value = null
      channelsLoaded.value = true
    } catch (e) {
      channelsError.value = e instanceof Error ? e.message : 'Could not load channels'
    }
  }

  async function saveChannel(id: number | null, input: ChannelInput & { name: string; kind: NotificationChannel['kind'] }): Promise<void> {
    const api = environmentApi.notificationChannels
    if (id === null) await api.create(input)
    else await api.update(id, input)
    await loadChannels()
  }

  async function removeChannel(id: number): Promise<void> {
    await environmentApi.notificationChannels.remove(id)
    await loadChannels()
  }

  const testChannel = (id: number): Promise<ChannelTestResult> => environmentApi.notificationChannels.test(id)

  return { overview, rules, options, channels, loaded, channelsLoaded, error, channelsError, load, createRule, setRuleEnabled, deleteRule, acknowledge, loadChannels, saveChannel, removeChannel, testChannel }
})
