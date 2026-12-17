<script setup>
import { inject, onMounted, onUnmounted, ref } from 'vue'
import { api, formatCost, formatTokens } from '../api'

const emit = defineEmits(['view-packages'])
const notify = inject('notify')

const batches = ref([])
const loading = ref(false)
const expandedId = ref(null)
const details = ref({})
const detailLoading = ref(false)
let timer = null

async function load() {
  loading.value = true
  try {
    batches.value = await api('/prompt-batches')
  } catch (e) {
    notify(`Load batches failed: ${e.message}`, false)
  } finally {
    loading.value = false
  }
}

async function toggleUsage(batchId) {
  if (expandedId.value === batchId) {
    expandedId.value = null
    return
  }
  expandedId.value = batchId
  detailLoading.value = true
  try {
    details.value = { ...details.value, [batchId]: await api(`/prompt-batches/${batchId}`) }
  } catch (e) {
    notify(`Load usage details failed: ${e.message}`, false)
  } finally {
    detailLoading.value = false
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
    <h2>Prompt batches</h2>
    <div class="aicat-actions">
      <button type="button" class="btn btn-default btn-sm" @click="load">Refresh</button>
    </div>
    <table class="aicat-table">
      <thead>
        <tr><th>ID</th><th>Status</th><th>Job</th><th>AI batch size</th><th>Cost</th><th>Tokens</th><th>MARC format</th><th>Created</th><th>Committed</th><th></th></tr>
      </thead>
      <tbody>
        <tr v-if="loading && !batches.length"><td colspan="10">Loading…</td></tr>
        <tr v-else-if="!batches.length"><td colspan="10">No batches yet.</td></tr>
        <template v-for="b in batches" :key="b.aicat_prompt_batch_id">
          <tr>
            <td>{{ b.aicat_prompt_batch_id }}</td>
            <td><span class="badge" :class="b.status">{{ b.status }}</span></td>
            <td>{{ b.job_id || '' }}</td>
            <td>{{ b.ai_batch_size }}</td>
            <td>{{ b.ai_usage && b.ai_usage.calls ? formatCost(b.ai_usage.total_cost, b.ai_usage.currency) : '—' }}</td>
            <td>{{ b.ai_usage && b.ai_usage.calls ? formatTokens(b.ai_usage.total_tokens) : '—' }}</td>
            <td>{{ b.marc_format || '' }}</td>
            <td>{{ b.created_on || '' }}</td>
            <td>{{ b.committed_on || '' }}</td>
            <td>
              <button type="button" class="btn btn-default btn-xs" @click="emit('view-packages', b.aicat_prompt_batch_id)">
                View packages
              </button>
              <button type="button" class="btn btn-default btn-xs" @click="toggleUsage(b.aicat_prompt_batch_id)">
                {{ expandedId === b.aicat_prompt_batch_id ? 'Hide usage' : 'Usage details' }}
              </button>
            </td>
          </tr>
          <tr v-if="expandedId === b.aicat_prompt_batch_id">
            <td colspan="10">
              <div v-if="detailLoading && !details[b.aicat_prompt_batch_id]">Loading usage details…</div>
              <template v-else-if="details[b.aicat_prompt_batch_id]">
                <p v-if="details[b.aicat_prompt_batch_id].ai_usage">
                  <strong>Batch total:</strong>
                  {{ formatCost(details[b.aicat_prompt_batch_id].ai_usage.total_cost, details[b.aicat_prompt_batch_id].ai_usage.currency) }}
                  · {{ details[b.aicat_prompt_batch_id].ai_usage.calls }} AI call(s)
                  · {{ formatTokens(details[b.aicat_prompt_batch_id].ai_usage.total_tokens) }} tokens
                </p>
                <table class="aicat-table">
                  <thead>
                    <tr><th>AI call</th><th>Created</th><th>Model</th><th>Packages</th><th>Prompt tokens</th><th>Completion tokens</th><th>Total tokens</th><th>Cost</th><th>Source</th></tr>
                  </thead>
                  <tbody>
                    <tr v-if="!(details[b.aicat_prompt_batch_id].ai_usages || []).length">
                      <td colspan="9">No AI usage recorded for this batch.</td>
                    </tr>
                    <tr v-for="u in details[b.aicat_prompt_batch_id].ai_usages || []" :key="u.aicat_ai_usage_id">
                      <td>#{{ u.aicat_ai_usage_id }}</td>
                      <td>{{ u.created_on }}</td>
                      <td>{{ u.model || '' }}</td>
                      <td>{{ u.package_count }}</td>
                      <td>{{ formatTokens(u.prompt_tokens) }}<span v-if="u.cached_tokens"> ({{ formatTokens(u.cached_tokens) }} cached)</span></td>
                      <td>{{ formatTokens(u.completion_tokens) }}</td>
                      <td>{{ formatTokens(u.total_tokens) }}</td>
                      <td>{{ formatCost(u.cost, u.currency) }}</td>
                      <td>{{ u.cost_source || '' }}</td>
                    </tr>
                  </tbody>
                </table>
              </template>
            </td>
          </tr>
        </template>
      </tbody>
    </table>
  </section>
</template>
