<script setup lang="ts">
const colorMode = useColorMode()
let themeFrame = 0

function syncTheme(mode: string) {
  if (!import.meta.client) return
  const isDark = mode !== 'light'
  const html = document.documentElement
  html.classList.add('console-theme-changing')
  html.dataset.theme = isDark ? 'joobqui-dark' : 'joobqui-light'
  html.classList.toggle('dark', isDark)
  html.classList.toggle('light', !isDark)
  localStorage.setItem('joobqui.theme', isDark ? 'dark' : 'light')
  cancelAnimationFrame(themeFrame)
  themeFrame = requestAnimationFrame(() => {
    themeFrame = requestAnimationFrame(() => html.classList.remove('console-theme-changing'))
  })
}

onMounted(() => {
  const saved = localStorage.getItem('joobqui.theme')
  if (saved === 'light' || saved === 'dark') {
    colorMode.preference = saved
  }
  syncTheme(colorMode.value || colorMode.preference || 'dark')
})

watch(() => colorMode.value, (val) => {
  if (val) syncTheme(val)
})
watch(() => colorMode.preference, (pref) => {
  if (pref && pref !== 'system') syncTheme(pref)
})

onScopeDispose(() => {
  if (!import.meta.client) return
  cancelAnimationFrame(themeFrame)
  document.documentElement.classList.remove('console-theme-changing')
})
</script>

<template>
  <NuxtLayout>
    <NuxtPage />
  </NuxtLayout>
</template>
