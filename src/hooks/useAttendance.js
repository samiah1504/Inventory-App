import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query'
import { supabase } from '../lib/supabase'
import { useAuthStore } from '../stores/authStore'
import { useAppStore } from '../stores/appStore'

// ═══════════════════════════════════════════════════════════════════
// Staff clock-in / clock-out. The time and the distance check happen in
// the database (attendance_clock); the app only reads attendance.
// ═══════════════════════════════════════════════════════════════════

export const TZ = 'Africa/Lagos'
export const DAY_NAMES = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] // 1..7

// YYYY-MM-DD for "now" (or a Date) in Lagos
export function lagosDate(d = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' }).format(d)
}
// Minutes since midnight in Lagos
export function lagosMinutes(d = new Date()) {
  const [h, m] = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hour12: false }).format(d).split(':')
  return Number(h) * 60 + Number(m)
}
// ISO weekday 1..7 of a YYYY-MM-DD date
export function isoDow(dateStr) {
  const d = new Date(`${dateStr}T12:00:00Z`).getUTCDay()
  return d === 0 ? 7 : d
}
export const timeToMin = (t) => { if (!t) return null; const [h, m] = String(t).split(':'); return Number(h) * 60 + Number(m) }
export const fmtTime = (iso) => iso ? new Date(iso).toLocaleTimeString('en-NG', { timeZone: TZ, hour: 'numeric', minute: '2-digit' }) : '—'
export const fmtHM = (t) => { // '08:30:00' → 8:30am
  const m = timeToMin(t); if (m == null) return '—'
  const h = Math.floor(m / 60), mm = String(m % 60).padStart(2, '0')
  return `${h % 12 || 12}:${mm}${h < 12 ? 'am' : 'pm'}`
}
export const fmtDuration = (mins) => mins == null ? '—' : `${Math.floor(mins / 60)}h ${String(mins % 60).padStart(2, '0')}m`

export function distanceM(lat1, lng1, lat2, lng2) {
  const r = (x) => x * Math.PI / 180
  const a = Math.sin(r(lat2 - lat1) / 2) ** 2 + Math.cos(r(lat1)) * Math.cos(r(lat2)) * Math.sin(r(lng2 - lng1) / 2) ** 2
  return 2 * 6371000 * Math.asin(Math.sqrt(a))
}

const notMigrated = (e) => /attendance|clock_in_required|latitude|does not exist|schema cache/i.test(e?.message || '')

// My own clock-in rules (read fresh, so CEO changes apply immediately)
export function useMyClockSettings() {
  const { user } = useAuthStore()
  return useQuery({
    queryKey: ['clock_settings', user?.id],
    enabled: !!user?.id,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('staff_users')
        .select('id, name, clock_in_required, work_start, work_end, work_days, clock_grace_minutes, clock_location_ids')
        .eq('id', user.id).maybeSingle()
      if (error) return null
      return data
    },
    staleTime: 60000,
  })
}

// Today's record, or a shift still open from an earlier day
export function useMyAttendance() {
  const { user } = useAuthStore()
  return useQuery({
    queryKey: ['attendance', 'me', user?.id],
    enabled: !!user?.id,
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('attendance').select('*')
        .eq('staff_id', user.id).order('work_date', { ascending: false }).limit(2)
      if (error) return null
      const today = lagosDate()
      const rows = data || []
      return {
        today: rows.find(r => r.work_date === today) || null,
        open: rows.find(r => r.clock_in_at && !r.clock_out_at) || null,
      }
    },
    staleTime: 30000,
    refetchInterval: 60000,
  })
}

// Warehouses with a clock-in location set
export function useClockLocations() {
  return useQuery({
    queryKey: ['clock_locations'],
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('warehouses')
        .select('id, name, state, latitude, longitude, clock_radius_m, is_active')
      if (error) return []
      return (data || []).filter(w => w.is_active !== false && w.latitude != null && w.longitude != null)
    },
    staleTime: 300000,
  })
}

// Clock in (with live photo) or out
export function useClock() {
  const queryClient = useQueryClient()
  const { showToast } = useAppStore()
  const { user } = useAuthStore()
  return useMutation({
    mutationFn: async ({ action, position, photo }) => {
      let photoUrl = null
      if (action === 'in') {
        if (!photo) throw new Error('Take a live photo of the warehouse first')
        const path = `${user.id}/${lagosDate()}-${crypto.randomUUID()}.jpg`
        const { error: upErr } = await supabase.storage.from('attendance')
          .upload(path, photo, { contentType: 'image/jpeg', upsert: false })
        if (upErr) {
          if (/bucket|not found/i.test(upErr.message || '')) throw new Error('Photo storage is not set up — run supabase/attendance_v1.sql')
          throw new Error(`Photo upload failed: ${upErr.message}`)
        }
        photoUrl = supabase.storage.from('attendance').getPublicUrl(path).data.publicUrl
      }
      const { data, error } = await supabase.rpc('attendance_clock', {
        p_staff_id: user.id, p_action: action,
        p_lat: position.latitude, p_lng: position.longitude, p_accuracy: position.accuracy ?? null,
        p_photo_url: photoUrl,
      })
      if (error) {
        if (/attendance_clock/.test(error.message || '') && /find|exist/i.test(error.message || '')) {
          throw new Error('Clock-in is not set up — run supabase/attendance_v1.sql')
        }
        throw new Error(error.message)
      }
      return data
    },
    onSuccess: (row, { action }) => {
      queryClient.invalidateQueries({ queryKey: ['attendance'] })
      const label = row?.status === 'late' ? ` — late by ${row.late_minutes} min` : row?.status === 'on_time' ? ' — on time' : ''
      showToast(action === 'in' ? `Clocked in${label}` : 'Clocked out', action === 'in' && row?.status === 'late' ? 'warning' : 'success', 5000)
    },
    onError: (err) => showToast(err.message, 'error', 8000),
  })
}

// ─── CEO ────────────────────────────────────────────────────────────────

export function useAttendanceRange(from, to) {
  return useQuery({
    queryKey: ['attendance', 'range', from, to],
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('attendance').select('*')
        .gte('work_date', from).lte('work_date', to).order('work_date', { ascending: false })
      if (error) { if (notMigrated(error)) return null; throw error }
      return data || []
    },
    staleTime: 20000,
    refetchInterval: 60000,
  })
}

// Everyone who must clock in
export function useClockStaff() {
  return useQuery({
    queryKey: ['clock_staff'],
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('staff_users')
        .select('id, name, role, staff_code, is_active, is_deleted, clock_in_required, work_start, work_end, work_days, clock_grace_minutes, clock_location_ids, clock_in_since')
        .eq('clock_in_required', true)
      if (error) { if (notMigrated(error)) return null; throw error }
      return (data || []).filter(s => s.is_active !== false && !s.is_deleted)
    },
    staleTime: 60000,
  })
}

export function useApprovedLeave(from, to) {
  return useQuery({
    queryKey: ['attendance_leave', from, to],
    retry: false,
    queryFn: async () => {
      const { data, error } = await supabase.from('staff_leave')
        .select('staff_id, leave_type, start_date, end_date, status')
        .eq('status', 'approved').lte('start_date', to).gte('end_date', from)
      if (error) return []
      return data || []
    },
    staleTime: 60000,
  })
}

export function useCorrectAttendance() {
  const queryClient = useQueryClient()
  const { showToast } = useAppStore()
  const { user } = useAuthStore()
  return useMutation({
    mutationFn: async ({ id, action, note, clockOutAt }) => {
      const { data, error } = await supabase.rpc('attendance_correct', {
        p_attendance_id: id, p_by_staff_id: user.id, p_action: action, p_note: note,
        p_clock_out_at: clockOutAt || null,
      })
      if (error) throw new Error(error.message)
      return data
    },
    onSuccess: () => { queryClient.invalidateQueries({ queryKey: ['attendance'] }); showToast('Attendance updated', 'success') },
    onError: (err) => showToast(err.message, 'error', 6000),
  })
}

export function useSaveClockSettings() {
  const queryClient = useQueryClient()
  const { showToast } = useAppStore()
  return useMutation({
    mutationFn: async ({ staff_id, fields }) => {
      const { error } = await supabase.from('staff_users').update(fields).eq('id', staff_id)
      if (error) {
        if (notMigrated(error)) throw new Error('Run supabase/attendance_v1.sql in Supabase first')
        throw new Error(error.message)
      }
    },
    onSuccess: () => {
      for (const k of ['staff', 'staff_member', 'clock_staff', 'clock_settings']) queryClient.invalidateQueries({ queryKey: [k] })
      showToast('Clock-in settings saved', 'success')
    },
    onError: (err) => showToast(err.message, 'error', 6000),
  })
}

export function useSaveWarehouseLocation() {
  const queryClient = useQueryClient()
  const { showToast } = useAppStore()
  return useMutation({
    mutationFn: async ({ id, latitude, longitude, clock_radius_m }) => {
      const { error } = await supabase.from('warehouses').update({ latitude, longitude, clock_radius_m }).eq('id', id)
      if (error) {
        if (notMigrated(error)) throw new Error('Run supabase/attendance_v1.sql in Supabase first')
        throw new Error(error.message)
      }
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['warehouses'] })
      queryClient.invalidateQueries({ queryKey: ['clock_locations'] })
      queryClient.invalidateQueries({ queryKey: ['warehouses_admin'] })
      showToast('Clock-in location saved', 'success')
    },
    onError: (err) => showToast(err.message, 'error', 6000),
  })
}

// Status of one person on one day (for the CEO board and reports)
//   present | late | excused | day_off_worked | not_yet | absent | on_leave | day_off
export function dayStatus(staff, dateStr, record, leaves, now = new Date()) {
  if (record) {
    if (record.status === 'late') return 'late'
    if (record.status === 'excused') return 'excused'
    if (record.status === 'non_working_day') return 'day_off_worked'
    return 'present'
  }
  // Days before clock-in was switched on for this person aren't counted
  if (staff.clock_in_since && dateStr < staff.clock_in_since) return 'not_tracked'
  if (leaves.some(l => l.staff_id === staff.id && l.start_date <= dateStr && l.end_date >= dateStr)) return 'on_leave'
  const days = Array.isArray(staff.work_days) && staff.work_days.length ? staff.work_days : [1, 2, 3, 4, 5, 6]
  if (!days.includes(isoDow(dateStr))) return 'day_off'
  const today = lagosDate(now)
  if (dateStr > today) return 'upcoming'
  if (dateStr === today) {
    const cutoff = (timeToMin(staff.work_start) ?? 480) + (staff.clock_grace_minutes ?? 30)
    if (lagosMinutes(now) <= cutoff) return 'not_yet'
  }
  return 'absent'
}

// Get a GPS fix (high accuracy, never a cached one)
export function getPosition() {
  return new Promise((resolve, reject) => {
    if (!navigator.geolocation) { reject(new Error('This phone cannot share its location')); return }
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ latitude: p.coords.latitude, longitude: p.coords.longitude, accuracy: p.coords.accuracy }),
      (e) => reject(new Error(e.code === 1
        ? 'Location is blocked — allow location for this app in your phone settings, then try again'
        : e.code === 3 ? 'Getting your location took too long — make sure GPS is on and try again'
        : 'Could not get your location — make sure GPS is on')),
      { enableHighAccuracy: true, timeout: 25000, maximumAge: 0 },
    )
  })
}
