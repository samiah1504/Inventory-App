// ═══════════════════════════════════════════════════════════════════
// Turn what a person pastes into a GPS point:
//   • coordinates            "6.6018, 3.3515"
//   • a Google Maps link     …/@6.6018,3.3515,17z  ·  ?q=6.6018,3.3515
//                            …!3d6.6018!4d3.3515  ·  /search/6.6018,+3.3515
//   • a Plus Code            "6FR5JC83+XQ" (full) or "JC83+XQ Ikeja" (short:
//                            worked out relative to where the map is)
// Returns { lat, lng } or throws an Error with a plain explanation.
// ═══════════════════════════════════════════════════════════════════

const valid = (lat, lng) => Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180

export function parseLocation(text, reference) {
  const s = String(text || '').trim()
  if (!s) throw new Error('Paste a Google Maps link, coordinates or a Plus Code')

  // Shortened share links can't be opened from inside the app
  if (/maps\.app\.goo\.gl|goo\.gl\/maps/i.test(s)) {
    throw new Error('That is a short share link. In Google Maps, press and hold the spot and copy the numbers it shows (e.g. 6.6018, 3.3515), or open the link in a browser and copy the full address bar link')
  }

  // Google Maps link forms
  const patterns = [
    /!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/,                 // place data (most precise)
    /@(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/,                  // map view
    /[?&](?:q|query|ll|center|destination)=(-?\d+(?:\.\d+)?)(?:,|%2C)\s*\+?(-?\d+(?:\.\d+)?)/i,
    /\/(?:search|place|dir)\/(-?\d+(?:\.\d+)?),\s*\+?(-?\d+(?:\.\d+)?)/,
  ]
  for (const re of patterns) {
    const m = s.match(re)
    if (m) {
      const lat = Number(m[1]), lng = Number(m[2])
      if (valid(lat, lng)) return { lat, lng }
    }
  }

  // Plain coordinates "6.6018, 3.3515" (also "6.6018 3.3515")
  const c = s.match(/^\s*(-?\d{1,2}(?:\.\d+)?)\s*[, ]\s*(-?\d{1,3}(?:\.\d+)?)\s*$/)
  if (c) {
    const lat = Number(c[1]), lng = Number(c[2])
    if (valid(lat, lng)) return { lat, lng }
    throw new Error('Those numbers are not a valid location')
  }

  // Plus Code (anything after the code, like a town name, is ignored)
  const pc = s.toUpperCase().match(/([23456789CFGHJMPQRVWX0]{2,8}\+[23456789CFGHJMPQRVWX]{0,7})/)
  if (pc) return decodePlusCode(pc[1], reference)

  throw new Error('Could not read a location from that. Paste a Google Maps link, coordinates like 6.6018, 3.3515, or a Plus Code like JC83+XQ')
}

// ─── Open Location Code (Plus Codes) ───────────────────────────────────
const ALPHABET = '23456789CFGHJMPQRVWX'
const PAIR_RES = [20, 1, 0.05, 0.0025, 0.000125]

function encodePairs(lat, lng, length) {
  let la = Math.min(Math.max(lat, -90), 90 - 1e-10) + 90
  let ln = (((lng + 180) % 360) + 360) % 360
  let out = ''
  for (let i = 0; i < length / 2; i++) {
    const r = PAIR_RES[i]
    const dl = Math.floor(la / r), dg = Math.floor(ln / r)
    la -= dl * r; ln -= dg * r
    out += ALPHABET[dl] + ALPHABET[dg]
  }
  return out
}

function decodeFull(code) {
  const clean = code.replace('+', '').replace(/0+$/, '')
  let lat = -90, lng = -180, latSize = 20, lngSize = 20
  for (let i = 0; i < Math.min(clean.length, 10); i += 2) {
    const r = PAIR_RES[i / 2]
    const a = ALPHABET.indexOf(clean[i]), b = ALPHABET.indexOf(clean[i + 1] ?? '2')
    if (a < 0 || b < 0) throw new Error('That Plus Code has a letter that does not belong in one')
    lat += a * r; lng += b * r; latSize = r; lngSize = r
  }
  // Grid refinement beyond 10 characters
  for (let i = 10; i < clean.length; i++) {
    const d = ALPHABET.indexOf(clean[i])
    if (d < 0) throw new Error('That Plus Code has a letter that does not belong in one')
    latSize /= 5; lngSize /= 4
    lat += Math.floor(d / 4) * latSize
    lng += (d % 4) * lngSize
  }
  return { lat: lat + latSize / 2, lng: lng + lngSize / 2 }
}

export function decodePlusCode(code, reference) {
  const c = code.toUpperCase()
  const plus = c.indexOf('+')
  if (plus === 8) return decodeFull(c)
  if (plus < 2 || plus > 8 || plus % 2 !== 0) throw new Error('That Plus Code is not complete')
  // Short code: borrow the first digits from where the map is looking
  if (!reference) throw new Error('Move the map to the warehouse\'s area first, then paste the short Plus Code')
  const padLen = 8 - plus
  const resolution = Math.pow(20, 2 - padLen / 2)
  const half = resolution / 2
  const full = encodePairs(reference.lat, reference.lng, padLen) + c
  let { lat, lng } = decodeFull(full)
  if (reference.lat + half < lat && lat - resolution >= -90) lat -= resolution
  else if (reference.lat - half > lat && lat + resolution <= 90) lat += resolution
  if (reference.lng + half < lng) lng -= resolution
  else if (reference.lng - half > lng) lng += resolution
  return { lat, lng }
}

// Used by tests: full 10-character code for a point
export function encodePlusCode(lat, lng) {
  const s = encodePairs(lat, lng, 10)
  return `${s.slice(0, 8)}+${s.slice(8)}`
}
