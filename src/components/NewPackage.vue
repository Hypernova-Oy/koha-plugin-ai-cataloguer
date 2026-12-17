<script setup>
import { inject, ref, watch } from 'vue'
import { api } from '../api'
import WorkEditor from './WorkEditor.vue'

const emit = defineEmits(['created'])
const meta = inject('meta')
const notify = inject('notify')
const helpUrl = inject('helpUrl', '')

const works = ref([])
const submitting = ref(false)
let workSeq = 0

function createWork() {
  return {
    id: ++workSeq,
    itemtype: '',
    description: '',
    marc_format: '',
    marc_encoding: '',
    prompt_code: '',
    images: [],
  }
}

function addWork() {
  works.value.push(createWork())
}

function removeWork(index) {
  if (works.value.length > 1) works.value.splice(index, 1)
}

watch(() => works.value.length, (n) => {
  if (!n) works.value.push(createWork())
}, { immediate: true })

function payloadFor(work) {
  const w = work
  const images = w.images.map((image) => ({
    part: image.part,
    mime_type: image.mime_type,
    filename: image.filename,
    data_base64: image.data_base64,
  }))
  const body = { images }
  if (w.itemtype) body.itemtype = w.itemtype
  if (w.description.trim()) body.description = w.description.trim()
  if (w.marc_format.trim()) body.marc_format = w.marc_format.trim()
  if (w.marc_encoding.trim()) body.marc_encoding = w.marc_encoding.trim()
  if (w.prompt_code) body.prompt_code = w.prompt_code
  return body
}

async function submit() {
  if (submitting.value) return
  if (!works.value.length) {
    notify('Please add at least one work.', false)
    return
  }
  for (let i = 0; i < works.value.length; i++) {
    if (!works.value[i].images.length) {
      notify(`Work #${i + 1} needs at least one image.`, false)
      return
    }
  }

  submitting.value = true
  try {
    if (works.value.length === 1) {
      const result = await api('/prompt-packages', { method: 'POST', body: payloadFor(works.value[0]) })
      notify(`Package #${result.aicat_prompt_package_id} created, background job #${result.job_id} enqueued.`)
      works.value = [createWork()]
      emit('created', result)
      return
    }

    const packages = works.value.map(payloadFor)
    const batch = await api('/prompt-batches', { method: 'POST', body: {} })
    const batchId = batch.aicat_prompt_batch_id
    const added = await api(`/prompt-batches/${batchId}/packages`, {
      method: 'POST',
      body: { packages },
    })
    const committed = await api(`/prompt-batches/${batchId}/commit`, { method: 'POST' })
    notify(`Batch #${batchId} created with ${added.created.length} packages, background job #${committed.job_id} enqueued.`)
    works.value = [createWork()]
    emit('created', {
      batch_id: batchId,
      package_ids: added.created,
      job_id: committed.job_id,
      count: added.created.length,
    })
  } catch (e) {
    notify(`Create failed: ${e.message}`, false)
  } finally {
    submitting.value = false
  }
}
</script>

<template>
  <section>
    <h2>Catalogue works (batch)</h2>
    <p class="aicat-hint">
      Add one or more works. Each work becomes a PromptPackage with its own images and metadata inside a
      single PromptBatch. The batch is sent to the AI in smaller batches according to the configured AI
      cataloguing batch size.
    </p>

    <details class="aicat-quickstart">
      <summary>First time here? Quick start</summary>
      <ol>
        <li>Set the AI base URL, API key and model on the <strong>Configure AI</strong> tab.</li>
        <li>Upload or capture at least one image for each work and choose each image's part.</li>
        <li>Optionally set item type, description and prompt template, then click <strong>Create &amp; catalogue</strong>.</li>
        <li>Open the package in <strong>Packages</strong>, review the AI notes and MARC card, then <strong>Import into catalogue</strong>.</li>
      </ol>
      <p class="aicat-hint">
        Packages wait in status <code>new</code> until the Koha background jobs worker processes them.
        <a v-if="helpUrl" :href="helpUrl">Open the full AI Cataloguer help</a>
      </p>
    </details>

    <WorkEditor
      v-for="(work, index) in works"
      :key="work.id"
      :work="work"
      :index="index"
      :can-remove="works.length > 1"
      @remove="removeWork(index)"
    />

    <div class="aicat-actions">
      <button type="button" class="btn btn-default" @click="addWork">Add another work</button>
      <button type="button" class="btn btn-primary" :disabled="submitting" @click="submit">
        {{ submitting ? 'Sending…' : (works.length > 1 ? `Create & catalogue batch (${works.length} works)` : 'Create & catalogue') }}
      </button>
    </div>
  </section>
</template>
