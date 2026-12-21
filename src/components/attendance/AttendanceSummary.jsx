import { useNavigate } from 'react-router-dom'
import { Clock } from 'lucide-react'
import { useClockStaff, useAttendanceRange, useApprovedLeave, dayStatus, lagosDate } from '../../hooks/useAttendance'

// CEO home: today's attendance at a glance
export function AttendanceSummary() {
  const navigate = useNavigate()
  const today = lagosDate()
  const staffQ = useClockStaff()
  const recQ = useAttendanceRange(today, today)
  const leaveQ = useApprovedLeave(today, today)
  const staff = staffQ.data || []
  if (!staff.length || recQ.data == null) return null
  const counts = {}
  for (const s of staff) {
    const st = dayStatus(s, today, recQ.data.find(r => r.staff_id === s.id) || null, leaveQ.data || [])
    counts[st] = (counts[st] || 0) + 1
  }
  const inNow = (counts.present || 0) + (counts.excused || 0) + (counts.day_off_worked || 0) + (counts.late || 0)
  return (
    <button onClick={() => navigate('/settings/attendance')}
      className="w-full text-left bg-white border border-gray-100 rounded-2xl p-4 flex items-center gap-3 active:scale-[0.99]">
      <div className="w-10 h-10 rounded-xl bg-yellow-50 text-yellow-700 flex items-center justify-center shrink-0"><Clock size={20} /></div>
      <div className="flex-1 min-w-0">
        <p className="text-sm font-semibold text-gray-900">Attendance today</p>
        <p className="text-xs text-gray-500">
          {inNow} in{counts.late ? <> · <span className="text-red-600 font-semibold">{counts.late} late</span></> : ''}
          {counts.absent ? <> · <span className="text-red-800 font-semibold">{counts.absent} absent</span></> : ''}
          {counts.not_yet ? ` · ${counts.not_yet} not in yet` : ''}
          {counts.on_leave ? ` · ${counts.on_leave} on leave` : ''}
        </p>
      </div>
    </button>
  )
}
