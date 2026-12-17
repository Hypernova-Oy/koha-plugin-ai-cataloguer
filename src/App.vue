<script setup>
import { onMounted, provide, ref } from 'vue'
import { api } from './api'
import NewPackage from './components/NewPackage.vue'
import Packages from './components/Packages.vue'
import PackageDetail from './components/PackageDetail.vue'
import Batches from './components/Batches.vue'
import Prompts from './components/Prompts.vue'
import Config from './components/Config.vue'

const mount = document.getElementById('app')
const initialTab = mount?.dataset.initialTab || 'catalogue'
const helpUrl = mount?.dataset.helpUrl || ''
const validTabs = ['catalogue', 'packages', 'detail', 'batches', 'prompts', 'config']
const activeTab = ref(validTabs.includes(initialTab) ? initialTab : 'catalogue')
const selectedPackageId = ref(null)
const packagesBatchFilter = ref('')
const meta = ref({ itemtypes: [], parts: [], prompts: [], marc_flavour: '', marc_encoding: 'MARCXML', default_prompt_code: 'DEFAULT' })
const flash = ref(null)
let flashTimer = null

function notify(text, ok = true) {
  flash.value = { text, ok }
  if (flashTimer) clearTimeout(flashTimer)
  flashTimer = setTimeout(() => { flash.value = null }, 8000)
}

async function loadMeta() {
  try {
    meta.value = await api('/meta')
  } catch (e) {
    notify(`Could not load metadata: ${e.message}`, false)
  }
}

function selectTab(tab) {
  if (tab === 'packages') packagesBatchFilter.value = ''
  activeTab.value = tab
}

function viewPackage(id) {
  selectedPackageId.value = id
  activeTab.value = 'detail'
}

function showPackagesForBatch(batchId) {
  packagesBatchFilter.value = batchId ? String(batchId) : ''
  activeTab.value = 'packages'
}

function onPackageCreated(result) {
  if (result.count > 1) {
    notify(`Batch #${result.batch_id} created with ${result.count} packages, background job #${result.job_id} enqueued.`)
    showPackagesForBatch(result.batch_id)
  } else {
    notify(`Package #${result.aicat_prompt_package_id} created, background job #${result.job_id} enqueued.`)
    viewPackage(result.aicat_prompt_package_id)
  }
}

function onPackageDeleted() {
  selectedPackageId.value = null
  activeTab.value = 'packages'
}

provide('meta', meta)
provide('reloadMeta', loadMeta)
provide('notify', notify)
provide('helpUrl', helpUrl)

onMounted(loadMeta)
</script>

<template>
  <div class="aicat-shell">
    <div class="aicat-nav">
      <button type="button" class="btn btn-default btn-sm" :class="{ active: activeTab === 'catalogue' }" @click="selectTab('catalogue')">New batch</button>
      <button type="button" class="btn btn-default btn-sm" :class="{ active: activeTab === 'packages' || activeTab === 'detail' }" @click="selectTab('packages')">Packages</button>
      <button type="button" class="btn btn-default btn-sm" :class="{ active: activeTab === 'batches' }" @click="selectTab('batches')">Batches</button>
      <button type="button" class="btn btn-default btn-sm" :class="{ active: activeTab === 'prompts' }" @click="selectTab('prompts')">Prompts</button>
      <button type="button" class="btn btn-default btn-sm" :class="{ active: activeTab === 'config' }" @click="selectTab('config')">Configure AI</button>
      <a v-if="helpUrl" class="btn btn-default btn-sm aicat-nav-help" :href="helpUrl">Help</a>
    </div>

    <div v-if="flash" class="aicat-flash" :class="flash.ok ? 'ok' : 'err'">{{ flash.text }}</div>

    <NewPackage v-if="activeTab === 'catalogue'" @created="onPackageCreated" />
    <Packages v-else-if="activeTab === 'packages'" :batch-filter="packagesBatchFilter" @view="viewPackage" />
    <PackageDetail v-else-if="activeTab === 'detail' && selectedPackageId" :package-id="selectedPackageId" @back="selectTab('packages')" @deleted="onPackageDeleted" @navigate="viewPackage" />
    <Batches v-else-if="activeTab === 'batches'" @view-packages="showPackagesForBatch" />
    <Prompts v-else-if="activeTab === 'prompts'" />
    <Config v-else-if="activeTab === 'config'" />
  </div>
</template>
