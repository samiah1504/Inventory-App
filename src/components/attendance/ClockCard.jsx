import { useState } from 'react'
import { Clock, LogIn, LogOut } from 'lucide-react'
import { useMyClockSettings, useMyAttendance, fmtTime, fmtHM, fmtDuration, isoDow, lagosDate, DAY_NAMES } from '../../hooks/useAttendance'
import { ClockModal } from './ClockModal'
import { useAuthStore } from '../../stores/authStore'

// Home-screen card for staff the CEO has switched clock-in on for
export function ClockCard() {
  const { data: settings } = useMyClockSettings()
  const { data: mine } = useMyAttendance()
  const [action, setAction] = useState(null)
  const preview = useAuthStore(st => !!st.user?._preview)
  // "Viewing as" another role uses the CEO's own account, which has no
  // clock-in — show what staff see here instead of nothing
  if (preview && !settings?.clock_in_required) return <PreviewClockCard />
  if (!settings?.clock_in_required || mine === null) return null

  const today = mine?.today
  const open = mine?.open
  const days = settings.work_days?.length ? settings.work_days : [1, 2, 3, 4, 5, 6]
  const workingToday = days.includes(isoDow(lagosDate()))
  const grace = settings.clock_grace_minutes ?? 30
  const statusLabel = (r) => r.status === 'late' ? `Late by ${r.late_minutes} min`
    : r.status === 'excused' ? 'Late — excused' : r.status === 'non_working_day' ? 'Day off (worked)' : 'On time'

  return (
    <div className="bg-white rounded-2xl border border-gray-100 p-4 shadow-sm">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="text-xs font-semibold text-gray-400 uppercase tracking-wide flex items-center gap-1.5"><Clock size={13} />Clock-in</p>
          {open ? (
            <>
              <p className="text-sm font-semibold text-gray-900 mt-1">Clocked in at {fmtTime(open.clock_in_at)}</p>
              <p className={`text-xs mt-0.5 ${open.status === 'late' ? 'text-red-600' : 'text-green-700'}`}>
                {statusLabel(open)} · {open.in_warehouse_name}{open.work_date !== lagosDate() ? ` · since ${open.work_date}` : ''}
              </p>
            </>
          ) : today ? (
            <>
              <p className="text-sm font-semibold text-gray-900 mt-1">Done for today</p>
              <p className="text-xs text-gray-500 mt-0.5">{fmtTime(today.clock_in_at)} – {fmtTime(today.clock_out_at)} · {fmtDuration(today.worked_minutes)} · {statusLabel(today)}</p>
            </>
          ) : (
            <>
              <p className="text-sm font-semibold text-gray-900 mt-1">{workingToday ? 'Not clocked in yet' : 'Day off today'}</p>
              <p className="text-xs text-gray-500 mt-0.5">
                Hours {fmtHM(settings.work_start)} – {fmtHM(settings.work_end)} · late after {fmtHM(addMin(settings.work_start, grace))}
                {' · '}{days.map(d => DAY_NAMES[d - 1]).join(', ')}
              </p>
            </>
          )}
        </div>
        {open ? (
          <button onClick={() => setAction('out')}
            className="shrink-0 inline-flex items-center gap-1.5 px-4 py-2.5 rounded-xl bg-gray-900 text-white text-sm font-semibold active:scale-95">
            <LogOut size={16} />Clock out
          </button>
        ) : !today && (
          <button onClick={() => setAction('in')}
            className="shrink-0 inline-flex items-center gap-1.5 px-4 py-2.5 rounded-xl bg-yellow-400 text-gray-900 text-sm font-semibold active:scale-95">
            <LogIn size={16} />Clock in
          </button>
        )}
      </div>
      {action && <ClockModal action={action} settings={settings} onClose={() => setAction(null)} />}
    </div>
  )
}

function addMin(t, mins) {
  if (!t) return null
  const [h, m] = String(t).split(':').map(Number)
  const total = h * 60 + m + mins
  return `${String(Math.floor(total / 60) % 24).padStart(2, '0')}:${String(total % 60).padStart(2, '0')}`
}

function PreviewClockCard() {
  return (
    <div className="bg-white rounded-2xl border border-dashed border-yellow-400 p-4 shadow-sm">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="text-xs font-semibold text-gray-400 uppercase tracking-wide flex items-center gap-1.5"><Clock size={13} />Clock-in</p>
          <p className="text-sm font-semibold text-gray-900 mt-1">Not clocked in yet</p>
          <p className="text-xs text-gray-500 mt-0.5">Hours 8:00am – 5:00pm · late after 8:30am · Mon, Tue, Wed, Thu, Fri, Sat</p>
        </div>
        <span className="shrink-0 inline-flex items-center gap-1.5 px-4 py-2.5 rounded-xl bg-yellow-400/50 text-gray-700 text-sm font-semibold">
          <LogIn size={16} />Clock in
        </span>
      </div>
      <p className="mt-3 text-[11px] text-yellow-800 bg-yellow-50 rounded-lg px-2.5 py-1.5">
        Preview — staff you switch clock-in on for see this card here, with their own hours.
        Turn it on in Settings → Staff → (person) → Clock-in.
      </p>
    </div>
  )
}
