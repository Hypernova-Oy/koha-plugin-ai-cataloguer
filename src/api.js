const mount = document.getElementById('app')
export const apiBase = mount?.dataset.api || '/api/v1/contrib/aicataloguer'

export async function api(path, opts = {}) {
  const headers = { Accept: 'application/json', ...(opts.headers || {}) }
  let body = opts.body
  if (body && typeof body !== 'string' && !(body instanceof FormData)) {
    headers['Content-Type'] = 'application/json'
    body = JSON.stringify(body)
  }
  const res = await fetch(apiBase + path, { ...opts, headers, body })
  const text = await res.text()
  let data = null
  if (text) {
    try {
      data = JSON.parse(text)
    } catch (e) {
      data = { raw: text }
    }
  }
  if (!res.ok) {
    let detail = `HTTP ${res.status}`
    if (data) {
      if (data.error) detail = typeof data.error === 'string' ? data.error : JSON.stringify(data.error)
      else if (data.errors) detail = JSON.stringify(data.errors)
    }
    throw new Error(detail)
  }
  return data
}

export function imageUrl(packageId, imageId) {
  return `${apiBase}/prompt-packages/${packageId}/images/${imageId}`
}

export function readFileAsDataUrl(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(reader.result)
    reader.onerror = () => reject(new Error(`Could not read ${file.name}`))
    reader.readAsDataURL(file)
  })
}

export function dataUrlBase64(dataUrl) {
  const comma = dataUrl.indexOf(',')
  return comma >= 0 ? dataUrl.slice(comma + 1) : dataUrl
}

export function partLabel(meta, value) {
  if (!value) return '(unlabelled)'
  const found = (meta?.parts || []).find((p) => p.value === value || p.label === value)
  return found ? found.label : value
}

export function formatCost(amount, currency) {
  if (amount === null || amount === undefined || amount === '') return 'n/a'
  const n = Number(amount)
  if (!Number.isFinite(n)) return 'n/a'
  const digits = n !== 0 && Math.abs(n) < 0.000001 ? 8 : 6
  return `${n.toFixed(digits)}${currency ? ' ' + currency : ''}`
}

export function formatTokens(n) {
  return Number(n || 0).toLocaleString()
}
