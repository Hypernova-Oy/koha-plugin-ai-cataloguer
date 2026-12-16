<script setup>
import { inject, onMounted, reactive, ref } from 'vue'
import { api } from '../api'

const notify = inject('notify')
const reloadMeta = inject('reloadMeta')

const prompts = ref([])
const selectedCode = ref('')
const isNew = ref(false)
const saving = ref(false)
const form = reactive({ prompt_code: '', title: '', prompt: '' })

async function load(selectCode) {
  try {
    prompts.value = await api('/prompts')
    const code = selectCode || selectedCode.value || prompts.value[0]?.prompt_code
    if (code && !isNew.value) selectPrompt(code)
    else if (!prompts.value.length) startNew()
  } catch (e) {
    notify(`Load prompts failed: ${e.message}`, false)
  }
}

function selectPrompt(code) {
  const p = prompts.value.find((x) => x.prompt_code === code)
  if (!p) return
  isNew.value = false
  selectedCode.value = code
  form.prompt_code = p.prompt_code
  form.title = p.title || ''
  form.prompt = p.prompt || ''
}

function startNew() {
  isNew.value = true
  selectedCode.value = ''
  form.prompt_code = ''
  form.title = ''
  form.prompt = ''
}

async function save() {
  if (!form.prompt_code || !form.prompt.trim()) {
    notify('Prompt code and prompt text are required.', false)
    return
  }
  saving.value = true
  try {
    await api('/prompts', { method: 'POST', body: { ...form } })
    notify(`Prompt ${form.prompt_code} saved.`)
    isNew.value = false
    selectedCode.value = form.prompt_code
    await load(form.prompt_code)
    await reloadMeta()
  } catch (e) {
    notify(`Save prompt failed: ${e.message}`, false)
  } finally {
    saving.value = false
  }
}

async function remove(code) {
  if (!window.confirm(`Delete prompt ${code}?`)) return
  try {
    await api(`/prompts/${encodeURIComponent(code)}`, { method: 'DELETE' })
    notify(`Prompt ${code} deleted.`)
    selectedCode.value = ''
    await load()
    await reloadMeta()
  } catch (e) {
    notify(`Delete prompt failed: ${e.message}`, false)
  }
}

onMounted(() => load())
</script>

<template>
  <section>
    <h2>Prompt templates</h2>
    <p class="aicat-hint">
      Placeholders use <code>&lt;&lt;PLACEHOLDER&gt;&gt;</code>:
      <code>&lt;&lt;AICat-itemtype&gt;&gt;</code>, <code>&lt;&lt;MARC-format&gt;&gt;</code>,
      <code>&lt;&lt;MARC-encoding&gt;&gt;</code>, <code>&lt;&lt;description&gt;&gt;</code>,
      <code>&lt;&lt;image-parts&gt;&gt;</code>.
    </p>
    <div class="aicat-prompt-editor">
      <div>
        <div class="aicat-actions">
          <button type="button" class="btn btn-default btn-sm" @click="startNew">New prompt</button>
        </div>
        <div class="aicat-prompt-list">
          <button
            v-for="p in prompts"
            :key="p.prompt_code"
            type="button"
            :class="{ active: !isNew && selectedCode === p.prompt_code }"
            @click="selectPrompt(p.prompt_code)"
          >
            <strong>{{ p.prompt_code }}</strong><br />
            <small>{{ p.title }}</small>
          </button>
        </div>
      </div>
      <div>
        <div class="aicat-form-grid">
          <label for="p-code">Code</label>
          <input id="p-code" v-model="form.prompt_code" type="text" :readonly="!isNew && form.prompt_code === 'DEFAULT'" placeholder="e.g. DEFAULT" />
          <label for="p-title">Title</label>
          <input id="p-title" v-model="form.title" type="text" />
          <label for="p-prompt">Prompt</label>
          <textarea id="p-prompt" v-model="form.prompt" rows="16"></textarea>
        </div>
        <div class="aicat-actions">
          <button type="button" class="btn btn-primary btn-sm" :disabled="saving" @click="save">Save prompt</button>
          <button
            v-if="!isNew && selectedCode && selectedCode !== 'DEFAULT'"
            type="button"
            class="btn btn-danger btn-sm"
            @click="remove(selectedCode)"
          >Delete prompt</button>
        </div>
      </div>
    </div>
  </section>
</template>
