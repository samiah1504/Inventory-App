// ═══════════════════════════════════════════════════════════════════
// Nigerian time (West Africa Time, UTC+1, no daylight saving).
// Every "today", "this week", "this month" and every date/time shown in
// the app goes through here, so it is the same on every phone whatever
// time zone the phone is set to.
// ═══════════════════════════════════════════════════════════════════

export const TZ = 'Africa/Lagos'
const OFFSET = '+01:00'

// Difference between the phone's clock and the real time (ms). Set by
// syncServerClock() so a phone with a wrong clock still shows and uses
// the right time.
let skewMs = 0
export const nowMs = () => Date.now() + skewMs
export const now = () => new Date(nowMs())

const parts = (d) => {
  const o = {}
  for (const p of new Intl.DateTimeFormat('en-GB', {
    timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false, weekday: 'short',
  }).formatToParts(d)) o[p.type] = p.value
  if (o.hour === '24') o.hour = '00'
  return o
}

// YYYY-MM-DD in Lagos for a Date (default: now)
export function lagosDate(d = now()) {
  const p = parts(d)
  return `${p.year}-${p.month}-${p.day}`
}
export const lagosToday = () => lagosDate()

// 'YYYY-MM-DDTHH:mm' in Lagos — the value a datetime-local input expects
export function lagosInputValue(d = now()) {
  const p = parts(d)
  return `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}`
}
// A datetime-local value typed as Lagos time → ISO timestamp
export function fromLagosInput(v) {
  if (!v) return null
  const d = new Date(`${v.length === 16 ? `${v}:00` : v}${OFFSET}`)
  return isNaN(d) ? null : d.toISOString()
}

export const lagosHour = (d = now()) => Number(parts(d).hour)
// 0 Sun … 6 Sat, in Lagos
export const lagosDow = (d = now()) => ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(parts(d).weekday)

// Date arithmetic on YYYY-MM-DD strings (calendar days, no time zone drift)
export function addDays(dateStr, n) {
  const x = new Date(`${dateStr}T12:00:00Z`)
  x.setUTCDate(x.getUTCDate() + n)
  return x.toISOString().slice(0, 10)
}
// Monday of the Lagos week containing dateStr
export function weekStartOf(dateStr = lagosToday()) {
  const dow = new Date(`${dateStr}T12:00:00Z`).getUTCDay()
  return addDays(dateStr, -((dow + 6) % 7))
}
export const monthStartOf = (dateStr = lagosToday()) => `${dateStr.slice(0, 8)}01`
export function lastDayOfMonth(dateStr) {
  const [y, m] = dateStr.split('-').map(Number)
  const x = new Date(Date.UTC(y, m, 0, 12))
  return x.toISOString().slice(0, 10)
}

// Display helpers (always Lagos time)
export const fmtLagos = (value, opts) => {
  if (!value) return ''
  const d = value instanceof Date ? value : new Date(value)
  if (isNaN(d)) return ''
  return d.toLocaleString('en-NG', { timeZone: TZ, ...opts })
}

// Read the real time from the web server (same site, so the Date header
// is readable) and remember how far off this phone's clock is.
export async function syncServerClock() {
  try {
    const t0 = Date.now()
    const res = await fetch(`/?clock=${t0}`, { method: 'HEAD', cache: 'no-store' })
    const t1 = Date.now()
    const header = res.headers.get('date')
    if (!header) return
    const server = Date.parse(header)
    if (isNaN(server)) return
    // The header has whole seconds; only correct clocks that are clearly off
    const diff = server + 500 - (t0 + t1) / 2
    skewMs = Math.abs(diff) > 60_000 ? diff : 0
  } catch { /* offline — keep the phone's clock */ }
}
export const clockSkewMs = () => skewMs
