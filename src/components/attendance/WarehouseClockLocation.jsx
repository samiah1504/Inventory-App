import { useState } from 'react'
import { MapPin, Map } from 'lucide-react'
import { useSaveWarehouseLocation, getPosition } from '../../hooks/useAttendance'
import { useAppStore } from '../../stores/appStore'
import { WarehouseLocationPicker } from './WarehouseLocationPicker'

// CEO: the warehouse's clock-in point — set it on a map / from a Google
// Maps link or Plus Code from anywhere, or from where you are standing
export function WarehouseClockLocation({ warehouse: w }) {
  const save = useSaveWarehouseLocation()
  const { showToast } = useAppStore()
  const [busy, setBusy] = useState(false)
  const [picking, setPicking] = useState(false)
  const set = w.latitude != null && w.longitude != null

  async function useHere() {
    if (set && !window.confirm(`Replace ${w.name}'s clock-in location with where you are standing now?`)) return
    setBusy(true)
    try {
      const p = await getPosition()
      if (p.accuracy > 100) {
        showToast(`Location only accurate to ±${Math.round(p.accuracy)} m — step outside or near a window, or use Set on map`, 'error', 7000)
        return
      }
      await save.mutateAsync({ id: w.id, latitude: p.latitude, longitude: p.longitude, clock_radius_m: w.clock_radius_m || 200 })
    } catch (e) {
      if (e?.message) showToast(e.message, 'error', 6000)
    } finally { setBusy(false) }
  }

  return (
    <div className="mt-3 rounded-xl bg-gray-50 p-3">
      <p className="text-xs font-semibold text-gray-700 flex items-center gap-1.5"><MapPin size={13} />Clock-in location</p>
      {set ? (
        <p className="text-[11px] text-gray-500 mt-0.5">
          Set · staff must be within {w.clock_radius_m || 200} m ·{' '}
          <a className="text-blue-700 font-semibold" href={`https://www.google.com/maps?q=${w.latitude},${w.longitude}`} target="_blank" rel="noreferrer">view on map</a>
        </p>
      ) : (
        <p className="text-[11px] text-amber-700 mt-0.5">Not set — staff can't clock in here until it is.</p>
      )}
      <div className="flex gap-2 mt-2">
        <button onClick={() => setPicking(true)}
          className="flex-1 inline-flex items-center justify-center gap-1.5 px-3 py-2 rounded-lg bg-gray-900 text-white text-xs font-semibold">
          <Map size={14} />{set ? 'Change on map' : 'Set on map'}
        </button>
        <button onClick={useHere} disabled={busy || save.isPending}
          className="flex-1 px-3 py-2 rounded-lg bg-white border border-gray-200 text-xs font-semibold text-gray-800 disabled:opacity-50">
          {busy ? 'Locating…' : "I'm at this warehouse"}
        </button>
      </div>
      {picking && <WarehouseLocationPicker warehouse={w} onClose={() => setPicking(false)} />}
    </div>
  )
}
