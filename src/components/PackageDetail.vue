<script setup>
import { computed, inject, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { api, formatCost, formatTokens, imageUrl, partLabel } from '../api'
import Modal from './Modal.vue'

const props = defineProps({ packageId: { type: Number, required: true } })
const emit = defineEmits(['back', 'deleted', 'navigate'])
const meta = inject('meta')
const notify = inject('notify')

const pkg = ref(null)
const loading = ref(true)
const saving = ref(false)
const busy = ref(false)
const imageModal = ref(null)
const marcCardState = ref({ loading: false, html: '', error: '' })
const coverImageBusy = ref(false)
const edit = reactive({
  description: '',
  itemtype: '',
  marc_format: '',
  marc_encoding: '',
  prompt_code: '',
})
let timer = null
let cardRequestSeq = 0

const itemtypes = computed(() => meta.value?.itemtypes || [])
const prompts = computed(() => meta.value?.prompts || [])

function syncEdit(p) {
  edit.description = p.description || ''
  edit.itemtype = p.itemtype || ''
  edit.marc_format = p.marc_format || ''
  edit.marc_encoding = p.marc_encoding || ''
  edit.prompt_code = p.prompt_code || ''
}


function navigateTo(packageId) {
  if (packageId) emit('navigate', packageId)
}

function onWindowKeydown(event) {
  if (imageModal.value) return
  const target = event.target
  const tag = (target?.tagName || '').toLowerCase()
  if (target?.isContentEditable || ['input', 'textarea', 'select'].includes(tag)) return
  if (event.altKey || event.ctrlKey || event.metaKey) return
  if (event.key === 'ArrowLeft' && pkg.value?.prev_package_id) {
    event.preventDefault()
    emit('navigate', pkg.value.prev_package_id)
  } else if (event.key === 'ArrowRight' && pkg.value?.next_package_id) {
    event.preventDefault()
    emit('navigate', pkg.value.next_package_id)
  }
}

function openImage(image) {
  imageModal.value = {
    url: imageUrl(props.packageId, image.aicat_image_id),
    title: `${partLabel(meta.value, image.part)} — ${image.filename || `image #${image.aicat_image_id}`}`,
    alt: partLabel(meta.value, image.part),
  }
}

function marcCardUrl(report) {
  const params = new URLSearchParams({ viewas: 'card' })
  if (report.biblionumber) params.set('id', report.biblionumber)
  else if (report.import_record_id) params.set('importid', report.import_record_id)
  else return null
  return `/cgi-bin/koha/catalogue/showmarc.pl?${params.toString()}`
}

async function loadMarcCard(report) {
  const seq = ++cardRequestSeq
  if (!report) {
    marcCardState.value = { loading: false, html: '', error: '' }
    return
  }
  const url = marcCardUrl(report)
  if (!url) {
    marcCardState.value = { loading: false, html: '', error: 'No MARC card reference available for this report' }
    return
  }
  marcCardState.value = { loading: true, html: '', error: '' }
  try {
    const res = await fetch(url, { credentials: 'same-origin', headers: { Accept: 'text/html' } })
    if (seq !== cardRequestSeq) return
    if (!res.ok) throw new Error(`HTTP ${res.status}`)
    const html = await res.text()
    if (seq !== cardRequestSeq) return
    const doc = new DOMParser().parseFromString(html, 'text/html')
    const card = doc.querySelector('.cardimage')
    if (!card) throw new Error('MARC card not found for this record')
    if (seq !== cardRequestSeq) return
    marcCardState.value = { loading: false, html: card.outerHTML, error: '' }
  } catch (e) {
    if (seq !== cardRequestSeq) return
    marcCardState.value = { loading: false, html: '', error: `Could not load MARC card: ${e.message}` }
  }
}

async function load(showSpinner = false) {
  cardRequestSeq++
  if (showSpinner) loading.value = true
  try {
    const p = await api(`/prompt-packages/${props.packageId}`)
    pkg.value = p
    if (!saving.value) syncEdit(p)
    loadMarcCard(p.report)
  } catch (e) {
    notify(`Load package failed: ${e.message}`, false)
  } finally {
    loading.value = false
  }
}

watch(() => props.packageId, () => {
  cardRequestSeq++
  pkg.value = null
  marcCardState.value = { loading: false, html: '', error: '' }
  load(true)
})

async function save() {
  saving.value = true
  try {
    const body = {
      description: edit.description,
      itemtype: edit.itemtype,
      marc_format: edit.marc_format,
      marc_encoding: edit.marc_encoding,
      prompt_code: edit.prompt_code,
    }
    const p = await api(`/prompt-packages/${props.packageId}`, { method: 'PUT', body })
    pkg.value = { ...pkg.value, ...p }
    notify('Package details saved.')
  } catch (e) {
    notify(`Save failed: ${e.message}`, false)
  } finally {
    saving.value = false
  }
}

function coverImageMessage(result) {
  if (!result) return ''
  if (result.attached) return ` Koha cover image attached (#${result.imagenumber}).`
  if (result.status === 'skipped_existing') return ` Koha cover image not changed: ${result.message}.`
  if (result.status === 'no_image') return ' No Koha cover image attached: no Cover image found.'
  if (result.status === 'skipped_permission') return ' No Koha cover image attached: missing tools/upload_local_cover_images permission.'
  return ` Koha cover image not attached: ${result.message || result.status || 'unknown error'}.`
}

async function importReport(reportId) {
  if (busy.value) return
  busy.value = true
  try {
    const result = await api(`/reports/${reportId}/import`, { method: 'POST' })
    notify(`Imported, biblionumber ${result.biblionumber}.${coverImageMessage(result.cover_image)}`)
    await load()
  } catch (e) {
    notify(`Import failed: ${e.message}`, false)
  } finally {
    busy.value = false
  }
}

async function attachKohaCoverImage() {
  const report = pkg.value?.report
  if (!report || !report.biblionumber) return
  if (coverImageBusy.value) return
  coverImageBusy.value = true
  try {
    const result = await api(`/reports/${report.aicat_report_id}/cover-image`, { method: 'POST', body: {} })
    notify(`Koha cover image: ${coverImageMessage(result).trim()}`)
    await load()
  } catch (e) {
    notify(`Koha cover image failed: ${e.message}`, false)
  } finally {
    coverImageBusy.value = false
  }
}

async function retry() {
  if (busy.value) return
  busy.value = true
  try {
    const result = await api(`/prompt-packages/${props.packageId}/retry`, { method: 'POST' })
    notify(`Retry enqueued (job ${result.job_id}).`)
    await load()
  } catch (e) {
    notify(`Retry failed: ${e.message}`, false)
  } finally {
    busy.value = false
  }
}

async function remove() {
  if (!window.confirm(`Delete package #${props.packageId}?`)) return
  if (busy.value) return
  busy.value = true
  try {
    await api(`/prompt-packages/${props.packageId}`, { method: 'DELETE' })
    notify('Package deleted.')
    emit('deleted')
  } catch (e) {
    notify(`Delete failed: ${e.message}`, false)
  } finally {
    busy.value = false
  }
}

onMounted(() => {
  load(true)
  window.addEventListener('keydown', onWindowKeydown)
  timer = setInterval(() => {
    if (pkg.value && ['new', 'processing'].includes(pkg.value.status)) load()
  }, 5000)
})
onUnmounted(() => {
  if (timer) clearInterval(timer)
  window.removeEventListener('keydown', onWindowKeydown)
})
</script>

<template>
  <section>
    <div class="aicat-actions">
      <button type="button" class="btn btn-default btn-sm" @click="emit('back')">← Back to packages</button>
      <button type="button" class="btn btn-default btn-sm" @click="load()">Refresh</button>
    </div>

    <h2>Package #{{ packageId }}</h2>
    <p v-if="loading && !pkg">Loading…</p>

    <template v-if="pkg">
      <div class="aicat-actions aicat-package-nav">
        <button
          type="button"
          class="btn btn-default btn-sm"
          :disabled="!pkg.prev_package_id"
          @click="navigateTo(pkg.prev_package_id)"
        >
          ← Previous package<span v-if="pkg.prev_package_id"> #{{ pkg.prev_package_id }}</span>
        </button>
        <button
          type="button"
          class="btn btn-default btn-sm"
          :disabled="!pkg.next_package_id"
          @click="navigateTo(pkg.next_package_id)"
        >
          Next package<span v-if="pkg.next_package_id"> #{{ pkg.next_package_id }}</span> →
        </button>
        <span class="aicat-hint">Use ← / → arrow keys to navigate packages in this batch</span>
      </div>
      <p>
        Status: <span class="badge" :class="pkg.status">{{ pkg.status }}</span>
        <span v-if="pkg.aicat_prompt_batch_id"> · Batch {{ pkg.aicat_prompt_batch_id }}</span>
      </p>
      <p v-if="pkg.error" class="aicat-flash err">{{ pkg.error }}</p>

      <div class="aicat-detail-section">
        <h3>AI usage &amp; cost</h3>
        <template v-if="pkg.ai_usage && pkg.ai_usage.calls">
          <p>
            Package cost (allocated share):
            <strong>{{ formatCost(pkg.ai_usage.total_cost, pkg.ai_usage.currency) }}</strong>
            · {{ pkg.ai_usage.calls }} AI call(s)
            · {{ formatTokens(pkg.ai_usage.prompt_tokens) }} prompt /
            {{ formatTokens(pkg.ai_usage.completion_tokens) }} completion tokens
          </p>
          <p v-if="pkg.batch_ai_usage && pkg.batch_ai_usage.calls">
            Complete batch total:
            <strong>{{ formatCost(pkg.batch_ai_usage.total_cost, pkg.batch_ai_usage.currency) }}</strong>
            · {{ pkg.batch_ai_usage.calls }} AI call(s)
            · {{ formatTokens(pkg.batch_ai_usage.total_tokens) }} tokens
          </p>
          <details v-if="pkg.ai_usages && pkg.ai_usages.length">
            <summary>AI call breakdown</summary>
            <table class="aicat-table">
              <thead>
                <tr><th>Call</th><th>Model</th><th>Packages in call</th><th>Allocated cost</th><th>Tokens</th><th>Source</th></tr>
              </thead>
              <tbody>
                <tr v-for="u in pkg.ai_usages" :key="u.aicat_ai_usage_id">
                  <td>#{{ u.aicat_ai_usage_id }} ({{ u.created_on }})</td>
                  <td>{{ u.model || '' }}</td>
                  <td>{{ u.package_count }}</td>
                  <td>{{ formatCost(u.allocated_cost, u.currency) }}</td>
                  <td>{{ formatTokens(u.allocated_total_tokens) }}</td>
                  <td>{{ u.cost_source || '' }}</td>
                </tr>
              </tbody>
            </table>
          </details>
        </template>
        <p v-else class="aicat-hint">No AI usage recorded for this package yet.</p>
      </div>

      <div class="aicat-detail-section">
        <h3>Details</h3>
        <div class="aicat-form-grid">
          <label for="d-itemtype">Item type</label>
          <select id="d-itemtype" v-model="edit.itemtype">
            <option value="">(not specified)</option>
            <option v-for="it in itemtypes" :key="it.value" :value="it.value">
              {{ it.value }}{{ it.label && it.label !== it.value ? ` — ${it.label}` : '' }}
            </option>
            <option v-if="edit.itemtype && !itemtypes.some((it) => it.value === edit.itemtype)" :value="edit.itemtype">
              {{ edit.itemtype }}
            </option>
          </select>
          <label for="d-desc">Description</label>
          <textarea id="d-desc" v-model="edit.description" rows="3"></textarea>
          <label for="d-format">MARC format</label>
          <input id="d-format" v-model="edit.marc_format" type="text" />
          <label for="d-encoding">MARC serialization</label>
          <input id="d-encoding" v-model="edit.marc_encoding" type="text" />
          <label for="d-prompt">Prompt template</label>
          <select id="d-prompt" v-model="edit.prompt_code">
            <option value="">(plugin default)</option>
            <option v-for="p in prompts" :key="p.prompt_code" :value="p.prompt_code">
              {{ p.prompt_code }} — {{ p.title }}
            </option>
            <option v-if="edit.prompt_code && !prompts.some((p) => p.prompt_code === edit.prompt_code)" :value="edit.prompt_code">
              {{ edit.prompt_code }}
            </option>
          </select>
        </div>
        <div class="aicat-actions">
          <button type="button" class="btn btn-default btn-sm" :disabled="saving" @click="save">Save details</button>
        </div>
      </div>

      <div v-if="pkg.images && pkg.images.length" class="aicat-detail-section">
        <h3>Images</h3>
        <p class="aicat-hint">Click an image to view it full size.</p>
        <div class="aicat-images-grid">
          <figure
            v-for="im in pkg.images"
            :key="im.aicat_image_id"
            class="aicat-image-card aicat-image-clickable"
            role="button"
            tabindex="0"
            :title="`View ${partLabel(meta, im.part)} full size`"
            @click="openImage(im)"
            @keydown.enter="openImage(im)"
            @keydown.space.prevent="openImage(im)"
          >
            <img :src="imageUrl(packageId, im.aicat_image_id)" :alt="partLabel(meta, im.part)" />
            <figcaption>{{ partLabel(meta, im.part) }}</figcaption>
          </figure>
        </div>
      </div>

      <div class="aicat-detail-section">
        <h3>Report</h3>
        <template v-if="pkg.report">
          <p>
            Report #{{ pkg.report.aicat_report_id }} ·
            Status: {{ pkg.report.status }}
            <span v-if="pkg.report.biblionumber">
              · biblionumber
              <a :href="`/cgi-bin/koha/catalogue/detail.pl?biblionumber=${pkg.report.biblionumber}`" target="_blank" rel="noopener">{{ pkg.report.biblionumber }}</a>
            </span>
          </p>
          <template v-if="pkg.report.ai_notes">
            <h4>AI notes</h4>
            <pre class="aicat-notes">{{ pkg.report.ai_notes }}</pre>
          </template>
          <template v-if="pkg.report.warnings">
            <h4>Warnings</h4>
            <pre class="aicat-notes">{{ pkg.report.warnings }}</pre>
          </template>
          <div class="aicat-marc-compare">
            <div class="aicat-marc-compare-col">
              <h4>MARCXML</h4>
              <pre v-if="pkg.report.marcxml" class="aicat-notes aicat-marcxml">{{ pkg.report.marcxml }}</pre>
              <p v-else class="aicat-hint">No MARCXML available for this report.</p>
            </div>
            <div class="aicat-marc-compare-col">
              <h4>MARC card</h4>
              <p v-if="marcCardState.loading">Loading MARC card&hellip;</p>
              <p v-else-if="marcCardState.error" class="aicat-flash err">{{ marcCardState.error }}</p>
              <div v-else-if="marcCardState.html" class="aicat-marc-card-content" v-html="marcCardState.html"></div>
              <p v-else class="aicat-hint">MARC card not available.</p>
            </div>
          </div>
          <div v-if="!pkg.report.biblionumber" class="aicat-actions">
            <button type="button" class="btn btn-primary btn-sm" :disabled="busy" @click="importReport(pkg.report.aicat_report_id)">
              Import into catalogue
            </button>
          </div>
          <div v-if="pkg.report.biblionumber && pkg.images && pkg.images.length" class="aicat-actions">
            <button type="button" class="btn btn-default btn-sm" :disabled="coverImageBusy" @click="attachKohaCoverImage">
              Use as Koha cover image
            </button>
          </div>
        </template>
        <p v-else class="aicat-hint">No report yet — the background job has not finished cataloguing this package.</p>
      </div>

      <div class="aicat-actions">
        <button type="button" class="btn btn-default btn-sm" :disabled="busy" @click="retry">Retry</button>
        <button type="button" class="btn btn-danger btn-sm" :disabled="busy" @click="remove">Delete</button>
      </div>
    </template>

    <Modal
      :open="Boolean(imageModal)"
      :title="imageModal ? imageModal.title : 'Image'"
      dialog-class="modal-xl"
      @close="imageModal = null"
    >
      <div v-if="imageModal" class="aicat-image-modal-content">
        <img :src="imageModal.url" :alt="imageModal.alt" class="aicat-image-fullsize" />
        <p class="aicat-hint">
          <a :href="imageModal.url" target="_blank" rel="noopener">Open image in new tab</a>
        </p>
      </div>
    </Modal>

  </section>
</template>
