<script setup>
import { inject, onMounted, onUnmounted, ref, watch } from 'vue'
import { api, formatCost, formatTokens } from '../api'

const props = defineProps({ batchFilter: { type: String, default: '' } })
const emit = defineEmits(['view'])
const notify = inject('notify')

const packages = ref([])
const loading = ref(false)
const filterStatus = ref('')
const filterBatch = ref(props.batchFilter || '')
const filterJob = ref('')
const pageSize = 100
const offset = ref(0)
let timer = null

async function load() {
  loading.value = true
  try {
    const params = new URLSearchParams()
    if (filterStatus.value) params.set('status', filterStatus.value)
    if (filterBatch.value) params.set('aicat_prompt_batch_id', filterBatch.value)
    if (filterJob.value) params.set('job_id', filterJob.value)
    params.set('limit', pageSize)
    params.set('offset', offset.value)
    const qs = params.toString()
    packages.value = await api(`/prompt-packages?${qs}`)
  } catch (e) {
    notify(`Load packages failed: ${e.message}`, false)
  } finally {
    loading.value = false
  }
}

watch(() => props.batchFilter, (value) => {
  filterBatch.value = value || ''
  offset.value = 0
  load()
})

function resetAndLoad() {
  offset.value = 0
  load()
}
function nextPage() {
  if (packages.value.length === pageSize) {
    offset.value += pageSize
    load()
  }
}
function prevPage() {
  if (offset.value >= pageSize) {
    offset.value -= pageSize
    load()
  }
}

onMounted(() => {
  load()
  timer = setInterval(load, 8000)
})
onUnmounted(() => { if (timer) clearInterval(timer) })
</script>

<template>
  <section>
    <h2>Prompt packages</h2>
    <div class="aicat-filters">
      <label>Status
        <select v-model="filterStatus" @change="resetAndLoad">
          <option value="">Any</option>
          <option value="new">new</option>
          <option value="processing">processing</option>
          <option value="done">done</option>
          <option value="failed">failed</option>
          <option value="imported">imported</option>
        </select>
      </label>
      <label>Batch ID
        <input v-model="filterBatch" type="text" size="8" @change="resetAndLoad" />
      </label>
      <label>Job ID
        <input v-model="filterJob" type="text" size="8" @change="resetAndLoad" />
      </label>
      <button type="button" class="btn btn-default btn-sm" @click="load">Refresh</button>
    </div>

    <table class="aicat-table">
      <thead>
        <tr><th>ID</th><th>Item type</th><th>Status</th><th>Batch</th><th>Description</th><th>AI cost</th><th>Tokens</th><th>Created</th><th></th></tr>
      </thead>
      <tbody>
        <tr v-if="loading && !packages.length"><td colspan="9">Loading…</td></tr>
        <tr v-else-if="!packages.length"><td colspan="9">No prompt packages found.</td></tr>
        <tr v-for="p in packages" :key="p.aicat_prompt_package_id">
          <td>{{ p.aicat_prompt_package_id }}</td>
          <td>{{ p.itemtype || '' }}</td>
          <td><span class="badge" :class="p.status">{{ p.status }}</span></td>
          <td>{{ p.aicat_prompt_batch_id || '' }}</td>
          <td>{{ p.description || '' }}</td>
          <td>{{ p.ai_usage && p.ai_usage.calls ? formatCost(p.ai_usage.total_cost, p.ai_usage.currency) : '—' }}</td>
          <td>{{ p.ai_usage && p.ai_usage.calls ? formatTokens(p.ai_usage.total_tokens) : '—' }}</td>
          <td>{{ p.created_on || '' }}</td>
          <td><button type="button" class="btn btn-default btn-xs" @click="emit('view', p.aicat_prompt_package_id)">View</button></td>
        </tr>
      </tbody>
    </table>
    <div class="aicat-actions">
      <button type="button" class="btn btn-default btn-sm" :disabled="offset === 0" @click="prevPage">Previous page</button>
      <span class="aicat-hint">Showing up to {{ pageSize }} packages from #{{ offset + 1 }}</span>
      <button type="button" class="btn btn-default btn-sm" :disabled="packages.length < pageSize" @click="nextPage">Next page</button>
    </div>
  </section>
</template>
