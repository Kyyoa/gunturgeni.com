// Guntur Geni Fitness Center — Supabase Client
const SUPABASE_URL = 'https://tagnxfoyijureaqaxwef.supabase.co'
const SUPABASE_ANON_KEY = 'sb_publishable_gM9kANOpIAjAlwjaVwAk7g_l_FWWrV4'

const headers = {
  'apikey': SUPABASE_ANON_KEY,
  'Authorization': 'Bearer ' + SUPABASE_ANON_KEY,
  'Content-Type': 'application/json',
}

async function api(url, opts = {}) {
  const token = localStorage.getItem('access_token')
  const h = { ...headers, ...opts.headers }
  if (token) h['Authorization'] = 'Bearer ' + token
  const r = await fetch(SUPABASE_URL + url, { ...opts, headers: h })
  if (!r.ok) { const e = await r.text(); throw new Error(e) }
  return r.headers.get('content-type')?.includes('json') ? r.json() : r.text()
}

async function loadPrices() {
  try {
    const plans = await api('/rest/v1/membership_plans?select=name,price&order=price')
    document.querySelectorAll('[data-plan]').forEach(el => {
      const name = el.dataset.plan
      const plan = plans.find(p => p.name === name)
      if (plan) el.textContent = 'Rp ' + plan.price.toLocaleString()
    })
  } catch(e) { console.warn('Price load skipped:', e.message) }
}

async function loadTrainers() {
  try {
    const trainers = await api('/rest/v1/trainers?select=name,specialization&order=name')
    const cards = document.querySelectorAll('.ts-item, .team-item, .single-trainer')
    if (!cards.length || !trainers.length) return
    const names = cards.length
    
    trainers.forEach((t, i) => {
      if (cards[i]) {
        const nameEl = cards[i].querySelector('h4, h5')
        const specEl = cards[i].querySelector('span')
        if (nameEl && i < names) nameEl.textContent = t.name
        if (specEl && i < names) specEl.textContent = t.specialization || 'Trainer'
      }
    })
  } catch(e) { /* template fallback */ }
}

document.addEventListener('DOMContentLoaded', () => {
  loadPrices()
  loadTrainers()
})
