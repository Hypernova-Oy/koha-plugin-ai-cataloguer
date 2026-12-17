<script setup>
import { inject, onMounted, reactive, ref } from 'vue'
import { api } from '../api'

const notify = inject('notify')
const reloadMeta = inject('reloadMeta')

const form = reactive({
  ai_base_url: '',
  ai_api_key: '',
  ai_model: '',
  ai_batch_size: 10,
  ai_image_max_width: 640,
  ai_image_max_height: 480,
  ai_cost_currency: '',
  ai_price_cache_hit: '',
  ai_price_cache_miss: '',
  ai_price_output: '',
})
const loading = ref(true)
const saving = ref(false)

async function load() {
  loading.value = true
  try {
    Object.assign(form, await api('/config'))
  } catch (e) {
    notify(`Load configuration failed: ${e.message}`, false)
  } finally {
    loading.value = false
  }
}

async function save() {
  saving.value = true
  try {
    const body = {
      ai_base_url: form.ai_base_url,
      ai_api_key: form.ai_api_key,
      ai_model: form.ai_model,
      ai_batch_size: form.ai_batch_size,
      ai_image_max_width: form.ai_image_max_width,
      ai_image_max_height: form.ai_image_max_height,
      ai_cost_currency: form.ai_cost_currency,
      ai_price_cache_hit: form.ai_price_cache_hit,
      ai_price_cache_miss: form.ai_price_cache_miss,
      ai_price_output: form.ai_price_output,
    }
    Object.assign(form, await api('/config', { method: 'PUT', body }))
    notify('Configuration saved.')
  } catch (e) {
    notify(`Save failed: ${e.message}`, false)
  } finally {
    saving.value = false
  }
}

async function resyncItemtypes() {
  try {
    const result = await api('/itemtypes/resync', { method: 'POST' })
    notify(`Item types resynchronised (${result.count} row(s) processed).`)
    await reloadMeta()
  } catch (e) {
    notify(`Resync failed: ${e.message}`, false)
  }
}

onMounted(load)
</script>

<template>
  <section>
    <h2>AI configuration</h2>
    <p v-if="loading">Loading…</p>
    <template v-else>
      <div class="aicat-form-grid">
        <label for="c-base">AI base URL</label>
        <div>
          <input id="c-base" v-model="form.ai_base_url" type="text" placeholder="https://api.mistral.ai/v1" />
          <div class="aicat-hint">e.g. https://api.mistral.ai/v1 or https://api.deepseek.com</div>
        </div>
        <label for="c-key">AI API key</label>
        <input id="c-key" v-model="form.ai_api_key" type="password" autocomplete="off" />
        <label for="c-model">AI model</label>
        <input id="c-model" v-model="form.ai_model" type="text" placeholder="e.g. pixtral-12b-2409" />
        <label for="c-batch">AI cataloguing batch size</label>
        <input id="c-batch" v-model.number="form.ai_batch_size" type="number" min="1" />
        <label for="c-w">Max image width</label>
        <input id="c-w" v-model.number="form.ai_image_max_width" type="number" min="1" />
        <label for="c-h">Max image height</label>
        <input id="c-h" v-model.number="form.ai_image_max_height" type="number" min="1" />
        <label for="c-currency">AI cost currency</label>
        <div>
          <input id="c-currency" v-model.trim="form.ai_cost_currency" type="text" maxlength="3" placeholder="e.g. USD" />
          <div class="aicat-hint">Optional 3-letter code. Leave empty to use the currency exposed by the AI API (preferring Koha's base currency), falling back to Koha's base currency.</div>
        </div>
        <label for="c-price-hit">Price / 1M cached input tokens</label>
        <input id="c-price-hit" v-model="form.ai_price_cache_hit" type="text" inputmode="decimal" placeholder="built-in model pricing" />
        <label for="c-price-miss">Price / 1M input tokens (cache miss)</label>
        <input id="c-price-miss" v-model="form.ai_price_cache_miss" type="text" inputmode="decimal" placeholder="built-in model pricing" />
        <label for="c-price-out">Price / 1M output tokens</label>
        <input id="c-price-out" v-model="form.ai_price_output" type="text" inputmode="decimal" placeholder="built-in model pricing" />
      </div>
      <p class="aicat-hint">Prices are per 1,000,000 tokens. If left empty, built-in published pricing for known DeepSeek models is used (including peak/off-peak rates).</p>
      <div class="aicat-actions">
        <button type="button" class="btn btn-primary" :disabled="saving" @click="save">Save configuration</button>
        <button type="button" class="btn btn-default" @click="resyncItemtypes">Resync item types</button>
      </div>
    </template>
  </section>
</template>
