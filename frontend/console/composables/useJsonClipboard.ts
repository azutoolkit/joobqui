import { formatJsonPayload } from '../utils/jsonPayload'
export function useJsonClipboard() {
  const status = ref<'idle' | 'copying' | 'copied' | 'error'>('idle'), error = ref(''), key = ref('')
  let sequence = 0
  function reset() { ++sequence; status.value = 'idle'; error.value = ''; key.value = '' }
  async function copy(value: unknown, target: string) {
    const request = ++sequence, result = formatJsonPayload(value)
    key.value = target; error.value = ''
    if (!result.copyable) { status.value = 'error'; error.value = result.message; return }
    status.value = 'copying'
    try { await navigator.clipboard.writeText(result.text); if (request === sequence) status.value = 'copied' }
    catch { if (request === sequence) { status.value = 'error'; error.value = 'Clipboard access was unavailable. Select the JSON and copy it manually.' } }
  }
  onScopeDispose(reset)
  return { status, error, key, copy, reset }
}
