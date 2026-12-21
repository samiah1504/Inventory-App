import { useState } from 'react'
import { Button } from '../ui/Button'
import { useSaveClockSettings, useClockLocations, DAY_NAMES, fmtHM, lagosDate } from '../../hooks/useAttendance'

// CEO: switch clock-in on/off for one person and set their working time
export function ClockSettingsPanel({ staff }) {
  const save = useSaveClockSettings()
  const { data: locations } = useClockLocations()
  const init = () => ({
    clock_in_required: !!staff.clock_in_required,
    work_start: (staff.work_start || '08:00').slice(0, 5),
    work_end: (staff.work_end || '17:00').slice(0, 5),
    work_days: Array.isArray(staff.work_days) && staff.work_days.length ? staff.work_days : [1, 2, 3, 4, 5, 6],
    clock_grace_minutes: staff.clock_grace_minutes ?? 30,
    clock_location_ids: Array.isArray(staff.clock_location_ids) ? staff.clock_location_ids : [],
  })
  const [f, setF] = useState(init)
  const [dirty, setDirty] = useState(false)
  const set = (patch) => { setF(x => ({ ...x, ...patch })); setDirty(true) }
  const toggleDay = (d) => set({ work_days: f.work_days.includes(d) ? f.work_days.filter(x => x !== d) : [...f.work_days, d].sort() })
  const toggleLoc = (id) => set({ clock_location_ids: f.clock_location_ids.includes(id) ? f.clock_location_ids.filter(x => x !== id) : [...f.clock_location_ids, id] })
  const valid = f.work_start < f.work_end && f.work_days.length > 0

  const fieldsFor = (x) => {
    // Attendance counts from the day clock-in is first switched on
    const since = x.clock_in_required && (!staff.clock_in_required || !staff.clock_in_since)
      ? { clock_in_since: lagosDate() } : {}
    return { ...x, ...since, work_start: `${x.work_start}:00`, work_end: `${x.work_end}:00` }
  }
  // The on/off switch saves straight away, so it can't be left unsaved
  const toggleOn = async () => {
    const next = { ...f, clock_in_required: !f.clock_in_required }
    if (next.clock_in_required && !(next.work_start < next.work_end && next.work_days.length)) { set(next); return }
    setF(next)
    try {
      await save.mutateAsync({ staff_id: staff.id, fields: fieldsFor(next) })
      setDirty(false)
    } catch { setF(f) }
  }

  return (
    <div className="bg-white rounded-2xl p-4 border border-gray-100">
      <div className="flex items-start justify-between gap-3">
        <div>
          <p className="text-xs font-semibold text-gray-400 uppercase tracking-wide">Clock-in & working hours</p>
          <p className="text-[11px] text-gray-400 mt-0.5">Clock-in needs the phone at the warehouse and a live photo of it.</p>
          <p className={`text-[11px] font-semibold mt-1 ${f.clock_in_required ? 'text-green-700' : 'text-gray-400'}`}>
            {save.isPending ? 'Saving…' : f.clock_in_required ? 'On — the Clock in card shows on their Home screen' : 'Off'}
          </p>
        </div>
        <button onClick={toggleOn} disabled={save.isPending} role="switch" aria-checked={f.clock_in_required}
          className={`shrink-0 w-11 h-6 rounded-full relative transition-colors ${f.clock_in_required ? 'bg-yellow-400' : 'bg-gray-200'}`}>
          <span className={`absolute top-0.5 w-5 h-5 rounded-full bg-white shadow transition-all ${f.clock_in_required ? 'left-[22px]' : 'left-0.5'}`} />
        </button>
      </div>

      {f.clock_in_required && (
        <div className="mt-3 space-y-3">
          <div className="grid grid-cols-3 gap-2">
            <label className="text-xs text-gray-600">Starts
              <input type="time" value={f.work_start} onChange={e => set({ work_start: e.target.value })}
                className="mt-1 w-full border border-gray-200 rounded-lg px-2 py-2 text-sm" /></label>
            <label className="text-xs text-gray-600">Ends
              <input type="time" value={f.work_end} onChange={e => set({ work_end: e.target.value })}
                className="mt-1 w-full border border-gray-200 rounded-lg px-2 py-2 text-sm" /></label>
            <label className="text-xs text-gray-600">Grace (min)
              <input type="number" min="0" max="180" value={f.clock_grace_minutes} onChange={e => set({ clock_grace_minutes: Math.max(0, Number(e.target.value) || 0) })}
                className="mt-1 w-full border border-gray-200 rounded-lg px-2 py-2 text-sm" /></label>
          </div>
          <div>
            <p className="text-xs text-gray-600 mb-1">Working days</p>
            <div className="flex gap-1">
              {DAY_NAMES.map((d, i) => (
                <button key={d} onClick={() => toggleDay(i + 1)}
                  className={`flex-1 py-1.5 rounded-lg text-xs font-semibold border ${f.work_days.includes(i + 1) ? 'border-yellow-400 bg-yellow-50 text-gray-900' : 'border-gray-200 text-gray-400'}`}>{d}</button>
              ))}
            </div>
          </div>
          <div>
            <p className="text-xs text-gray-600 mb-1">Can clock in at</p>
            {(locations || []).length === 0 ? (
              <p className="text-xs text-amber-700">No warehouse has a clock-in location yet — set one in Settings → Warehouses.</p>
            ) : (
              <div className="space-y-1">
                {(locations || []).map(w => {
                  const on = f.clock_location_ids.length === 0 || f.clock_location_ids.includes(w.id)
                  return (
                    <button key={w.id} onClick={() => toggleLoc(w.id)}
                      className={`w-full flex justify-between px-3 py-1.5 rounded-lg border text-xs ${f.clock_location_ids.includes(w.id) ? 'border-yellow-400 bg-yellow-50' : 'border-gray-200'}`}>
                      <span>{w.name} · {w.state}</span><span className="text-gray-400">{on ? (f.clock_location_ids.length ? 'Yes' : 'Any') : 'No'}</span>
                    </button>
                  )
                })}
                <p className="text-[11px] text-gray-400">Tick none = any warehouse with a location.</p>
              </div>
            )}
          </div>
          <p className="text-xs text-gray-500">Late after {fmtHM(addMin(f.work_start, f.clock_grace_minutes))}.</p>
        </div>
      )}

      {dirty && (
        <Button className="w-full mt-3" size="sm" loading={save.isPending} disabled={f.clock_in_required && !valid}
          onClick={async () => {
            try {
              await save.mutateAsync({ staff_id: staff.id, fields: fieldsFor(f) })
              setDirty(false)
            } catch { /* toast */ }
          }}>
          {f.clock_in_required && !valid ? 'End time must be after start, with at least one day' : 'Save hours & days'}
        </Button>
      )}
    </div>
  )
}

function addMin(t, mins) {
  const [h, m] = String(t || '08:00').split(':').map(Number)
  const total = h * 60 + m + (Number(mins) || 0)
  return `${String(Math.floor(total / 60) % 24).padStart(2, '0')}:${String(total % 60).padStart(2, '0')}`
}
