import { useMemo, useState } from 'react'
import { Navigate, useNavigate } from 'react-router-dom'
import { ChevronLeft, ChevronRight, MapPin, Download, Clock } from 'lucide-react'
import { TopBar } from '../../components/layout/TopBar'
import { Modal } from '../../components/ui/Modal'
import { Button } from '../../components/ui/Button'
import { Input, Textarea } from '../../components/ui/Input'
import { SkeletonList } from '../../components/ui/Skeleton'
import { useAuthStore } from '../../stores/authStore'
import { useAppStore } from '../../stores/appStore'
import {
  useAttendanceRange, useClockStaff, useApprovedLeave, useCorrectAttendance, useClockLocations,
  dayStatus, lagosDate, fmtTime, fmtHM, fmtDuration,
} from '../../hooks/useAttendance'
import { exportCSV, exportXLSX, exportPDF } from '../../lib/reportExport'

const STATUS = {
  present:        { label: 'On time',        cls: 'bg-green-50 text-green-700' },
  late:           { label: 'Late',           cls: 'bg-red-50 text-red-700' },
  excused:        { label: 'Late — excused', cls: 'bg-amber-50 text-amber-700' },
  day_off_worked: { label: 'Worked day off', cls: 'bg-blue-50 text-blue-700' },
  not_yet:        { label: 'Not in yet',     cls: 'bg-gray-100 text-gray-600' },
  absent:         { label: 'Absent',         cls: 'bg-red-100 text-red-800' },
  on_leave:       { label: 'On leave',       cls: 'bg-purple-50 text-purple-700' },
  day_off:        { label: 'Day off',        cls: 'bg-gray-50 text-gray-500' },
  upcoming:       { label: '—',              cls: 'bg-gray-50 text-gray-400' },
  not_tracked:    { label: 'Not started',    cls: 'bg-gray-50 text-gray-400' },
}
const shiftDate = (d, n) => { const x = new Date(`${d}T12:00:00Z`); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10) }
const datesBetween = (a, b) => { const out = []; for (let d = a; d <= b; d = shiftDate(d, 1)) out.push(d); return out }
const niceDate = (d) => new Date(`${d}T12:00:00Z`).toLocaleDateString('en-NG', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' })

export function AttendancePage() {
  const { user } = useAuthStore()
  const navigate = useNavigate()
  const today = lagosDate()
  const [day, setDay] = useState(today)
  const [view, setView] = useState('day')
  const [from, setFrom] = useState(`${today.slice(0, 8)}01`)
  const [to, setTo] = useState(today)
  const [open, setOpen] = useState(null)

  const isCeo = ['ceo', 'super_admin'].includes(user?.role)
  const staffQ = useClockStaff()
  const locQ = useClockLocations()
  const rangeFrom = view === 'day' ? day : from
  const rangeTo = view === 'day' ? day : to
  const recQ = useAttendanceRange(rangeFrom, rangeTo)
  const leaveQ = useApprovedLeave(rangeFrom, rangeTo)
  if (!isCeo) return <Navigate to="/" replace />

  const staff = staffQ.data || []
  const records = recQ.data || []
  const leaves = leaveQ.data || []
  const notSetUp = staffQ.data === null || recQ.data === null

  return (
    <div className="flex flex-col h-full overflow-x-hidden w-full">
      <TopBar title="Attendance" subtitle="Staff clock-in" />
      <div className="flex-1 overflow-y-auto px-4 py-4 space-y-4">
        {notSetUp ? (
          <div className="bg-amber-50 border border-amber-200 rounded-2xl p-4 text-sm text-amber-800">
            <p className="font-semibold">Clock-in is not set up yet</p>
            <p className="mt-1">Run <span className="font-mono text-xs">supabase/attendance_v1.sql</span> in the Supabase SQL editor.</p>
          </div>
        ) : (
          <>
            {(staff.length === 0 || (locQ.data || []).length === 0) && (
              <div className="bg-blue-50 border border-blue-100 rounded-2xl p-4 text-sm text-gray-800 space-y-1.5">
                <p className="font-semibold">To start</p>
                {(locQ.data || []).length === 0 && (
                  <p>1. Go to <button className="underline font-semibold" onClick={() => navigate('/settings/warehouses')}>Warehouses</button>, stand at each warehouse and tap <b>Set clock-in location</b>.</p>
                )}
                {staff.length === 0 && (
                  <p>2. In <button className="underline font-semibold" onClick={() => navigate('/settings/staff')}>Staff Management</button>, open each person and switch on <b>Clock-in</b> with their working hours.</p>
                )}
              </div>
            )}

            <div className="flex rounded-xl bg-gray-100 p-1">
              {[['day', 'Daily board'], ['report', 'Report']].map(([k, l]) => (
                <button key={k} onClick={() => setView(k)}
                  className={`flex-1 py-2 rounded-lg text-sm font-semibold ${view === k ? 'bg-white text-gray-900 shadow-sm' : 'text-gray-500'}`}>{l}</button>
              ))}
            </div>

            {view === 'day'
              ? <DayBoard day={day} setDay={setDay} today={today} staff={staff} records={records} leaves={leaves} loading={recQ.isLoading || staffQ.isLoading} onOpen={setOpen} />
              : <Report from={from} to={to} setFrom={setFrom} setTo={setTo} staff={staff} records={records} leaves={leaves} loading={recQ.isLoading} onOpen={setOpen} />}
          </>
        )}
      </div>
      {open && <RecordModal record={open.record} staff={open.staff} day={open.day} onClose={() => setOpen(null)} />}
    </div>
  )
}

function DayBoard({ day, setDay, today, staff, records, leaves, loading, onOpen }) {
  const rows = staff.map(s => {
    const record = records.find(r => r.staff_id === s.id && r.work_date === day) || null
    return { s, record, status: dayStatus(s, day, record, leaves) }
  }).sort((a, b) => order(a.status) - order(b.status) || a.s.name.localeCompare(b.s.name))
  // Records for people no longer on clock-in still show
  const extra = records.filter(r => r.work_date === day && !staff.some(s => s.id === r.staff_id))
  const counts = rows.reduce((m, r) => { m[r.status] = (m[r.status] || 0) + 1; return m }, {})

  return (
    <div className="space-y-3">
      <div className="flex items-center justify-between bg-white border border-gray-100 rounded-2xl px-2 py-2">
        <button onClick={() => setDay(shiftDate(day, -1))} className="p-2 text-gray-600" aria-label="Previous day"><ChevronLeft size={18} /></button>
        <div className="text-center">
          <p className="text-sm font-semibold text-gray-900">{day === today ? 'Today' : niceDate(day)}</p>
          {day === today && <p className="text-[11px] text-gray-400">{niceDate(day)}</p>}
        </div>
        <button onClick={() => setDay(shiftDate(day, 1))} disabled={day >= today} className="p-2 text-gray-600 disabled:opacity-30" aria-label="Next day"><ChevronRight size={18} /></button>
      </div>
      <div className="grid grid-cols-4 gap-2 text-center">
        {[['In', (counts.present || 0) + (counts.excused || 0) + (counts.day_off_worked || 0), 'text-green-700'],
          ['Late', counts.late || 0, 'text-red-600'], ['Absent', counts.absent || 0, 'text-red-800'],
          ['Leave / off', (counts.on_leave || 0) + (counts.day_off || 0), 'text-gray-600']].map(([l, v, c]) => (
          <div key={l} className="bg-white border border-gray-100 rounded-xl py-2">
            <p className={`text-lg font-bold ${c}`}>{v}</p><p className="text-[11px] text-gray-500">{l}</p>
          </div>
        ))}
      </div>
      {loading ? <SkeletonList count={4} /> : rows.length + extra.length === 0 ? (
        <p className="text-sm text-gray-500 text-center py-8">No staff have clock-in switched on.</p>
      ) : (
        <div className="bg-white border border-gray-100 rounded-2xl divide-y divide-gray-50">
          {[...rows, ...extra.map(r => ({ s: { id: r.staff_id, name: r.staff_name }, record: r, status: dayStatus({}, day, r, []) }))].map(({ s, record, status }) => (
            <button key={s.id} onClick={() => onOpen({ record, staff: s, day })}
              className="w-full text-left px-4 py-3 flex items-center gap-3 active:bg-gray-50">
              {record?.in_photo_url
                ? <img src={record.in_photo_url} alt="" className="w-11 h-11 rounded-lg object-cover bg-gray-100 shrink-0" loading="lazy" />
                : <div className="w-11 h-11 rounded-lg bg-gray-100 shrink-0 flex items-center justify-center text-gray-400"><Clock size={16} /></div>}
              <div className="flex-1 min-w-0">
                <p className="text-sm font-semibold text-gray-900 truncate">{s.name}</p>
                <p className="text-xs text-gray-500 truncate">
                  {record
                    ? `${fmtTime(record.clock_in_at)} – ${record.clock_out_at ? fmtTime(record.clock_out_at) : 'still in'} · ${record.in_warehouse_name || ''}`
                    : s.work_start ? `Starts ${fmtHM(s.work_start)}` : ''}
                </p>
              </div>
              <span className={`text-[11px] font-semibold px-2 py-0.5 rounded-full shrink-0 ${STATUS[status]?.cls}`}>
                {STATUS[status]?.label}{status === 'late' && record ? ` ${record.late_minutes}m` : ''}
              </span>
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
const order = (st) => ['absent', 'late', 'not_yet', 'excused', 'present', 'day_off_worked', 'on_leave', 'day_off', 'upcoming', 'not_tracked'].indexOf(st)

function Report({ from, to, setFrom, setTo, staff, records, leaves, loading, onOpen }) {
  const { showToast } = useAppStore()
  const days = useMemo(() => datesBetween(from, to > lagosDate() ? lagosDate() : to), [from, to])
  const summary = useMemo(() => staff.map(s => {
    const c = { present: 0, late: 0, excused: 0, absent: 0, on_leave: 0, day_off_worked: 0, minutes: 0, lateMin: 0, earlyMin: 0, scheduled: 0 }
    for (const d of days) {
      const record = records.find(r => r.staff_id === s.id && r.work_date === d) || null
      const st = dayStatus(s, d, record, leaves)
      if (st in c) c[st]++
      if (!['day_off', 'upcoming', 'day_off_worked', 'not_tracked'].includes(st)) c.scheduled++
      if (record) { c.minutes += record.worked_minutes || 0; c.lateMin += record.status === 'late' ? record.late_minutes || 0 : 0; c.earlyMin += record.early_leave_minutes || 0 }
    }
    return { s, ...c }
  }).sort((a, b) => a.s.name.localeCompare(b.s.name)), [staff, days, records, leaves])

  function download(fmt) {
    const sections = [
      { title: 'Attendance summary', rows: summary.map(r => ({
        Staff: r.s.name, Role: (r.s.role || '').replace(/_/g, ' '), Hours: `${fmtHM(r.s.work_start)}–${fmtHM(r.s.work_end)}`,
        'Working days': r.scheduled, 'On time': r.present, Late: r.late, Excused: r.excused, Absent: r.absent,
        'On leave': r.on_leave, 'Worked day off': r.day_off_worked, 'Late minutes': r.lateMin,
        'Left early (min)': r.earlyMin, 'Hours worked': Number((r.minutes / 60).toFixed(1)),
      })) },
      { title: 'Daily records', rows: records.slice().sort((a, b) => a.work_date.localeCompare(b.work_date) || (a.staff_name || '').localeCompare(b.staff_name || '')).map(r => ({
        Date: r.work_date, Staff: r.staff_name || '', 'Clock in': fmtTime(r.clock_in_at), 'Clock out': r.clock_out_at ? fmtTime(r.clock_out_at) : '',
        Status: (STATUS[r.status === 'on_time' ? 'present' : r.status === 'non_working_day' ? 'day_off_worked' : r.status]?.label) || r.status,
        'Late (min)': r.late_minutes || 0, 'Left early (min)': r.early_leave_minutes || 0,
        Worked: r.worked_minutes != null ? fmtDuration(r.worked_minutes) : '', Warehouse: r.in_warehouse_name || '',
        'Distance (m)': r.in_distance_m != null ? Math.round(r.in_distance_m) : '', Photo: r.in_photo_url || '',
        Note: r.correction_note || '',
      })) },
    ]
    if (!sections.some(sec => sec.rows.length)) { showToast('Nothing to download for these dates', 'info'); return }
    const report = { title: 'Attendance report', subtitle: `${from} to ${to}`, sections }
    const name = `attendance-${from}-to-${to}`
    if (fmt === 'csv') exportCSV(report, `${name}.csv`)
    else if (fmt === 'xlsx') exportXLSX(report, `${name}.xlsx`)
    else exportPDF(report, `${name}.pdf`)
  }

  return (
    <div className="space-y-3">
      <div className="grid grid-cols-2 gap-2">
        <Input label="From" type="date" value={from} max={to} onChange={e => setFrom(e.target.value)} />
        <Input label="To" type="date" value={to} min={from} onChange={e => setTo(e.target.value)} />
      </div>
      <div className="flex gap-2">
        {[['xlsx', 'Excel'], ['csv', 'CSV'], ['pdf', 'PDF']].map(([f, l]) => (
          <button key={f} onClick={() => download(f)}
            className="flex-1 inline-flex items-center justify-center gap-1.5 py-2 rounded-xl border border-gray-200 bg-white text-sm font-medium text-gray-700"><Download size={14} />{l}</button>
        ))}
      </div>
      {loading ? <SkeletonList count={4} /> : summary.length === 0 ? (
        <p className="text-sm text-gray-500 text-center py-8">No staff have clock-in switched on.</p>
      ) : summary.map(r => (
        <div key={r.s.id} className="bg-white border border-gray-100 rounded-2xl p-4">
          <div className="flex items-center justify-between gap-2">
            <p className="text-sm font-semibold text-gray-900">{r.s.name}</p>
            <p className="text-xs text-gray-500">{(r.minutes / 60).toFixed(1)} h worked</p>
          </div>
          <p className="text-[11px] text-gray-400">{fmtHM(r.s.work_start)} – {fmtHM(r.s.work_end)} · {r.scheduled} working day{r.scheduled === 1 ? '' : 's'}</p>
          <div className="mt-2 grid grid-cols-4 gap-2 text-center">
            {[['On time', r.present, 'text-green-700'], ['Late', r.late, 'text-red-600'], ['Absent', r.absent, 'text-red-800'], ['Leave', r.on_leave, 'text-purple-700']].map(([l, v, c]) => (
              <div key={l} className="bg-gray-50 rounded-lg py-1.5"><p className={`text-base font-bold ${c}`}>{v}</p><p className="text-[10px] text-gray-500">{l}</p></div>
            ))}
          </div>
          {(r.excused > 0 || r.lateMin > 0) && (
            <p className="text-[11px] text-gray-500 mt-2">{r.lateMin} min late in total{r.excused ? ` · ${r.excused} excused` : ''}{r.earlyMin ? ` · left early ${r.earlyMin} min` : ''}</p>
          )}
          <div className="mt-2 flex flex-wrap gap-1">
            {days.map(d => {
              const record = records.find(x => x.staff_id === r.s.id && x.work_date === d) || null
              const st = dayStatus(r.s, d, record, leaves)
              const dot = { present: 'bg-green-500', late: 'bg-red-500', excused: 'bg-amber-400', absent: 'bg-red-800', on_leave: 'bg-purple-400', day_off_worked: 'bg-blue-400' }[st] || 'bg-gray-200'
              return <button key={d} title={`${niceDate(d)}: ${STATUS[st]?.label}`} onClick={() => onOpen({ record, staff: r.s, day: d })}
                className={`w-3.5 h-3.5 rounded-sm ${dot}`} aria-label={`${d} ${STATUS[st]?.label}`} />
            })}
          </div>
        </div>
      ))}
      <p className="text-[11px] text-gray-400">Squares: one per day — green on time, red late, dark red absent, amber excused, purple leave, grey day off.</p>
    </div>
  )
}

function RecordModal({ record, staff, day, onClose }) {
  const correct = useCorrectAttendance()
  const [mode, setMode] = useState(null)
  const [note, setNote] = useState('')
  const [outAt, setOutAt] = useState(`${day}T${(staff?.work_end || '17:00').slice(0, 5)}`)
  const map = (lat, lng) => `https://www.google.com/maps?q=${lat},${lng}`

  async function save() {
    try {
      await correct.mutateAsync({
        id: record.id, action: mode, note,
        clockOutAt: mode === 'clock_out' ? new Date(`${outAt}:00+01:00`).toISOString() : null,
      })
      onClose()
    } catch { /* toast */ }
  }

  return (
    <Modal isOpen onClose={onClose} title={`${staff?.name || record?.staff_name || 'Staff'} · ${niceDate(day)}`}
      footer={mode ? (
        <div className="flex gap-3">
          <Button variant="secondary" onClick={() => setMode(null)} className="flex-1">Back</Button>
          <Button onClick={save} loading={correct.isPending} disabled={!note.trim()} className="flex-1">Save</Button>
        </div>
      ) : null}>
      {!record ? (
        <p className="text-sm text-gray-600">No clock-in recorded for this day.</p>
      ) : (
        <div className="space-y-3">
          {record.in_photo_url && <img src={record.in_photo_url} alt="Live warehouse photo at clock-in" className="w-full rounded-xl" />}
          <dl className="grid grid-cols-2 gap-x-4 gap-y-2 text-sm">
            <div><dt className="text-[11px] text-gray-400">Clock in</dt><dd className="font-semibold">{fmtTime(record.clock_in_at)}</dd></div>
            <div><dt className="text-[11px] text-gray-400">Clock out</dt><dd className="font-semibold">{record.clock_out_at ? fmtTime(record.clock_out_at) : 'Not clocked out'}</dd></div>
            <div><dt className="text-[11px] text-gray-400">Status</dt><dd>{record.status === 'late' ? `Late by ${record.late_minutes} min` : record.status === 'excused' ? 'Late — excused' : record.status === 'non_working_day' ? 'Worked a day off' : 'On time'}</dd></div>
            <div><dt className="text-[11px] text-gray-400">Worked</dt><dd>{fmtDuration(record.worked_minutes)}{record.early_leave_minutes ? ` · left ${record.early_leave_minutes} min early` : ''}</dd></div>
            <div><dt className="text-[11px] text-gray-400">Scheduled</dt><dd>{fmtHM(record.scheduled_start)} – {fmtHM(record.scheduled_end)}</dd></div>
            <div><dt className="text-[11px] text-gray-400">Where</dt><dd>{record.in_warehouse_name} · {Math.round(record.in_distance_m || 0)} m (±{Math.round(record.in_accuracy_m || 0)} m)</dd></div>
          </dl>
          <div className="flex gap-3 text-xs">
            <a href={map(record.in_lat, record.in_lng)} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 font-semibold text-blue-700"><MapPin size={13} />Clock-in on map</a>
            {record.out_lat != null && <a href={map(record.out_lat, record.out_lng)} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 font-semibold text-blue-700"><MapPin size={13} />Clock-out on map</a>}
          </div>
          {record.correction_note && <p className="text-xs text-gray-600 bg-gray-50 rounded-lg p-2">{record.correction_note} — {record.corrected_by_name}</p>}

          {!mode && (
            <div className="flex gap-2 pt-1">
              {record.status === 'late' && <Button variant="secondary" size="sm" className="flex-1" onClick={() => setMode('excuse')}>Excuse lateness</Button>}
              {!record.clock_out_at && <Button variant="secondary" size="sm" className="flex-1" onClick={() => setMode('clock_out')}>Record clock-out</Button>}
            </div>
          )}
          {mode === 'clock_out' && (
            <Input label="Clock-out time (Lagos)" type="datetime-local" value={outAt} onChange={e => setOutAt(e.target.value)} />
          )}
          {mode && <Textarea label="Reason" required rows={2} value={note} onChange={e => setNote(e.target.value)}
            placeholder={mode === 'excuse' ? 'e.g. Sent on an errand by the CEO' : 'e.g. Forgot to clock out — confirmed with supervisor'} />}
        </div>
      )}
    </Modal>
  )
}
