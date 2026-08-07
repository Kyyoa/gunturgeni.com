const SUPABASE_URL = 'https://tagnxfoyijureaqaxwef.supabase.co'
const SUPABASE_ANON_KEY = 'sb_publishable_gM9kANOpIAjAlwjaVwAk7g_l_FWWrV4'

const headers = { 'apikey': SUPABASE_ANON_KEY, 'Content-Type': 'application/json' }

async function api(url, opts = {}) {
  let token = localStorage.getItem('access_token')
  const h = { ...headers, ...opts.headers }
  if (token) h['Authorization'] = 'Bearer ' + token
  const r = await fetch(SUPABASE_URL + url, { ...opts, headers: h })
  if (r.status === 401 || r.status === 406) {
    const refreshed = await refreshSession()
    if (refreshed) {
      token = localStorage.getItem('access_token')
      h['Authorization'] = 'Bearer ' + token
      const r2 = await fetch(SUPABASE_URL + url, { ...opts, headers: h })
      if (!r2.ok) { const e = await r2.text(); throw new Error(e) }
      return r2.headers.get('content-type')?.includes('json') ? r2.json() : r2.text()
    }
    signOut()
    throw new Error('Sesi habis, silakan login ulang')
  }
  if (!r.ok) { const e = await r.text(); throw new Error(e) }
  return r.headers.get('content-type')?.includes('json') ? r.json() : r.text()
}

async function signIn(email, pass) {
  const r = await fetch(SUPABASE_URL + '/auth/v1/token?grant_type=password', {
    method: 'POST',
    headers: { ...headers, 'Authorization': 'Bearer ' + SUPABASE_ANON_KEY },
    body: JSON.stringify({ email, password: pass })
  })
  if (!r.ok) throw new Error('Login gagal')
  const d = await r.json()
  localStorage.setItem('access_token', d.access_token)
  localStorage.setItem('refresh_token', d.refresh_token)
  localStorage.setItem('user', JSON.stringify(d.user))
  return d
}

async function signOut() {
  localStorage.removeItem('access_token')
  localStorage.removeItem('refresh_token')
  localStorage.removeItem('user')
  localStorage.removeItem('role')
  window.location.href = 'login.html'
}

function getUser() {
  const u = localStorage.getItem('user')
  return u ? JSON.parse(u) : null
}

async function refreshSession() {
  const rt = localStorage.getItem('refresh_token')
  if (!rt) return null
  try {
    const r = await fetch(SUPABASE_URL + '/auth/v1/token?grant_type=refresh_token', {
      method: 'POST',
      headers: { ...headers, 'Authorization': 'Bearer ' + SUPABASE_ANON_KEY },
      body: JSON.stringify({ refresh_token: rt })
    })
    if (!r.ok) throw new Error('refresh failed')
    const d = await r.json()
    localStorage.setItem('access_token', d.access_token)
    localStorage.setItem('refresh_token', d.refresh_token)
    return d
  } catch { return null }
}

async function checkAuth() {
  const token = localStorage.getItem('access_token')
  if (!token) { window.location.href = 'login.html'; return null }
  const u = getUser()
  let role = localStorage.getItem('role')
  if (!role) {
    try {
      const p = await api('/rest/v1/profiles?select=role,full_name&id=eq.' + u.id)
      role = p[0]?.role || 'admin'
      localStorage.setItem('role', role)
      localStorage.setItem('full_name', p[0]?.full_name || u.email)
    } catch {
      await refreshSession()
      window.location.href = 'login.html'
      return null
    }
  }
  return { ...u, role, full_name: localStorage.getItem('full_name') }
}

// Save/restore scroll position across pages
;(function(){
  const key = 'sp_' + (window.location.pathname.split('/').pop() || 'index')
  const saved = sessionStorage.getItem(key)
  if (saved) requestAnimationFrame(() => window.scrollTo(0, +saved))
  window.addEventListener('beforeunload', () => sessionStorage.setItem(key, window.scrollY))
})()
