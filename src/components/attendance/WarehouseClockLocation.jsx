import { useState } from 'react'
import { MapPin } from 'lucide-react'
import { useSaveWarehouseLocation, getPosition } from '../../hooks/useAttendance'
import { useAppStore } from '../../stores/appStore'

// CEO: stand at the warehouse and save its position for staff clock-in
export function WarehouseClockLocation({ warehouse: w }) {
  const save = useSaveWarehouseLocation()
  const { showToast } = useAppStore()
  const [busy, setBusy] = useState(false)
  const [radius, setRadius] = useState(w.clock_radius_m || 200)
  const set = w.latitude != null && w.longitude != null

  async function useHere() {
    if (set && !window.confirm(`Replace ${w.name}'s clock-in location with where you are standing now?`)) return
    setBusy(true)
    try {
      const p = await getPosition()
      if (p.accuracy > 100) {
        showToast(`Location only accurate to ±${Math.round(p.accuracy)} m — step outside or near a window and try again`, 'error', 7000)
        return
      }
      await save.mutateAsync({ id: w.id, latitude: p.latitude, longitude: p.longitude, clock_radius_m: Number(radius) || 200 })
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
      <div className="flex gap-2 mt-2 items-center">
        <label className="text-[11px] text-gray-500 flex items-center gap-1">Within
          <input type="number" min="50" max="2000" step="50" value={radius} onChange={e => setRadius(e.target.value)}
            className="w-16 border border-gray-200 rounded-lg px-1.5 py-1 text-xs bg-white" /> m</label>
        {set && Number(radius) !== (w.clock_radius_m || 200) && (
          <button onClick={() => save.mutate({ id: w.id, latitude: w.latitude, longitude: w.longitude, clock_radius_m: Number(radius) || 200 })}
            className="text-[11px] font-semibold text-gray-700 underline">Save distance</button>
        )}
        <button onClick={useHere} disabled={busy || save.isPending}
          className="ml-auto px-3 py-1.5 rounded-lg bg-white border border-gray-200 text-xs font-semibold text-gray-800 disabled:opacity-50">
          {busy ? 'Locating…' : set ? 'Reset to where I am' : 'Set to where I am now'}
        </button>
      </div>
    </div>
  )
}
