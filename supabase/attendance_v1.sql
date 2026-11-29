-- ===================================================
-- Staff clock-in / clock-out (attendance)
-- ===================================================
-- • The CEO chooses who clocks in and sets each person's working days
--   and hours (30-minute grace before "late").
-- • Clocking in needs the phone's location at one of the person's
--   warehouses and a live photo of the warehouse taken in the app.
-- • The TIME comes from the database server, never from the phone, and
--   the distance check is done here too.
-- • Attendance records can only be written through the functions below:
--   the app can read them but cannot insert, edit or delete them.

-- Each person's clock-in rules
ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS clock_in_required BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS work_start TIME DEFAULT '08:00',
  ADD COLUMN IF NOT EXISTS work_end TIME DEFAULT '17:00',
  ADD COLUMN IF NOT EXISTS work_days INT[] DEFAULT '{1,2,3,4,5,6}',   -- 1 = Monday … 7 = Sunday
  ADD COLUMN IF NOT EXISTS clock_grace_minutes INT DEFAULT 30,
  ADD COLUMN IF NOT EXISTS clock_location_ids UUID[] DEFAULT '{}',    -- empty = any warehouse
  ADD COLUMN IF NOT EXISTS clock_in_since DATE;                        -- attendance counted from this day

-- Where each warehouse is, for the location check
ALTER TABLE warehouses
  ADD COLUMN IF NOT EXISTS latitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS longitude DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS clock_radius_m INT DEFAULT 200;

CREATE TABLE IF NOT EXISTS attendance (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID NOT NULL REFERENCES staff_users(id) ON DELETE CASCADE,
  staff_name TEXT,
  work_date DATE NOT NULL,                  -- Lagos date
  scheduled_start TIME,
  scheduled_end TIME,
  clock_in_at TIMESTAMPTZ,
  in_lat DOUBLE PRECISION,
  in_lng DOUBLE PRECISION,
  in_accuracy_m DOUBLE PRECISION,
  in_distance_m DOUBLE PRECISION,
  in_warehouse_id UUID REFERENCES warehouses(id),
  in_warehouse_name TEXT,
  in_photo_url TEXT,
  status TEXT NOT NULL DEFAULT 'on_time',   -- on_time / late / excused / non_working_day
  late_minutes INT DEFAULT 0,
  clock_out_at TIMESTAMPTZ,
  out_lat DOUBLE PRECISION,
  out_lng DOUBLE PRECISION,
  out_accuracy_m DOUBLE PRECISION,
  out_distance_m DOUBLE PRECISION,
  out_warehouse_id UUID REFERENCES warehouses(id),
  early_leave_minutes INT DEFAULT 0,
  worked_minutes INT,
  correction_note TEXT,
  corrected_by_name TEXT,
  corrected_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (staff_id, work_date)
);
CREATE INDEX IF NOT EXISTS idx_attendance_date ON attendance(work_date);

-- Read-only from the app: no insert/update/delete policies exist, so
-- only the SECURITY DEFINER functions below can write
ALTER TABLE attendance ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "attendance read" ON attendance;
CREATE POLICY "attendance read" ON attendance FOR SELECT USING (true);

-- Distance in metres between two GPS points
CREATE OR REPLACE FUNCTION geo_distance_m(lat1 DOUBLE PRECISION, lng1 DOUBLE PRECISION,
                                          lat2 DOUBLE PRECISION, lng2 DOUBLE PRECISION)
RETURNS DOUBLE PRECISION LANGUAGE sql IMMUTABLE AS $$
  SELECT 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$$;

-- Clock in or out. p_action: 'in' | 'out'
CREATE OR REPLACE FUNCTION attendance_clock(
  p_staff_id UUID,
  p_action TEXT,
  p_lat DOUBLE PRECISION,
  p_lng DOUBLE PRECISION,
  p_accuracy DOUBLE PRECISION DEFAULT NULL,
  p_photo_url TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  s staff_users%ROWTYPE;
  a attendance%ROWTYPE;
  v_now TIMESTAMPTZ := NOW();
  v_local TIMESTAMP := NOW() AT TIME ZONE 'Africa/Lagos';
  v_date DATE;
  v_time TIME;
  v_wh RECORD;
  v_tolerance DOUBLE PRECISION;
  v_late INT := 0;
  v_status TEXT := 'on_time';
  v_any_location BOOLEAN;
BEGIN
  v_date := v_local::date;
  v_time := v_local::time;

  SELECT * INTO s FROM staff_users WHERE id = p_staff_id AND COALESCE(is_active, true);
  IF NOT FOUND THEN RAISE EXCEPTION 'Staff account not found'; END IF;
  IF NOT COALESCE(s.clock_in_required, false) THEN
    RAISE EXCEPTION 'Clock-in is not switched on for you — ask the CEO';
  END IF;
  IF p_action NOT IN ('in', 'out') THEN RAISE EXCEPTION 'Unknown clock action'; END IF;

  -- Location: must be at one of this person's warehouses
  IF p_lat IS NULL OR p_lng IS NULL THEN
    RAISE EXCEPTION 'Your location is needed to clock in — allow location for this app';
  END IF;
  IF COALESCE(p_accuracy, 0) > 150 THEN
    RAISE EXCEPTION 'Your location is not precise enough (±% m). Turn on GPS / high accuracy and try again', round(p_accuracy);
  END IF;
  v_any_location := COALESCE(array_length(s.clock_location_ids, 1), 0) = 0;

  SELECT w.id, w.name, COALESCE(w.clock_radius_m, 200) AS radius,
         geo_distance_m(p_lat, p_lng, w.latitude, w.longitude) AS dist
    INTO v_wh
    FROM warehouses w
   WHERE w.latitude IS NOT NULL AND w.longitude IS NOT NULL
     AND COALESCE(w.is_active, true)
     AND (v_any_location OR w.id = ANY (s.clock_location_ids))
   ORDER BY geo_distance_m(p_lat, p_lng, w.latitude, w.longitude)
   LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No clock-in location is set for your warehouse yet — ask the CEO to set it';
  END IF;
  v_tolerance := v_wh.radius + LEAST(COALESCE(p_accuracy, 0), 50);
  IF v_wh.dist > v_tolerance THEN
    RAISE EXCEPTION 'You are % m from % — you must be at the warehouse to clock %',
      round(v_wh.dist), v_wh.name, p_action;
  END IF;

  IF p_action = 'in' THEN
    IF p_photo_url IS NULL OR p_photo_url !~ '/attendance/' THEN
      RAISE EXCEPTION 'A live photo of the warehouse is needed to clock in';
    END IF;
    PERFORM 1 FROM attendance WHERE staff_id = p_staff_id AND work_date = v_date;
    IF FOUND THEN RAISE EXCEPTION 'You have already clocked in today'; END IF;

    IF NOT (EXTRACT(ISODOW FROM v_local)::INT = ANY (COALESCE(s.work_days, '{1,2,3,4,5,6}'))) THEN
      v_status := 'non_working_day';
    ELSIF v_time > s.work_start + make_interval(mins => COALESCE(s.clock_grace_minutes, 30)) THEN
      v_status := 'late';
      v_late := floor(EXTRACT(EPOCH FROM (v_time - s.work_start)) / 60);
    END IF;

    INSERT INTO attendance (staff_id, staff_name, work_date, scheduled_start, scheduled_end,
      clock_in_at, in_lat, in_lng, in_accuracy_m, in_distance_m, in_warehouse_id, in_warehouse_name,
      in_photo_url, status, late_minutes)
    VALUES (p_staff_id, s.name, v_date, s.work_start, s.work_end,
      v_now, p_lat, p_lng, p_accuracy, round(v_wh.dist::numeric, 1), v_wh.id, v_wh.name,
      p_photo_url, v_status, v_late)
    RETURNING * INTO a;
  ELSE
    SELECT * INTO a FROM attendance
     WHERE staff_id = p_staff_id AND clock_in_at IS NOT NULL AND clock_out_at IS NULL
     ORDER BY work_date DESC LIMIT 1
     FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'You have not clocked in'; END IF;
    UPDATE attendance SET
      clock_out_at = v_now,
      out_lat = p_lat, out_lng = p_lng, out_accuracy_m = p_accuracy,
      out_distance_m = round(v_wh.dist::numeric, 1), out_warehouse_id = v_wh.id,
      worked_minutes = floor(EXTRACT(EPOCH FROM (v_now - a.clock_in_at)) / 60),
      early_leave_minutes = CASE
        WHEN a.work_date = v_date AND a.scheduled_end IS NOT NULL AND v_time < a.scheduled_end
          THEN floor(EXTRACT(EPOCH FROM (a.scheduled_end - v_time)) / 60) ELSE 0 END
     WHERE id = a.id
     RETURNING * INTO a;
  END IF;

  RETURN to_jsonb(a);
END;
$$;

-- CEO corrections: record a forgotten clock-out, or excuse a late arrival.
-- p_action: 'clock_out' (needs p_clock_out_at) | 'excuse'
CREATE OR REPLACE FUNCTION attendance_correct(
  p_attendance_id UUID,
  p_by_staff_id UUID,
  p_action TEXT,
  p_note TEXT,
  p_clock_out_at TIMESTAMPTZ DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_by staff_users%ROWTYPE;
  a attendance%ROWTYPE;
  v_out_local TIME;
BEGIN
  SELECT * INTO v_by FROM staff_users WHERE id = p_by_staff_id;
  IF NOT FOUND OR v_by.role NOT IN ('ceo', 'super_admin') THEN
    RAISE EXCEPTION 'Only the CEO can correct attendance';
  END IF;
  IF trim(coalesce(p_note, '')) = '' THEN RAISE EXCEPTION 'Enter the reason for the correction'; END IF;
  SELECT * INTO a FROM attendance WHERE id = p_attendance_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Attendance record not found'; END IF;

  IF p_action = 'clock_out' THEN
    IF a.clock_out_at IS NOT NULL THEN RAISE EXCEPTION 'This day already has a clock-out'; END IF;
    IF p_clock_out_at IS NULL OR p_clock_out_at <= a.clock_in_at THEN
      RAISE EXCEPTION 'The clock-out time must be after the clock-in time';
    END IF;
    v_out_local := (p_clock_out_at AT TIME ZONE 'Africa/Lagos')::time;
    UPDATE attendance SET
      clock_out_at = p_clock_out_at,
      worked_minutes = floor(EXTRACT(EPOCH FROM (p_clock_out_at - a.clock_in_at)) / 60),
      early_leave_minutes = CASE WHEN a.scheduled_end IS NOT NULL AND v_out_local < a.scheduled_end
        THEN floor(EXTRACT(EPOCH FROM (a.scheduled_end - v_out_local)) / 60) ELSE 0 END,
      correction_note = concat_ws(' · ', a.correction_note, 'Clock-out recorded by CEO: ' || p_note),
      corrected_by_name = v_by.name, corrected_at = NOW()
     WHERE id = a.id RETURNING * INTO a;
  ELSIF p_action = 'excuse' THEN
    IF a.status <> 'late' THEN RAISE EXCEPTION 'Only a late arrival can be excused'; END IF;
    UPDATE attendance SET
      status = 'excused',
      correction_note = concat_ws(' · ', a.correction_note, 'Lateness excused: ' || p_note),
      corrected_by_name = v_by.name, corrected_at = NOW()
     WHERE id = a.id RETURNING * INTO a;
  ELSE
    RAISE EXCEPTION 'Unknown correction';
  END IF;
  RETURN to_jsonb(a);
END;
$$;

-- Live photos: a storage folder the app can add photos to but not
-- change or delete (images only, up to 3 MB each)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('attendance', 'attendance', true, 3145728, ARRAY['image/jpeg'])
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "attendance photos upload" ON storage.objects;
CREATE POLICY "attendance photos upload" ON storage.objects
  FOR INSERT TO anon, authenticated
  WITH CHECK (bucket_id = 'attendance');
