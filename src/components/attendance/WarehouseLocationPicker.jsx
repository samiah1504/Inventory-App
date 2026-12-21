import { useEffect, useRef, useState } from 'react'
import L from 'leaflet'
import 'leaflet/dist/leaflet.css'
import { Crosshair, Search } from 'lucide-react'
import { Modal } from '../ui/Modal'
import { Button } from '../ui/Button'
import { parseLocation } from '../../lib/geoParse'
import { getPosition, useSaveWarehouseLocation } from '../../hooks/useAttendance'

const NIGERIA = { lat: 9.08, lng: 8.68 }

// CEO: set a warehouse's clock-in point from anywhere — tap the map, or
// paste a Google Maps link, coordinates or a Plus Code
export function WarehouseLocationPicker({ warehouse: w, onClose }) {
  const save = useSaveWarehouseLocation()
  const hasPoint = w.latitude != null && w.longitude != null
  const [point, setPoint] = useState(hasPoint ? { lat: Number(w.latitude), lng: Number(w.longitude) } : null)
  const [radius, setRadius] = useState(w.clock_radius_m || 200)
  const [text, setText] = useState('')
  const [error, setError] = useState('')
  const [locating, setLocating] = useState(false)
  const boxRef = useRef(null)
  const mapRef = useRef(null)
  const layerRef = useRef({})

  // Create the map once
  useEffect(() => {
    if (!boxRef.current || mapRef.current) return
    const start = point || NIGERIA
    const map = L.map(boxRef.current, { zoomControl: true, attributionControl: true })
      .setView([start.lat, start.lng], point ? 17 : 6)
    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19,
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>',
    }).addTo(map)
    map.attributionControl.setPrefix('<a href="https://leafletjs.com">Leaflet</a>')
    map.on('click', (e) => { setPoint({ lat: e.latlng.lat, lng: e.latlng.lng }); setError('') })
    mapRef.current = map
    // The modal animates open; let the map measure its final size
    setTimeout(() => map.invalidateSize(), 250)
    return () => { map.remove(); mapRef.current = null }
  }, []) // eslint-disable-line react-hooks/exhaustive-deps

  // Draw the pin and the clock-in range
  useEffect(() => {
    const map = mapRef.current
    if (!map) return
    const { pin, ring } = layerRef.current
    pin?.remove(); ring?.remove()
    if (!point) return
    layerRef.current.ring = L.circle([point.lat, point.lng], {
      radius: Number(radius) || 200, color: '#D69E00', weight: 2, fillColor: '#D69E00', fillOpacity: 0.12,
    }).addTo(map)
    layerRef.current.pin = L.circleMarker([point.lat, point.lng], {
      radius: 8, color: '#ffffff', weight: 3, fillColor: '#2B1D18', fillOpacity: 1,
    }).addTo(map)
  }, [point, radius])

  function goTo(p, zoom = 17) {
    setPoint(p); setError('')
    mapRef.current?.setView([p.lat, p.lng], zoom)
  }

  function applyText() {
    try {
      const c = mapRef.current?.getCenter()
      goTo(parseLocation(text, c ? { lat: c.lat, lng: c.lng } : point))
    } catch (e) { setError(e.message) }
  }

  async function useHere() {
    setLocating(true); setError('')
    try {
      const p = await getPosition()
      goTo({ lat: p.latitude, lng: p.longitude })
      if (p.accuracy > 100) setError(`Your location is only accurate to ±${Math.round(p.accuracy)} m — check the pin is on the warehouse`)
    } catch (e) { setError(e.message) }
    setLocating(false)
  }

  async function submit() {
    if (!point) { setError('Tap the warehouse on the map, or paste its location first'); return }
    try {
      await save.mutateAsync({ id: w.id, latitude: point.lat, longitude: point.lng, clock_radius_m: Number(radius) || 200 })
      onClose()
    } catch { /* toast shown */ }
  }

  return (
    <Modal isOpen onClose={onClose} size="lg" title={`Clock-in location — ${w.name}`}
      footer={<div className="flex gap-3">
        <Button variant="secondary" onClick={onClose} className="flex-1">Cancel</Button>
        <Button onClick={submit} loading={save.isPending} disabled={!point} className="flex-1">Save location</Button>
      </div>}>
      <div className="space-y-3">
        <div>
          <p className="text-xs text-gray-600 mb-1.5">Paste a Google Maps link, coordinates or a Plus Code</p>
          <div className="flex gap-2">
            <input value={text} onChange={e => setText(e.target.value)} onKeyDown={e => { if (e.key === 'Enter') applyText() }}
              placeholder="e.g. 6.6018, 3.3515 or JC83+XQ Ikeja"
              className="flex-1 min-w-0 border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:border-yellow-500" />
            <button onClick={applyText} disabled={!text.trim()}
              className="shrink-0 px-3 rounded-xl bg-gray-900 text-white text-sm font-semibold disabled:opacity-40 inline-flex items-center gap-1.5">
              <Search size={15} />Find
            </button>
          </div>
        </div>

        <div className="relative">
          <div ref={boxRef} className="w-full h-72 rounded-xl overflow-hidden border border-gray-200 z-0" />
          <button onClick={useHere} disabled={locating}
            className="absolute right-2 bottom-2 z-[500] inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-white shadow border border-gray-200 text-xs font-semibold text-gray-800">
            <Crosshair size={14} />{locating ? 'Locating…' : 'Where I am'}
          </button>
        </div>
        <p className="text-[11px] text-gray-500">Tap the map to move the pin onto the warehouse entrance. The yellow circle is where staff can clock in.</p>

        {error && <p className="text-xs text-red-700 bg-red-50 rounded-lg p-2">{error}</p>}

        <div className="flex items-center justify-between gap-3">
          <label className="text-xs text-gray-600 flex items-center gap-1.5">Staff must be within
            <input type="number" min="50" max="2000" step="50" value={radius} onChange={e => setRadius(e.target.value)}
              className="w-20 border border-gray-200 rounded-lg px-2 py-1.5 text-sm" /> m</label>
          {point && (
            <a href={`https://www.google.com/maps?q=${point.lat},${point.lng}`} target="_blank" rel="noreferrer"
              className="text-xs font-semibold text-blue-700">Check in Google Maps</a>
          )}
        </div>
        {point && <p className="text-[11px] text-gray-400 font-mono">{point.lat.toFixed(6)}, {point.lng.toFixed(6)}</p>}
      </div>
    </Modal>
  )
}
