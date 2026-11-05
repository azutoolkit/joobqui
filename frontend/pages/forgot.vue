<script setup lang="ts">
definePageMeta({ layout: false })
useHead({ title: 'Forgot password · JoobQ Console' })

const email = ref('')
const busy = ref(false)
const error = ref<string | null>(null)
const sent = ref(false)

async function submit() {
  busy.value = true
  error.value = null
  try {
    await useJoobqApi().recovery.requestReset(email.value.trim())
    sent.value = true // the same whether or not an account has this address
  } catch (e) {
    error.value = e instanceof Error ? e.message : 'Could not send the request'
  } finally {
    busy.value = false
  }
}
</script>

<template>
  <main class="console-grid grid min-h-dvh place-items-center bg-background p-4 text-foreground">
    <Card class="console-panel w-full max-w-md shadow-xl">
      <CardHeader>
        <div class="mb-2 flex items-center gap-3">
          <JoobQBrandMark class="size-8 shrink-0" />
          <CardTitle class="text-xl font-bold">JoobQ Console</CardTitle>
        </div>
        <CardDescription>Choose a new password.</CardDescription>
      </CardHeader>
      <CardContent>
        <div v-if="sent" class="grid gap-4">
          <p class="text-sm" role="status">If an account exists for that address, an email with a link to choose a new password is on its way. The link works once and expires in 30 minutes.</p>
          <NuxtLink to="/login" class="text-center text-sm text-foreground hover:underline">Back to sign in</NuxtLink>
        </div>
        <form v-else class="grid gap-4" @submit.prevent="submit">
          <div class="grid gap-1.5">
            <Label for="email">Email</Label>
            <Input id="email" v-model="email" type="email" autocomplete="email" required autofocus />
            <p class="text-xs text-muted-foreground">The address you signed up with.</p>
          </div>
          <p v-if="error" class="text-sm text-danger" role="alert">{{ error }}</p>
          <Button type="submit" :disabled="busy">Send the link</Button>
          <p class="text-center text-sm text-muted-foreground"><NuxtLink to="/login" class="text-foreground hover:underline">Back to sign in</NuxtLink></p>
        </form>
      </CardContent>
    </Card>
    <Toaster />
  </main>
</template>
