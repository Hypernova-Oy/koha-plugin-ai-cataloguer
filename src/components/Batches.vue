<script setup>
import { inject, onMounted, onUnmounted, ref } from 'vue'
import { api } from '../api'

const emit = defineEmits(['view-packages'])
const notify = inject('notify')

const batches = ref([])
const loading = ref(false)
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
        <tr><th>ID</th><th>Status</th><th>Job</th><th>AI batch size</th><th>MARC format</th><th>Created</th><th>Committed</th><th></th></tr>
      </thead>
      <tbody>
        <tr v-if="loading && !batches.length"><td colspan="8">Loading…</td></tr>
        <tr v-else-if="!batches.length"><td colspan="8">No batches yet.</td></tr>
        <tr v-for="b in batches" :key="b.aicat_prompt_batch_id">
          <td>{{ b.aicat_prompt_batch_id }}</td>
          <td><span class="badge" :class="b.status">{{ b.status }}</span></td>
          <td>{{ b.job_id || '' }}</td>
          <td>{{ b.ai_batch_size }}</td>
          <td>{{ b.marc_format || '' }}</td>
          <td>{{ b.created_on || '' }}</td>
          <td>{{ b.committed_on || '' }}</td>
          <td>
            <button type="button" class="btn btn-default btn-xs" @click="emit('view-packages', b.aicat_prompt_batch_id)">
              View packages
            </button>
          </td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
