<script setup>
import { onBeforeUnmount, onMounted, watch } from 'vue'

const props = defineProps({
  open: { type: Boolean, default: false },
  title: { type: String, default: '' },
  dialogClass: { type: String, default: '' },
})
const emit = defineEmits(['close'])

function onKeydown(event) {
  if (props.open && event.key === 'Escape') emit('close')
}

watch(
  () => props.open,
  (open) => {
    document.body.classList.toggle('modal-open', Boolean(open))
  },
  { immediate: true },
)

onMounted(() => window.addEventListener('keydown', onKeydown))
onBeforeUnmount(() => {
  window.removeEventListener('keydown', onKeydown)
  document.body.classList.remove('modal-open')
})
</script>

<template>
  <Teleport to="body">
    <div
      v-if="open"
      class="modal fade show aicat-modal-overlay"
      style="display: block"
      tabindex="-1"
      role="dialog"
      aria-modal="true"
      :aria-label="title"
      @mousedown.self="emit('close')"
    >
      <div class="modal-dialog" :class="dialogClass" role="document">
        <div class="modal-content">
          <div class="modal-header">
            <h1 class="modal-title h5">{{ title }}</h1>
            <button type="button" class="btn-close" aria-label="Close" @click="emit('close')"></button>
          </div>
          <div class="modal-body">
            <slot />
          </div>
          <div class="modal-footer">
            <slot name="footer">
              <button type="button" class="btn btn-default" @click="emit('close')">Close</button>
            </slot>
          </div>
        </div>
      </div>
    </div>
    <div v-if="open" class="modal-backdrop fade show"></div>
  </Teleport>
</template>
