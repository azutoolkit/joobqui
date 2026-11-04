<script setup lang="ts">
import { Copy, Download, ShieldAlert, ShieldCheck } from 'lucide-vue-next'
import { toast } from 'vue-sonner'
import type { MfaSetup, MfaStatus } from '~/types/security'
import { groupSecret, recoveryCodesFile } from '~/utils/mfa'
import { encodeQr, qrCapacity, qrPath } from '~/utils/qr'

const sharedIdentity = useSharedIdentity()

useHead({ title: 'Security · JoobQ Console' })
const api = () => useJoobqApi()
const ui = useUiStore()
const router = useRouter()

const status = ref<MfaStatus | null>(null)
const failed = ref<string | null>(null)
const busy = ref(false)

async function load() {
  if (sharedIdentity.live) return
  failed.value = null
  try {
    status.value = await api().mfa.status()
  } catch (e) {
    failed.value = e instanceof Error ? e.message : 'Could not load.'
  }
}
onMounted(load)
watch(() => sharedIdentity.live, (live) => !live && load())

// Enrolling: ask for a secret, put it in an app, prove the app shows the right codes.
const setup = ref<MfaSetup | null>(null)
const enrolCode = ref('')
const qr = computed(() => {
  const matrix = setup.value ? encodeQr(setup.value.uri) : null
  return matrix ? qrPath(matrix) : null
})

// Recovery codes are shown once, in this dialog.
const codes = ref<string[] | null>(null)

async function start() {
  busy.value = true
  try {
    setup.value = await api().mfa.setup()
    enrolCode.value = ''
  } catch (e) {
    toastFailure('Could not start setting up two-factor authentication', e)
  } finally {
    busy.value = false
  }
}

async function enable() {
  busy.value = true
  try {
    codes.value = await api().mfa.enable(enrolCode.value.trim())
    setup.value = null
    enrolCode.value = ''
    ui.mfaEnrolling = false
    await load()
    toast.success('Two-factor authentication is on')
  } catch (e) {
    toastFailure('That code did not work', e)
  } finally {
    busy.value = false
  }
}

async function doneWithCodes() {
  codes.value = null
  if (!ui.mfaEnrolling) await router.replace('/')
}

// Turning it off and replacing the recovery codes both ask for a code; turning it off also asks for the password.
const offOpen = ref(false)
const offCode = ref('')
const offPassword = ref('')
async function disable() {
  busy.value = true
  try {
    await api().mfa.disable(offCode.value.trim(), offPassword.value)
    offOpen.value = false
    offCode.value = ''
    offPassword.value = ''
    await load()
    toast.success('Two-factor authentication is off')
  } catch (e) {
    toastFailure('Could not turn it off', e)
  } finally {
    busy.value = false
  }
}

const renewOpen = ref(false)
const renewCode = ref('')
async function renew() {
  busy.value = true
  try {
    codes.value = await api().mfa.regenerateRecoveryCodes(renewCode.value.trim())
    renewOpen.value = false
    renewCode.value = ''
    await load()
  } catch (e) {
    toastFailure('Could not make new recovery codes', e)
  } finally {
    busy.value = false
  }
}

async function copy(text: string, what: string) {
  try {
    await navigator.clipboard.writeText(text)
    toast.success(`${what} copied`)
  } catch {
    toast.error('Could not copy; select the text and copy it by hand')
  }
}

function download() {
  const blob = new Blob([recoveryCodesFile(codes.value ?? [], 'your account')], { type: 'text/plain' })
  const link = document.createElement('a')
  link.href = URL.createObjectURL(blob)
  link.download = 'joobq-recovery-codes.txt'
  link.click()
  URL.revokeObjectURL(link.href)
}
</script>

<template>
  <SharedIdentityPanel v-if="sharedIdentity.live" title="Security" :issuer="sharedIdentity.issuer.value" :error="sharedIdentity.error.value" />
  <template v-else>
  <PageHeader title="Security" description="Two-factor authentication for your account." />

  <p v-if="failed" class="rounded-lg border border-danger/40 bg-danger/10 p-3 text-sm" role="alert">{{ failed }} <Button size="sm" variant="outline" class="ml-2" @click="load">Retry</Button></p>

  <p v-if="ui.mfaEnrolling" class="flex items-start gap-2 rounded-lg border border-warning/40 bg-warning/10 p-3 text-sm" role="note">
    <ShieldAlert class="mt-0.5 size-4 shrink-0" aria-hidden="true" />
    Your role must have two-factor authentication. Set it up below; until then nothing else in the console is open to you.
  </p>

  <Card>
    <CardHeader>
      <CardTitle class="flex items-center gap-2">
        <ShieldCheck class="size-4" aria-hidden="true" /> Authenticator app
        <Badge v-if="status" :variant="status.enabled ? 'success' : 'secondary'">{{ status.enabled ? 'on' : 'off' }}</Badge>
      </CardTitle>
      <CardDescription>A six-digit code from an app such as Google Authenticator, 1Password or Authy, asked for after your password. It does not apply to single sign-on, where the identity provider is responsible for the second factor.</CardDescription>
    </CardHeader>
    <CardContent class="space-y-4">
      <Skeleton v-if="!status && !failed" class="h-10 w-full" />

      <template v-else-if="status && !status.enabled">
        <Button v-if="!setup" :disabled="busy" @click="start">Set up two-factor authentication</Button>

        <div v-else class="grid gap-4 sm:grid-cols-[auto_1fr]">
          <figure v-if="qr" class="space-y-1">
            <svg :viewBox="`0 0 ${qr.size} ${qr.size}`" class="size-48 rounded-lg border bg-white" role="img" aria-label="QR code to scan with your authenticator app" shape-rendering="crispEdges">
              <path :d="qr.path" fill="#000" />
            </svg>
            <figcaption class="text-xs text-muted-foreground">Scan with your app.</figcaption>
          </figure>
          <div class="space-y-3">
            <p v-if="!qr" class="text-sm text-muted-foreground" role="note">This address is too long for the built-in QR code ({{ qrCapacity() }} characters at most). Type the key into your app by hand.</p>
            <div class="space-y-1">
              <Label>Or type this key into the app</Label>
              <div class="flex items-center gap-2">
                <code class="break-all rounded-md border bg-muted px-2 py-1 font-mono text-sm" data-testid="mfa-secret">{{ groupSecret(setup.secret) }}</code>
                <Button size="icon" variant="outline" aria-label="Copy the key" @click="copy(setup.secret, 'Key')"><Copy /></Button>
              </div>
            </div>
            <details class="text-xs text-muted-foreground">
              <summary class="cursor-pointer">The address behind the QR code</summary>
              <code class="mt-1 block break-all font-mono">{{ setup.uri }}</code>
            </details>
            <form class="flex flex-wrap items-end gap-3" @submit.prevent="enrolCode.trim() && enable()">
              <div class="space-y-1.5">
                <Label for="enrol-code">Code from the app</Label>
                <Input id="enrol-code" v-model="enrolCode" class="w-40" inputmode="numeric" autocomplete="one-time-code" placeholder="123456" required />
              </div>
              <Button type="submit" :disabled="busy || !enrolCode.trim()">Turn on</Button>
            </form>
            <p class="text-xs text-muted-foreground">The secret is shown only now. If you leave this page, start again.</p>
          </div>
        </div>
      </template>

      <template v-else-if="status">
        <p class="text-sm">You have <strong>{{ status.recovery_codes }}</strong> unused recovery code{{ status.recovery_codes === 1 ? '' : 's' }}. Each works once, instead of a code from the app.</p>
        <div class="flex flex-wrap gap-2">
          <Button variant="outline" @click="renewOpen = true">New recovery codes</Button>
          <Button variant="outline" :disabled="status.required" :title="status.required ? 'Your role must have two-factor authentication' : undefined" @click="offOpen = true">Turn off</Button>
        </div>
        <p v-if="status.required" class="text-xs text-muted-foreground">Your role must have two-factor authentication, so it cannot be turned off. An admin can reset it if you lose your phone.</p>
      </template>
    </CardContent>
  </Card>

  <Dialog :open="codes !== null" @update:open="(v) => !v && doneWithCodes()">
    <DialogContent>
      <DialogHeader>
        <DialogTitle>Save your recovery codes</DialogTitle>
        <DialogDescription>If you lose your phone, each of these signs you in once. This is the only time they are shown; store them somewhere safe.</DialogDescription>
      </DialogHeader>
      <ul class="grid grid-cols-2 gap-1 rounded-lg border bg-muted p-3 font-mono text-sm" data-testid="recovery-codes">
        <li v-for="c in codes" :key="c">{{ c }}</li>
      </ul>
      <DialogFooter>
        <Button variant="outline" @click="copy((codes ?? []).join('\n'), 'Recovery codes')"><Copy /> Copy</Button>
        <Button variant="outline" @click="download"><Download /> Download</Button>
        <Button @click="doneWithCodes">I have saved them</Button>
      </DialogFooter>
    </DialogContent>
  </Dialog>

  <Dialog v-model:open="renewOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>New recovery codes</DialogTitle><DialogDescription>The old ones stop working. Enter a code from your app to confirm.</DialogDescription></DialogHeader>
      <form class="space-y-3" @submit.prevent="renewCode.trim() && renew()">
        <div class="space-y-1.5"><Label for="renew-code">Code</Label><Input id="renew-code" v-model="renewCode" inputmode="numeric" autocomplete="one-time-code" required /></div>
        <DialogFooter><Button type="submit" :disabled="busy || !renewCode.trim()">Make new codes</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>

  <Dialog v-model:open="offOpen">
    <DialogContent>
      <DialogHeader><DialogTitle>Turn off two-factor authentication</DialogTitle><DialogDescription>Your password and a code from your app (or a recovery code) are needed.</DialogDescription></DialogHeader>
      <form class="space-y-3" @submit.prevent="offCode.trim() && offPassword && disable()">
        <div class="space-y-1.5"><Label for="off-password">Password</Label><Input id="off-password" v-model="offPassword" type="password" autocomplete="current-password" required /></div>
        <div class="space-y-1.5"><Label for="off-code">Code</Label><Input id="off-code" v-model="offCode" inputmode="numeric" autocomplete="one-time-code" required /></div>
        <DialogFooter><Button type="submit" variant="destructive" :disabled="busy || !offCode.trim() || !offPassword">Turn off</Button></DialogFooter>
      </form>
    </DialogContent>
  </Dialog>
  </template>
</template>
