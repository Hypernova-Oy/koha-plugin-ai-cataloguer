<script setup>
import { computed, inject, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { api, dataUrlBase64, readFileAsDataUrl } from '../api'

const emit = defineEmits(['created'])
const meta = inject('meta')
const notify = inject('notify')

const form = reactive({
  itemtype: '',
  description: '',
  marc_format: '',
  marc_encoding: '',
  prompt_code: '',
})

const images = ref([])
const uploadPart = ref('')
const cameraPart = ref('')
const submitting = ref(false)
let imageSeq = 0

const parts = computed(() => {
  if (meta.value?.parts?.length) return meta.value.parts
  return [
    { value: 'Cover', label: 'Cover' },
    { value: 'Back cover', label: 'Back cover' },
    { value: 'Title page', label: 'Title page' },
    { value: 'Index page', label: 'Index page' },
    { value: 'Contents page', label: 'Contents page' },
  ]
})

const itemtypes = computed(() => meta.value?.itemtypes || [])
const prompts = computed(() => meta.value?.prompts || [])

watch(parts, (list) => {
  if (!uploadPart.value && list.length) uploadPart.value = list[0].value
  if (!cameraPart.value && list.length) cameraPart.value = list[0].value
}, { immediate: true })

watch(meta, (m) => {
  if (!form.marc_format) form.marc_format = m.marc_flavour || 'MARC21'
  if (!form.marc_encoding) form.marc_encoding = m.marc_encoding || 'MARCXML'
  if (!form.prompt_code) form.prompt_code = m.default_prompt_code || 'DEFAULT'
}, { immediate: true, deep: true })

function addImage({ part, filename, mimeType, dataUrl }) {
  images.value.push({
    id: ++imageSeq,
    part: part || parts.value[0]?.value || 'Cover',
    filename: filename || `image-${imageSeq}.jpg`,
    mime_type: mimeType || 'image/jpeg',
    data_base64: dataUrlBase64(dataUrl),
    previewUrl: dataUrl,
  })
}

async function onFilesSelected(event) {
  const files = Array.from(event.target.files || [])
  for (const file of files) {
    if (!['image/jpeg', 'image/png', 'image/gif'].includes(file.type)) {
      notify(`${file.name}: only JPEG, PNG and GIF images are accepted.`, false)
      continue
    }
    try {
      const dataUrl = await readFileAsDataUrl(file)
      addImage({ part: uploadPart.value, filename: file.name, mimeType: file.type, dataUrl })
    } catch (e) {
      notify(e.message, false)
    }
  }
  event.target.value = ''
}

function removeImage(id) {
  images.value = images.value.filter((image) => image.id !== id)
}

// --- Camera capture -------------------------------------------------------
const cameraActive = ref(false)
const cameraError = ref('')
const videoDevices = ref([])
const selectedDeviceId = ref('')
const videoEl = ref(null)
let stream = null

async function refreshDevices() {
  if (!navigator.mediaDevices?.enumerateDevices) return
  const all = await navigator.mediaDevices.enumerateDevices()
  videoDevices.value = all.filter((d) => d.kind === 'videoinput')
  if (!selectedDeviceId.value && videoDevices.value.length) {
    selectedDeviceId.value = videoDevices.value[0].deviceId
  }
}

function stopCamera() {
  if (stream) {
    stream.getTracks().forEach((track) => track.stop())
    stream = null
  }
  if (videoEl.value) videoEl.value.srcObject = null
  cameraActive.value = false
}

async function startCamera() {
  cameraError.value = ''
  if (!navigator.mediaDevices?.getUserMedia) {
    cameraError.value = 'Camera API is not available in this browser (HTTPS or localhost is required).'
    return
  }
  stopCamera()
  try {
    await refreshDevices()
    const constraints = { audio: false, video: selectedDeviceId.value ? { deviceId: { exact: selectedDeviceId.value } } : true }
    stream = await navigator.mediaDevices.getUserMedia(constraints)
    cameraActive.value = true
    await Promise.resolve()
    if (videoEl.value) {
      videoEl.value.srcObject = stream
      await videoEl.value.play().catch(() => {})
    }
    await refreshDevices()
  } catch (e) {
    cameraError.value = `Could not start camera: ${e.message || e}`
    stopCamera()
  }
}

async function switchCamera() {
  if (cameraActive.value) await startCamera()
}

function capturePhoto() {
  const video = videoEl.value
  if (!video || !video.videoWidth) {
    notify('Camera has no video frame yet.', false)
    return
  }
  const canvas = document.createElement('canvas')
  canvas.width = video.videoWidth
  canvas.height = video.videoHeight
  canvas.getContext('2d').drawImage(video, 0, 0, canvas.width, canvas.height)
  const dataUrl = canvas.toDataURL('image/jpeg', 0.92)
  addImage({
    part: cameraPart.value,
    filename: `camera-${Date.now()}.jpg`,
    mimeType: 'image/jpeg',
    dataUrl,
  })
  notify('Photo captured and added to the image set.')
}

onMounted(() => {
  if (navigator.mediaDevices?.addEventListener) {
    navigator.mediaDevices.addEventListener('devicechange', refreshDevices)
  }
})

onBeforeUnmount(() => {
  stopCamera()
  if (navigator.mediaDevices?.removeEventListener) {
    navigator.mediaDevices.removeEventListener('devicechange', refreshDevices)
  }
})

async function submit() {
  if (!images.value.length) {
    notify('Please add or capture at least one image.', false)
    return
  }
  if (submitting.value) return
  submitting.value = true
  try {
    const body = {
      images: images.value.map((image) => ({
        part: image.part,
        mime_type: image.mime_type,
        filename: image.filename,
        data_base64: image.data_base64,
      })),
    }
    if (form.itemtype) body.itemtype = form.itemtype
    if (form.description.trim()) body.description = form.description.trim()
    if (form.marc_format.trim()) body.marc_format = form.marc_format.trim()
    if (form.marc_encoding.trim()) body.marc_encoding = form.marc_encoding.trim()
    if (form.prompt_code) body.prompt_code = form.prompt_code

    const result = await api('/prompt-packages', { method: 'POST', body })
    images.value = []
    notify(`Package #${result.aicat_prompt_package_id} created, background job #${result.job_id} enqueued.`)
    emit('created', result)
  } catch (e) {
    notify(`Create failed: ${e.message}`, false)
  } finally {
    submitting.value = false
  }
}
</script>

<template>
  <section>
    <h2>Catalogue a piece of work</h2>
    <p class="aicat-hint">Capture or upload images of the work; the AI will produce an RDA MARC record and stage it for import.</p>

    <div class="aicat-form-grid">
      <label for="f-itemtype">Item type</label>
      <div>
        <select id="f-itemtype" v-model="form.itemtype">
          <option value="">(not specified)</option>
          <option v-for="it in itemtypes" :key="it.value" :value="it.value">
            {{ it.value }}{{ it.label && it.label !== it.value ? ` — ${it.label}` : '' }}
          </option>
        </select>
        <div class="aicat-hint">Options come from the <code>AICat-itemtypes</code> authorised value list.</div>
      </div>

      <label for="f-desc">Description</label>
      <textarea id="f-desc" v-model="form.description" rows="3" placeholder="Optional freeform description"></textarea>

      <label for="f-marc-format">MARC format / flavour</label>
      <input id="f-marc-format" v-model="form.marc_format" type="text" placeholder="e.g. MARC21" />

      <label for="f-marc-encoding">MARC serialization</label>
      <input id="f-marc-encoding" v-model="form.marc_encoding" type="text" placeholder="e.g. MARCXML" />

      <label for="f-prompt">Prompt template</label>
      <select id="f-prompt" v-model="form.prompt_code">
        <option value="">(plugin default)</option>
        <option v-for="p in prompts" :key="p.prompt_code" :value="p.prompt_code">
          {{ p.prompt_code }} — {{ p.title }}
        </option>
      </select>
    </div>

    <h3>Images</h3>
    <p class="aicat-hint">
      Assign a part/category to each image so the AI gets context. JPEG, PNG and GIF are accepted;
      images are downscaled to the configured maximum dimensions before storage.
    </p>

    <div class="aicat-actions">
      <label>
        Upload part:
        <select v-model="uploadPart">
          <option v-for="p in parts" :key="p.value" :value="p.value">{{ p.label }}</option>
        </select>
      </label>
      <input type="file" accept="image/jpeg,image/png,image/gif" multiple @change="onFilesSelected" />
    </div>

    <div class="aicat-camera">
      <h4>Camera capture</h4>
      <div class="aicat-actions">
        <label>
          Part:
          <select v-model="cameraPart">
            <option v-for="p in parts" :key="p.value" :value="p.value">{{ p.label }}</option>
          </select>
        </label>
        <label v-if="videoDevices.length > 1">
          Camera:
          <select v-model="selectedDeviceId" @change="switchCamera">
            <option v-for="(d, idx) in videoDevices" :key="d.deviceId" :value="d.deviceId">
              {{ d.label || `Camera ${idx + 1}` }}
            </option>
          </select>
        </label>
        <button v-if="!cameraActive" type="button" class="btn btn-default btn-sm" @click="startCamera">Start camera</button>
        <template v-else>
          <button type="button" class="btn btn-primary btn-sm" @click="capturePhoto">Capture photo</button>
          <button type="button" class="btn btn-default btn-sm" @click="stopCamera">Stop camera</button>
        </template>
      </div>
      <p v-if="cameraError" class="aicat-flash err">{{ cameraError }}</p>
      <div v-show="cameraActive" class="aicat-camera-preview">
        <video ref="videoEl" autoplay playsinline muted></video>
        <div class="aicat-hint">The captured image is added to the image set below and remains visible until submitted or removed.</div>
      </div>
    </div>

    <div v-if="images.length" class="aicat-images-grid">
      <div v-for="image in images" :key="image.id" class="aicat-image-card">
        <img :src="image.previewUrl" :alt="image.filename" />
        <select v-model="image.part" aria-label="Image part">
          <option v-for="p in parts" :key="p.value" :value="p.value">{{ p.label }}</option>
        </select>
        <div class="aicat-hint">{{ image.filename }}</div>
        <button type="button" class="btn btn-default btn-xs" @click="removeImage(image.id)">Remove</button>
      </div>
    </div>
    <p v-else class="aicat-hint">No images added yet.</p>

    <div class="aicat-actions">
      <button type="button" class="btn btn-primary" :disabled="submitting" @click="submit">
        {{ submitting ? 'Sending…' : 'Create & catalogue' }}
      </button>
    </div>
  </section>
</template>
