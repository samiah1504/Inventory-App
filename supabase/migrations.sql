-- ===================================================
-- MIGRATIONS (run these if upgrading an existing database)
-- These are additive changes on top of schema.sql
-- ===================================================

-- ===================================================
-- Waybill Batch Enhancements (packing, expenses, timeline)
-- ===================================================

ALTER TABLE waybill_batches
  ADD COLUMN IF NOT EXISTS waybill_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS packaging_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS loading_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS transport_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS dispatch_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS other_cost DECIMAL(15,2) DEFAULT 0,
  ADD COLUMN IF NOT EXISTS expense_notes TEXT,
  ADD COLUMN IF NOT EXISTS expenses_saved BOOLEAN DEFAULT false;

ALTER TABLE waybill_batch_orders
  ADD COLUMN IF NOT EXISTS allocated_logistics_cost DECIMAL(15,2) DEFAULT 0;

CREATE TABLE IF NOT EXISTS waybill_batch_packing_items (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  batch_id UUID REFERENCES waybill_batches(id) ON DELETE CASCADE,
  state TEXT NOT NULL,
  product_name TEXT NOT NULL,
  quantity INTEGER NOT NULL DEFAULT 0,
  is_packed BOOLEAN DEFAULT false,
  packed_at TIMESTAMPTZ,
  packed_by UUID REFERENCES staff_users(id),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS waybill_batch_timeline (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  batch_id UUID REFERENCES waybill_batches(id) ON DELETE CASCADE,
  event TEXT NOT NULL,
  notes TEXT,
  staff_id UUID REFERENCES staff_users(id),
  staff_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Add internal_note to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS internal_note TEXT;

-- Add planned_delivery_date to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS planned_delivery_date DATE;

-- Add preferred_delivery_time to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS preferred_delivery_time TEXT;

-- Add failed_reason to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS failed_reason TEXT;

-- Add return_reason to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS return_reason TEXT;

-- Add has_waybill to orders if missing
ALTER TABLE orders ADD COLUMN IF NOT EXISTS has_waybill BOOLEAN DEFAULT false;

-- Add alert_configs table if not exists
CREATE TABLE IF NOT EXISTS alert_configs (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  business_id UUID REFERENCES businesses(id),
  alert_type TEXT NOT NULL,
  threshold_hours INT,
  threshold_count INT,
  is_active BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Add username/password fields to staff_users if migrating from phone+PIN
ALTER TABLE staff_users ADD COLUMN IF NOT EXISTS username TEXT;
ALTER TABLE staff_users ADD COLUMN IF NOT EXISTS password TEXT;

-- Update username from phone for existing staff (one-time migration)
-- UPDATE staff_users SET username = phone WHERE username IS NULL;
-- UPDATE staff_users SET password = pin WHERE password IS NULL AND pin IS NOT NULL;

-- Ensure is_active flag exists on staff_users
ALTER TABLE staff_users ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT true;

-- Add staff_code if missing on staff_users
ALTER TABLE staff_users ADD COLUMN IF NOT EXISTS staff_code TEXT;

-- Add short_code to businesses if missing
ALTER TABLE businesses ADD COLUMN IF NOT EXISTS short_code TEXT;

-- Order items table for multi-product orders
CREATE TABLE IF NOT EXISTS order_items (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  order_id UUID REFERENCES orders(id) ON DELETE CASCADE,
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  quantity INT NOT NULL DEFAULT 1,
  unit_price DECIMAL(15,2) NOT NULL DEFAULT 0,
  total_amount DECIMAL(15,2) NOT NULL DEFAULT 0,
  color TEXT,
  size TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for order searches
CREATE INDEX IF NOT EXISTS idx_orders_planned_delivery ON orders(planned_delivery_date);
CREATE INDEX IF NOT EXISTS idx_orders_created_by ON orders(created_by);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
CREATE INDEX IF NOT EXISTS idx_orders_created_at ON orders(created_at DESC);

-- ===================================================
-- Waybill Batch — per-state expenses & source warehouse
-- ===================================================

-- Source warehouse/location the batch is leaving from
ALTER TABLE waybill_batches ADD COLUMN IF NOT EXISTS source_warehouse_id UUID REFERENCES warehouses(id);
ALTER TABLE waybill_batches ADD COLUMN IF NOT EXISTS source_state TEXT;
ALTER TABLE waybill_batches ADD COLUMN IF NOT EXISTS source_city TEXT;

-- Per-state expenses (replaces the flat cost columns for new batches)
CREATE TABLE IF NOT EXISTS waybill_batch_state_expenses (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  batch_id UUID REFERENCES waybill_batches(id) ON DELETE CASCADE,
  state TEXT NOT NULL,
  destination_city TEXT,
  waybill_cost DECIMAL(15,2) DEFAULT 0,
  packaging_cost DECIMAL(15,2) DEFAULT 0,
  loading_cost DECIMAL(15,2) DEFAULT 0,
  transport_cost DECIMAL(15,2) DEFAULT 0,
  dispatch_cost DECIMAL(15,2) DEFAULT 0,
  other_cost DECIMAL(15,2) DEFAULT 0,
  expense_notes TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(batch_id, state)
);

CREATE INDEX IF NOT EXISTS idx_wbse_batch ON waybill_batch_state_expenses(batch_id);

-- Store all order line items as JSON directly on the order row
-- This is the primary storage; order_items table is kept for joins/querying
ALTER TABLE orders ADD COLUMN IF NOT EXISTS items_data JSONB;

-- ===================================================
-- Returned Goods Management
-- ===================================================

-- Inspection & repair stock buckets
ALTER TABLE inventory
  ADD COLUMN IF NOT EXISTS quantity_inspection INT DEFAULT 0,
  ADD COLUMN IF NOT EXISTS quantity_repair INT DEFAULT 0;

-- Return assessment records — one per returned product line
CREATE TABLE IF NOT EXISTS returns (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  return_number TEXT NOT NULL UNIQUE,
  order_id UUID REFERENCES orders(id),
  order_number TEXT,
  customer_name TEXT,
  business_id UUID REFERENCES businesses(id),
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  quantity INT NOT NULL DEFAULT 1,
  warehouse_id UUID REFERENCES warehouses(id),
  return_date DATE DEFAULT CURRENT_DATE,

  -- Assessment (filled when processed)
  reason TEXT,                 -- changed_mind, rejected_on_delivery, wrong_product, wrong_colour, wrong_size, damaged_delivery, factory_defect, missing_parts, complaint, exchange, other
  reason_note TEXT,
  outcome TEXT,                -- restocked, inspection, repair, damaged, written_off, supplier_return, display_item, other
  outcome_note TEXT,
  customer_resolution TEXT,    -- no_refund, full_refund, partial_refund, exchanged, store_credit, replacement_sent
  refund_amount DECIMAL(15,2) DEFAULT 0,

  -- Exchange details (when customer_resolution = exchanged)
  replacement_product_id UUID REFERENCES products(id),
  replacement_product_name TEXT,
  replacement_quantity INT,
  replacement_order_number TEXT,
  difference_paid DECIMAL(15,2) DEFAULT 0,

  status TEXT NOT NULL DEFAULT 'awaiting_inspection',  -- awaiting_inspection / completed
  created_by UUID REFERENCES staff_users(id),
  processed_by UUID REFERENCES staff_users(id),
  processed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_returns_order ON returns(order_id);
CREATE INDEX IF NOT EXISTS idx_returns_status ON returns(status);

-- Timeline of everything that happened to a return
CREATE TABLE IF NOT EXISTS return_timeline (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  return_id UUID REFERENCES returns(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  description TEXT,
  staff_id UUID REFERENCES staff_users(id),
  staff_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_return_timeline_return ON return_timeline(return_id);

-- ===================================================
-- Delivery Fee Pending workflow
-- ===================================================
ALTER TABLE orders ADD COLUMN IF NOT EXISTS delivery_fee_pending BOOLEAN DEFAULT false;

-- ===================================================
-- Staff Management (HR): profiles, leave, discipline,
-- documents, private notes
-- ===================================================

ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS email TEXT,
  ADD COLUMN IF NOT EXISTS address TEXT,
  ADD COLUMN IF NOT EXISTS department TEXT,
  ADD COLUMN IF NOT EXISTS position TEXT,
  ADD COLUMN IF NOT EXISTS employment_type TEXT,   -- full_time / part_time / contract / intern
  ADD COLUMN IF NOT EXISTS date_joined DATE,
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'active',  -- active / on_leave / suspended / inactive
  ADD COLUMN IF NOT EXISTS business_id UUID REFERENCES businesses(id);

CREATE TABLE IF NOT EXISTS staff_leave (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  leave_type TEXT NOT NULL,   -- annual / sick / maternity / emergency / unpaid / other
  start_date DATE NOT NULL,
  end_date DATE NOT NULL,
  reason TEXT,
  attachment_url TEXT,
  status TEXT NOT NULL DEFAULT 'pending',  -- pending / approved / rejected / cancelled
  reviewed_by UUID REFERENCES staff_users(id),
  reviewed_by_name TEXT,
  reviewed_at TIMESTAMPTZ,
  review_note TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_leave_staff ON staff_leave(staff_id);
CREATE INDEX IF NOT EXISTS idx_staff_leave_status ON staff_leave(status);

CREATE TABLE IF NOT EXISTS staff_warnings (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  warning_type TEXT NOT NULL,   -- verbal / first_written / final_written / performance / attendance / misconduct / policy_violation / customer_complaint / other
  category TEXT,
  incident_details TEXT,
  corrective_action TEXT,
  review_date DATE,
  consequence TEXT,
  issued_by UUID REFERENCES staff_users(id),
  issued_by_name TEXT,
  date_issued DATE DEFAULT CURRENT_DATE,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_warnings_staff ON staff_warnings(staff_id);

CREATE TABLE IF NOT EXISTS staff_documents (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  category TEXT NOT NULL,   -- employment_agreement / offer_letter / job_description / salary_increment / warning_letter / suspension_letter / leave_approval / promotion_letter / performance_review / other
  title TEXT NOT NULL,
  file_url TEXT,            -- external link (e.g. Drive) when uploaded elsewhere
  source TEXT DEFAULT 'manual',  -- manual / generated (rebuilt as PDF on demand)
  body TEXT,                -- letter body for generated documents
  reference_id UUID,        -- e.g. staff_warnings.id for warning letters
  notes TEXT,
  uploaded_by UUID REFERENCES staff_users(id),
  uploaded_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_documents_staff ON staff_documents(staff_id);

CREATE TABLE IF NOT EXISTS staff_notes (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  note TEXT NOT NULL,
  created_by UUID REFERENCES staff_users(id),
  created_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_notes_staff ON staff_notes(staff_id);

-- ===================================================
-- State-based fulfillment + State Park workflow
-- ===================================================

-- States each fulfillment officer covers
ALTER TABLE staff_users ADD COLUMN IF NOT EXISTS assigned_states TEXT[] DEFAULT '{}';

-- State Park pickup / warehouse receipt details on orders
ALTER TABLE orders
  ADD COLUMN IF NOT EXISTS rider_phone TEXT,
  ADD COLUMN IF NOT EXISTS park_pickup_time TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS warehouse_received_qty INT,
  ADD COLUMN IF NOT EXISTS warehouse_received_time TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS warehouse_received_condition TEXT;

-- ===================================================
-- Per-state transit tracking for waybill batches
-- ===================================================
CREATE TABLE IF NOT EXISTS waybill_batch_state_arrivals (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  batch_id UUID REFERENCES waybill_batches(id) ON DELETE CASCADE,
  state TEXT NOT NULL,
  driver_name TEXT NOT NULL,
  driver_phone TEXT NOT NULL,
  park_address TEXT,
  notes TEXT,
  confirmed_by UUID REFERENCES staff_users(id),
  confirmed_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(batch_id, state)
);
CREATE INDEX IF NOT EXISTS idx_wbsa_batch ON waybill_batch_state_arrivals(batch_id);

-- ===================================================
-- Returned order workflow (condition, decision, re-shipment)
-- ===================================================
ALTER TABLE orders
  ADD COLUMN IF NOT EXISTS return_condition TEXT,
  ADD COLUMN IF NOT EXISTS return_photos TEXT,
  ADD COLUMN IF NOT EXISTS return_decision TEXT,
  ADD COLUMN IF NOT EXISTS return_decision_notes TEXT,
  ADD COLUMN IF NOT EXISTS return_decision_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS park_sent_name TEXT,
  ADD COLUMN IF NOT EXISTS park_sent_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS park_sent_by TEXT,
  ADD COLUMN IF NOT EXISTS park_origin_state TEXT;

-- ===================================================
-- Product Holding Queue — products detached from failed
-- orders, awaiting their next logistics decision
-- ===================================================
CREATE TABLE IF NOT EXISTS holding_queue (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  quantity INT NOT NULL DEFAULT 1,
  state TEXT NOT NULL,
  city TEXT,
  park_name TEXT,
  park_location TEXT,
  contact_name TEXT,
  contact_phone TEXT,
  contact_role TEXT,     -- driver / park_manager / stockkeeper / other
  custodian_id UUID REFERENCES staff_users(id),
  custodian_name TEXT,
  source_order_id UUID REFERENCES orders(id),
  source_order_number TEXT,
  status TEXT NOT NULL DEFAULT 'holding',  -- holding / collected / warehouse / transferred / damaged
  business_id UUID REFERENCES businesses(id),
  notes TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_holding_state ON holding_queue(state);
CREATE INDEX IF NOT EXISTS idx_holding_status ON holding_queue(status);

-- Waybill batches can now leave from a holding-queue product
ALTER TABLE waybill_batches
  ADD COLUMN IF NOT EXISTS source_type TEXT DEFAULT 'warehouse',
  ADD COLUMN IF NOT EXISTS source_holding_id UUID REFERENCES holding_queue(id),
  ADD COLUMN IF NOT EXISTS source_details TEXT;

-- ===================================================
-- Business Expenses — paid-to, receipts, edit audit
-- and void-instead-of-delete
-- ===================================================
ALTER TABLE expenses
  ADD COLUMN IF NOT EXISTS paid_to TEXT,
  ADD COLUMN IF NOT EXISTS receipt_url TEXT,
  ADD COLUMN IF NOT EXISTS status TEXT DEFAULT 'active',  -- active / voided
  ADD COLUMN IF NOT EXISTS void_reason TEXT,
  ADD COLUMN IF NOT EXISTS voided_by TEXT,
  ADD COLUMN IF NOT EXISTS voided_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS created_by_name TEXT,
  ADD COLUMN IF NOT EXISTS last_edited_by TEXT,
  ADD COLUMN IF NOT EXISTS last_edited_at TIMESTAMPTZ;

-- ===================================================
-- Product catalogue governance & warehouse management
-- (Operations Manager permissions)
-- ===================================================
ALTER TABLE products
  ADD COLUMN IF NOT EXISTS sku TEXT,
  ADD COLUMN IF NOT EXISTS image_url TEXT,
  ADD COLUMN IF NOT EXISTS description TEXT,
  ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES staff_users(id),
  ADD COLUMN IF NOT EXISTS created_by_name TEXT,
  ADD COLUMN IF NOT EXISTS first_order_id UUID REFERENCES orders(id),
  ADD COLUMN IF NOT EXISTS first_order_number TEXT,
  ADD COLUMN IF NOT EXISTS merged_into UUID REFERENCES products(id),
  ADD COLUMN IF NOT EXISTS verified_by TEXT,
  ADD COLUMN IF NOT EXISTS verified_at TIMESTAMPTZ;

ALTER TABLE warehouses
  ADD COLUMN IF NOT EXISTS is_active BOOLEAN DEFAULT true;

-- Audit trail for every catalogue action (verify, edit, merge,
-- deactivate, reactivate, business reassignment)
CREATE TABLE IF NOT EXISTS product_audit (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  product_id UUID,
  action TEXT NOT NULL,
  details TEXT,
  staff_id UUID REFERENCES staff_users(id),
  staff_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_product_audit_product ON product_audit(product_id);

-- ===================================================
-- Business branding & bank details for invoices
-- ===================================================
ALTER TABLE businesses
  ADD COLUMN IF NOT EXISTS email TEXT,
  ADD COLUMN IF NOT EXISTS website TEXT,
  ADD COLUMN IF NOT EXISTS logo_url TEXT,
  ADD COLUMN IF NOT EXISTS bank_name TEXT,
  ADD COLUMN IF NOT EXISTS bank_account_name TEXT,
  ADD COLUMN IF NOT EXISTS bank_account_number TEXT;

-- ===================================================
-- CEO-only permanent order deletion audit
-- ===================================================
CREATE TABLE IF NOT EXISTS deleted_order_audit (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  order_number TEXT,
  customer_name TEXT,
  customer_phone TEXT,
  business_name TEXT,
  total_amount DECIMAL(15,2),
  previous_status TEXT,
  reason TEXT,
  notes TEXT,
  customer_deleted BOOLEAN DEFAULT false,
  deleted_by_id UUID,
  deleted_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- ===================================================
-- Password security: hashed passwords, forced change,
-- CEO recovery email
-- ===================================================
ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS password_hash TEXT,
  ADD COLUMN IF NOT EXISTS password_salt TEXT,
  ADD COLUMN IF NOT EXISTS must_change_password BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS recovery_email TEXT;

-- ===================================================
-- CEO-only staff deletion (access removed, history kept)
-- The row is retained so every historical record still
-- resolves to the person's name — shown as (Former Staff)
-- ===================================================
ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN DEFAULT false,
  ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS deleted_by TEXT,
  ADD COLUMN IF NOT EXISTS delete_reason TEXT,
  ADD COLUMN IF NOT EXISTS delete_notes TEXT;

-- ===================================================
-- RLS fix: the base schema enabled Row Level Security on
-- orders and staff_users. The app connects with the anon
-- key, and without an explicit DELETE-capable policy for
-- it, deletes silently remove 0 rows ("0 orders deleted").
-- Recreate the policies so the app key has full access —
-- permissions are enforced by the app's role gates.
-- ===================================================
DROP POLICY IF EXISTS "Allow all authenticated" ON orders;
DROP POLICY IF EXISTS "Allow all authenticated" ON staff_users;
DROP POLICY IF EXISTS "app full access orders" ON orders;
DROP POLICY IF EXISTS "app full access staff" ON staff_users;
CREATE POLICY "app full access orders" ON orders
  FOR ALL USING (true) WITH CHECK (true);
CREATE POLICY "app full access staff" ON staff_users
  FOR ALL USING (true) WITH CHECK (true);

-- ===================================================
-- GUARANTEED RLS FIX — run this even if nothing else.
-- The base schema turned on Row Level Security for
-- orders and staff_users; the live policies let the app
-- read/insert but silently block DELETEs (and some
-- UPDATEs) — Postgres reports success with 0 rows.
-- The app enforces permissions itself (role gates +
-- password re-auth), so RLS on these tables only breaks
-- things. Turn it off.
-- ===================================================
ALTER TABLE orders DISABLE ROW LEVEL SECURITY;
ALTER TABLE staff_users DISABLE ROW LEVEL SECURITY;

-- ===================================================
-- Expenses page redesign: payment method on expenses
-- ===================================================
ALTER TABLE expenses ADD COLUMN IF NOT EXISTS payment_method TEXT;

-- ===================================================
-- Staff Profile & Employment Contract module
-- Personal info (staff-owned) is separated from official
-- employment terms (CEO-owned); contracts merge the two.
-- ===================================================

-- Personal profile completed by the staff member
CREATE TABLE IF NOT EXISTS staff_profiles (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID UNIQUE REFERENCES staff_users(id) ON DELETE CASCADE,
  dob DATE,
  gender TEXT,
  personal_email TEXT,
  residential_address TEXT,
  state_of_residence TEXT,
  photo_url TEXT,
  emergency_name TEXT,
  emergency_phone TEXT,
  emergency_relationship TEXT,
  nok_name TEXT,
  nok_phone TEXT,
  nok_relationship TEXT,
  bank_name TEXT,
  bank_account_name TEXT,
  bank_account_number TEXT,
  id_type TEXT,
  id_number TEXT,
  id_document_url TEXT,
  marital_status TEXT,
  education TEXT,
  work_experience TEXT,
  status TEXT NOT NULL DEFAULT 'draft',  -- draft / submitted / returned / verified
  return_note TEXT,
  submitted_at TIMESTAMPTZ,
  verified_by TEXT,
  verified_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Official employment terms (CEO/Admin only)
ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS salary DECIMAL(15,2),
  ADD COLUMN IF NOT EXISTS work_location TEXT,
  ADD COLUMN IF NOT EXISTS working_days TEXT,
  ADD COLUMN IF NOT EXISTS working_hours TEXT,
  ADD COLUMN IF NOT EXISTS probation_period TEXT,
  ADD COLUMN IF NOT EXISTS supervisor_id UUID REFERENCES staff_users(id),
  ADD COLUMN IF NOT EXISTS leave_entitlement TEXT,
  ADD COLUMN IF NOT EXISTS contract_date DATE,
  ADD COLUMN IF NOT EXISTS special_conditions TEXT,
  ADD COLUMN IF NOT EXISTS id_card_issued_at DATE,
  ADD COLUMN IF NOT EXISTS id_card_expiry DATE;

-- Employment contracts (versioned; body editable before issuing)
CREATE TABLE IF NOT EXISTS staff_contracts (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  version INT NOT NULL DEFAULT 1,
  body TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'draft',  -- draft / issued / accepted / superseded
  issued_by TEXT,
  issued_at TIMESTAMPTZ,
  acknowledged_at TIMESTAMPTZ,
  accepted_at TIMESTAMPTZ,
  accepted_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_contracts_staff ON staff_contracts(staff_id);

-- Change requests for locked personal fields
CREATE TABLE IF NOT EXISTS staff_change_requests (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  field TEXT NOT NULL,
  current_value TEXT,
  new_value TEXT NOT NULL,
  reason TEXT,
  document_url TEXT,
  status TEXT NOT NULL DEFAULT 'pending',  -- pending / approved / rejected
  reviewed_by TEXT,
  reviewed_at TIMESTAMPTZ,
  review_note TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_change_requests_staff ON staff_change_requests(staff_id);

-- Full audit history of the onboarding pipeline
CREATE TABLE IF NOT EXISTS staff_profile_audit (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  staff_id UUID,
  action TEXT NOT NULL,
  details TEXT,
  actor_id UUID,
  actor_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_staff_profile_audit_staff ON staff_profile_audit(staff_id);

-- ===================================================
-- Holding Queue movement workflow: colour/size from the
-- original order item, plus a per-record history trail
-- ===================================================
ALTER TABLE holding_queue
  ADD COLUMN IF NOT EXISTS color TEXT,
  ADD COLUMN IF NOT EXISTS size TEXT;

CREATE TABLE IF NOT EXISTS holding_history (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  holding_id UUID REFERENCES holding_queue(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  details TEXT,
  staff_id UUID,
  staff_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_holding_history ON holding_history(holding_id);

-- ===================================================
-- Fix duplicate order numbers.
-- The old counter was per business+year while ORD-YYYY-NNNNN is
-- globally unique, so two businesses eventually produced the same
-- number. One global, atomic sequence now feeds the number,
-- starting above the highest existing order. Deleting orders can
-- never cause reuse, and concurrent staff each get distinct values.
-- ===================================================
CREATE SEQUENCE IF NOT EXISTS order_number_seq;

SELECT setval('order_number_seq', GREATEST(
  COALESCE((
    SELECT MAX((split_part(order_number, '-', 3))::BIGINT)
    FROM orders
    WHERE order_number ~ '^ORD-[0-9]{4}-[0-9]+$'
  ), 0),
  (SELECT last_value FROM order_number_seq)
));

CREATE OR REPLACE FUNCTION get_next_order_number()
RETURNS TEXT
LANGUAGE plpgsql
AS $$
BEGIN
  RETURN 'ORD-' || EXTRACT(YEAR FROM NOW())::INT || '-' ||
         LPAD(nextval('order_number_seq')::TEXT, 5, '0');
END;
$$;

-- ===================================================
-- Product Verification — confirmed historical cost per order line
-- ===================================================
-- When an unverified product is verified with an official cost price,
-- that cost is stamped onto linked order lines that have none. Lines
-- that already carry a confirmed cost are never overwritten, so past
-- orders keep the cost that was true when they were sold.
ALTER TABLE order_items ADD COLUMN IF NOT EXISTS cost_price DECIMAL(15,2);

-- ===================================================
-- Warning & Disciplinary Action module
-- ===================================================
-- Expands the simple staff_warnings feature (kept untouched, shown as
-- legacy records) into full disciplinary actions with sanctions,
-- month-scoped salary deductions (the base salary record is NEVER
-- edited), employee acknowledgement/response, approval workflow and an
-- insert-only audit trail.

CREATE TABLE IF NOT EXISTS disciplinary_actions (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  employee_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  action_type TEXT NOT NULL DEFAULT 'warning_only',  -- warning_only / warning_with_sanction / sanction_only
  warning_category TEXT,           -- key from the category list, or 'custom'
  custom_category TEXT,
  incident_title TEXT,
  incident_description TEXT,
  incident_date DATE,
  business_impact TEXT,
  previous_discussions TEXT,
  expected_improvement TEXT,
  sanction_type TEXT,              -- percent_deduction / fixed_deduction / suspension_unpaid / suspension_paid / loss_bonus / loss_commission / loss_allowance / written_caution / pip / duty_restriction / demotion / other
  sanction_details TEXT,
  management_note TEXT,
  status TEXT NOT NULL DEFAULT 'issued',  -- draft / pending_approval / issued / rejected / withdrawn / resolved / escalated
  review_date DATE,
  effective_date DATE,
  issued_by UUID REFERENCES staff_users(id),
  issued_by_name TEXT,
  approved_by UUID REFERENCES staff_users(id),
  approved_by_name TEXT,
  issued_at TIMESTAMPTZ,
  approved_at TIMESTAMPTZ,
  rejected_reason TEXT,
  withdrawn_by_name TEXT,
  withdrawn_at TIMESTAMPTZ,
  withdrawal_reason TEXT,
  employee_opened_at TIMESTAMPTZ,
  employee_acknowledged_at TIMESTAMPTZ,
  employee_response TEXT,
  employee_response_at TIMESTAMPTZ,
  employee_attachment_url TEXT,
  review_requested BOOLEAN DEFAULT false,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_disc_actions_employee ON disciplinary_actions(employee_id);
CREATE INDEX IF NOT EXISTS idx_disc_actions_status ON disciplinary_actions(status);

-- One deduction record per sanctioned action. base_salary_snapshot is
-- captured at issue time so later salary changes never rewrite history.
CREATE TABLE IF NOT EXISTS disciplinary_deductions (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  disciplinary_action_id UUID REFERENCES disciplinary_actions(id) ON DELETE CASCADE,
  employee_id UUID REFERENCES staff_users(id) ON DELETE CASCADE,
  salary_month TEXT NOT NULL,         -- 'YYYY-MM' of the (first) affected payroll month
  deduction_type TEXT NOT NULL,       -- percent / fixed
  percentage DECIMAL(6,3),
  fixed_amount DECIMAL(15,2),
  base_salary_snapshot DECIMAL(15,2),
  calculated_deduction_amount DECIMAL(15,2),
  expected_net_salary DECIMAL(15,2),
  duration_type TEXT NOT NULL DEFAULT 'one_month',  -- one_month / multi_month / until_stopped
  number_of_months INT DEFAULT 1,
  start_month TEXT,
  end_month TEXT,                     -- null while an until_stopped deduction is running
  payroll_status TEXT NOT NULL DEFAULT 'scheduled', -- scheduled / completed / reversed / stopped
  reason TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(disciplinary_action_id)
);
CREATE INDEX IF NOT EXISTS idx_disc_deductions_employee ON disciplinary_deductions(employee_id);
CREATE INDEX IF NOT EXISTS idx_disc_deductions_month ON disciplinary_deductions(salary_month);

CREATE TABLE IF NOT EXISTS disciplinary_attachments (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  disciplinary_action_id UUID REFERENCES disciplinary_actions(id) ON DELETE CASCADE,
  uploaded_by UUID REFERENCES staff_users(id),
  uploaded_by_name TEXT,
  file_url TEXT NOT NULL,
  file_name TEXT,
  file_type TEXT,                     -- screenshot / image / pdf / document / voice_note / other
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_disc_attach_action ON disciplinary_attachments(disciplinary_action_id);

-- Insert-only from the app; never edited
CREATE TABLE IF NOT EXISTS disciplinary_audit_logs (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  disciplinary_action_id UUID REFERENCES disciplinary_actions(id) ON DELETE CASCADE,
  performed_by UUID REFERENCES staff_users(id),
  performed_by_name TEXT,
  action TEXT NOT NULL,
  previous_value TEXT,
  new_value TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_disc_audit_action ON disciplinary_audit_logs(disciplinary_action_id);

-- Single-row configuration (id fixed to 1)
CREATE TABLE IF NOT EXISTS disciplinary_settings (
  id INT PRIMARY KEY DEFAULT 1,
  max_deduction_percent DECIMAL(6,3) DEFAULT 20,
  deductions_require_approval BOOLEAN DEFAULT true,
  employees_can_appeal BOOLEAN DEFAULT true,
  appeal_days INT DEFAULT 7,
  default_review_days INT DEFAULT 30,
  payslip_show_reason BOOLEAN DEFAULT false,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
INSERT INTO disciplinary_settings (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

-- ===================================================
-- Inventory v2 — no reservations, goods in transit,
-- damaged goods, weekly stock take, atomic stock changes
-- ===================================================
-- New orders no longer reserve stock. Stock leaves a warehouse only
-- when goods physically leave it: waybilled out (→ Goods in Transit),
-- sold from the shelf (on payment), damaged, transferred or adjusted.
-- Every stock change goes through inventory_apply(), which locks the
-- stock row, refuses to go below zero and writes the movement log in
-- ONE transaction — two staff can no longer overwrite each other.

-- Where an order's goods came from (asked when it is marked Delivered)
ALTER TABLE orders
  ADD COLUMN IF NOT EXISTS stock_source TEXT,            -- warehouse / supplier_direct
  ADD COLUMN IF NOT EXISTS stock_warehouse_id UUID REFERENCES warehouses(id),
  ADD COLUMN IF NOT EXISTS stock_deducted_at TIMESTAMPTZ;

-- Goods that left a warehouse (or a park) and are on the move
CREATE TABLE IF NOT EXISTS stock_in_transit (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  quantity INT NOT NULL DEFAULT 1,
  deducted_qty INT NOT NULL DEFAULT 0,      -- units actually taken out of from_warehouse
  color TEXT,
  size TEXT,
  order_id UUID REFERENCES orders(id) ON DELETE SET NULL,
  order_number TEXT,
  business_id UUID REFERENCES businesses(id),
  from_warehouse_id UUID REFERENCES warehouses(id),
  from_label TEXT,                          -- e.g. "Ikeja Park" when it left a park
  waybill_batch_id UUID REFERENCES waybill_batches(id) ON DELETE SET NULL,
  holding_id UUID REFERENCES holding_queue(id) ON DELETE SET NULL,
  destination_state TEXT,
  destination_type TEXT DEFAULT 'customer', -- customer / warehouse
  destination_warehouse_id UUID REFERENCES warehouses(id),
  courier TEXT,
  waybill_number TEXT,
  status TEXT NOT NULL DEFAULT 'in_transit', -- in_transit / delivered / at_warehouse / at_park / damaged / returned
  closed_note TEXT,
  closed_at TIMESTAMPTZ,
  closed_by_name TEXT,
  created_by UUID REFERENCES staff_users(id),
  created_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_transit_order ON stock_in_transit(order_id);
CREATE INDEX IF NOT EXISTS idx_transit_status ON stock_in_transit(status);

-- Every damaged item, wherever it was found
CREATE TABLE IF NOT EXISTS damaged_goods (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  quantity INT NOT NULL DEFAULT 1,
  business_id UUID REFERENCES businesses(id),
  source TEXT NOT NULL,                     -- warehouse / in_transit / park / return / delivery
  warehouse_id UUID REFERENCES warehouses(id),
  state TEXT,
  location_note TEXT,
  order_id UUID REFERENCES orders(id) ON DELETE SET NULL,
  order_number TEXT,
  reference_id UUID,                        -- transit / holding / return id
  reason TEXT,
  status TEXT NOT NULL DEFAULT 'damaged',   -- damaged / repair / repaired / written_off / supplier_return
  recorded_by UUID REFERENCES staff_users(id),
  recorded_by_name TEXT,
  resolved_note TEXT,
  resolved_at TIMESTAMPTZ,
  resolved_by_name TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_damaged_status ON damaged_goods(status);

-- Weekly stock take: the inventory manager counts blind, the app
-- compares with its own numbers, the CEO approves each correction
CREATE TABLE IF NOT EXISTS stock_counts (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  scope TEXT NOT NULL DEFAULT 'warehouse',  -- warehouse / park
  warehouse_id UUID REFERENCES warehouses(id),
  business_id UUID REFERENCES businesses(id),
  week_start DATE NOT NULL,                 -- Monday of the counted week
  status TEXT NOT NULL DEFAULT 'submitted', -- submitted / approved
  notes TEXT,
  counted_by UUID REFERENCES staff_users(id),
  counted_by_name TEXT,
  submitted_at TIMESTAMPTZ DEFAULT NOW(),
  approved_by_name TEXT,
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_stock_counts_week ON stock_counts(week_start);

CREATE TABLE IF NOT EXISTS stock_count_lines (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  count_id UUID REFERENCES stock_counts(id) ON DELETE CASCADE,
  product_id UUID REFERENCES products(id),
  product_name TEXT NOT NULL,
  holding_id UUID REFERENCES holding_queue(id) ON DELETE SET NULL,
  location_label TEXT,
  system_qty INT NOT NULL DEFAULT 0,
  counted_qty INT NOT NULL DEFAULT 0,
  variance INT NOT NULL DEFAULT 0,          -- counted - system
  status TEXT NOT NULL DEFAULT 'pending',   -- matched / pending / approved / rejected
  decided_by_name TEXT,
  decided_at TIMESTAMPTZ,
  note TEXT
);
CREATE INDEX IF NOT EXISTS idx_count_lines_count ON stock_count_lines(count_id);

-- One atomic stock change + its movement log entry.
--   p_qty         change to physical (and sellable) stock: + in, - out
--   p_inspection  units moved into (+) / out of (-) the inspection bucket
--   p_clamp       true = take only what is there instead of failing
-- Returns {applied, requested, physical, available}
CREATE OR REPLACE FUNCTION inventory_apply(
  p_product_id UUID,
  p_warehouse_id UUID,
  p_business_id UUID DEFAULT NULL,
  p_qty INT DEFAULT 0,
  p_sold INT DEFAULT 0,
  p_damaged INT DEFAULT 0,
  p_returned INT DEFAULT 0,
  p_inspection INT DEFAULT 0,
  p_movement_type TEXT DEFAULT NULL,
  p_movement_qty INT DEFAULT NULL,
  p_reference_id UUID DEFAULT NULL,
  p_reference_type TEXT DEFAULT NULL,
  p_notes TEXT DEFAULT NULL,
  p_staff_id UUID DEFAULT NULL,
  p_unit_cost NUMERIC DEFAULT NULL,
  p_supplier TEXT DEFAULT NULL,
  p_movement_at TIMESTAMPTZ DEFAULT NULL,
  p_clamp BOOLEAN DEFAULT false
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  r inventory%ROWTYPE;
  v_qty INT := COALESCE(p_qty, 0);
  v_insp INT := COALESCE(p_inspection, 0);
  v_name TEXT;
  v_wh TEXT;
BEGIN
  IF p_product_id IS NULL OR p_warehouse_id IS NULL THEN
    RAISE EXCEPTION 'A product and a warehouse are needed for a stock change';
  END IF;

  SELECT * INTO r FROM inventory
   WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id
   FOR UPDATE;

  IF NOT FOUND THEN
    IF v_qty < 0 OR v_insp <> 0 THEN
      IF p_clamp THEN
        RETURN jsonb_build_object('applied', 0, 'requested', v_qty, 'physical', 0, 'available', 0);
      END IF;
      SELECT name INTO v_name FROM products WHERE id = p_product_id;
      SELECT name INTO v_wh FROM warehouses WHERE id = p_warehouse_id;
      RAISE EXCEPTION 'No stock of % in %', COALESCE(v_name, 'this product'), COALESCE(v_wh, 'this warehouse');
    END IF;
    INSERT INTO inventory (product_id, warehouse_id, business_id)
      VALUES (p_product_id, p_warehouse_id, p_business_id)
      ON CONFLICT (product_id, warehouse_id) DO NOTHING;
    SELECT * INTO r FROM inventory
     WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id
     FOR UPDATE;
  END IF;

  -- Never below zero: sellable stock must cover what leaves
  IF COALESCE(r.quantity_available, 0) + v_qty - v_insp < 0 THEN
    IF p_clamp AND v_insp = 0 THEN
      v_qty := -GREATEST(COALESCE(r.quantity_available, 0), 0);
    ELSE
      SELECT name INTO v_name FROM products WHERE id = p_product_id;
      SELECT name INTO v_wh FROM warehouses WHERE id = p_warehouse_id;
      RAISE EXCEPTION 'Not enough stock: only % of % available in %',
        GREATEST(COALESCE(r.quantity_available, 0), 0), COALESCE(v_name, 'this product'), COALESCE(v_wh, 'this warehouse');
    END IF;
  END IF;
  IF COALESCE(r.quantity_inspection, 0) + v_insp < 0 THEN
    RAISE EXCEPTION 'Not enough units in inspection for this change';
  END IF;

  UPDATE inventory SET
    quantity_physical   = COALESCE(quantity_physical, 0) + v_qty,
    quantity_available  = COALESCE(quantity_available, 0) + v_qty - v_insp,
    quantity_inspection = COALESCE(quantity_inspection, 0) + v_insp,
    quantity_sold       = COALESCE(quantity_sold, 0) + COALESCE(p_sold, 0),
    quantity_damaged    = COALESCE(quantity_damaged, 0) + COALESCE(p_damaged, 0),
    quantity_returned   = COALESCE(quantity_returned, 0) + COALESCE(p_returned, 0),
    business_id         = COALESCE(business_id, p_business_id),
    updated_at          = NOW()
  WHERE id = r.id
  RETURNING * INTO r;

  IF p_movement_type IS NOT NULL THEN
    INSERT INTO inventory_movements (
      product_id, warehouse_id, business_id, movement_type, quantity,
      reference_id, reference_type, unit_cost, total_cost, supplier, notes,
      staff_id, created_at)
    VALUES (
      p_product_id, p_warehouse_id, COALESCE(r.business_id, p_business_id), p_movement_type,
      COALESCE(p_movement_qty, v_qty),
      p_reference_id, p_reference_type, p_unit_cost,
      CASE WHEN p_unit_cost IS NULL THEN NULL ELSE p_unit_cost * ABS(v_qty) END,
      p_supplier, p_notes, p_staff_id, COALESCE(p_movement_at, NOW()));
  END IF;

  RETURN jsonb_build_object(
    'applied', v_qty, 'requested', COALESCE(p_qty, 0),
    'physical', r.quantity_physical, 'available', r.quantity_available);
END;
$$;

-- ---------------------------------------------------
-- One-time conversion of existing open orders (runs once)
-- ---------------------------------------------------
--  * Orders already waybilled / at a park: their reserved goods have
--    physically left the warehouse → deducted and listed in Goods in Transit
--  * Partially paid orders: goods are with the customer → sold now
--  * Delivered (unpaid) orders: deducted on payment from the warehouse
--    that held the reservation
--  * Everything else: reservation simply released back to available
CREATE TABLE IF NOT EXISTS app_migrations (
  key TEXT PRIMARY KEY,
  applied_at TIMESTAMPTZ DEFAULT NOW()
);

DO $$
DECLARE rec RECORD;
BEGIN
  IF EXISTS (SELECT 1 FROM app_migrations WHERE key = 'inventory_v2_no_reservations') THEN
    RETURN;
  END IF;

  FOR rec IN
    WITH net AS (
      SELECT m.reference_id AS order_id, m.product_id, m.warehouse_id,
             SUM(CASE
                   WHEN m.movement_type = 'reserve' THEN ABS(m.quantity)
                   WHEN m.movement_type IN ('sale','release','return','damage','missing','return_inspection','reserve_out')
                     THEN -ABS(m.quantity)
                   ELSE 0 END) AS qty
        FROM inventory_movements m
       WHERE m.reference_type = 'order'
         AND m.product_id IS NOT NULL AND m.warehouse_id IS NOT NULL
       GROUP BY 1, 2, 3
    )
    SELECT n.order_id, n.product_id, n.warehouse_id, n.qty::INT AS qty,
           o.status, o.order_number, o.state, o.business_id,
           COALESCE(p.name, o.product_name, 'Unknown') AS product_name,
           w.state AS wh_state
      FROM net n
      JOIN orders o ON o.id = n.order_id
      LEFT JOIN products p ON p.id = n.product_id
      LEFT JOIN warehouses w ON w.id = n.warehouse_id
     WHERE n.qty > 0
  LOOP
    IF rec.status IN ('waybilled', 'arrived_at_park', 'picked_up_from_park', 'sent_to_park') THEN
      UPDATE inventory SET
        quantity_physical = GREATEST(0, COALESCE(quantity_physical, 0) - rec.qty),
        quantity_reserved = GREATEST(0, COALESCE(quantity_reserved, 0) - rec.qty)
       WHERE product_id = rec.product_id AND warehouse_id = rec.warehouse_id;
      INSERT INTO inventory_movements (product_id, warehouse_id, business_id, movement_type, quantity,
                                       reference_id, reference_type, notes)
        VALUES (rec.product_id, rec.warehouse_id, rec.business_id, 'waybill_out', -rec.qty,
                rec.order_id, 'order', 'Converted to Goods in Transit — ' || rec.order_number);
      INSERT INTO stock_in_transit (product_id, product_name, quantity, deducted_qty, order_id, order_number,
                                    business_id, from_warehouse_id, destination_state, destination_type, created_by_name)
        VALUES (rec.product_id, rec.product_name, rec.qty, rec.qty, rec.order_id, rec.order_number,
                rec.business_id, rec.warehouse_id, rec.state, 'customer', 'System (inventory v2 conversion)');

    ELSIF rec.status = 'partially_paid' THEN
      UPDATE inventory SET
        quantity_physical = GREATEST(0, COALESCE(quantity_physical, 0) - rec.qty),
        quantity_reserved = GREATEST(0, COALESCE(quantity_reserved, 0) - rec.qty),
        quantity_sold     = COALESCE(quantity_sold, 0) + rec.qty
       WHERE product_id = rec.product_id AND warehouse_id = rec.warehouse_id;
      INSERT INTO inventory_movements (product_id, warehouse_id, business_id, movement_type, quantity,
                                       reference_id, reference_type, notes)
        VALUES (rec.product_id, rec.warehouse_id, rec.business_id, 'sale', -rec.qty,
                rec.order_id, 'order', 'Sold (part-paid, inventory v2 conversion) — ' || rec.order_number);
      UPDATE orders SET stock_source = 'warehouse', stock_warehouse_id = rec.warehouse_id,
                        stock_deducted_at = NOW()
       WHERE id = rec.order_id;

    ELSIF rec.status = 'delivered'
       OR (rec.status IN ('received_at_warehouse', 'processing', 'customer_rescheduled') AND rec.wh_state = rec.state) THEN
      UPDATE orders SET stock_source = 'warehouse', stock_warehouse_id = rec.warehouse_id
       WHERE id = rec.order_id AND stock_source IS NULL;
    END IF;
  END LOOP;

  -- Release every remaining reservation: sellable = on the shelf,
  -- minus anything waiting for inspection or repair
  UPDATE inventory SET
    quantity_reserved  = 0,
    quantity_available = GREATEST(0, COALESCE(quantity_physical, 0)
                                     - COALESCE(quantity_inspection, 0)
                                     - COALESCE(quantity_repair, 0));

  INSERT INTO app_migrations (key) VALUES ('inventory_v2_no_reservations');
END;
$$;

-- ===================================================
-- Inventory access: which warehouses a staff member sees
-- ===================================================
-- Empty = every warehouse. The CEO switches warehouses on/off per
-- Inventory officer / Operations Manager in Staff Management.
ALTER TABLE staff_users
  ADD COLUMN IF NOT EXISTS assigned_warehouse_ids UUID[] DEFAULT '{}';

-- ===================================================
-- Inventory v4 — stock by variation (colour / size)
-- ===================================================
-- Each product's stock in a warehouse can be split into variations
-- (colour + size). The variation counts plus "no colour/size recorded"
-- always add up to the warehouse's good stock:
--
--   quantity_available = SUM(inventory_variants.quantity) + unassigned
--
-- Existing stock starts as unassigned and can be split later.
-- inventory_apply() now takes a colour/size: a sale of "Black / L"
-- deducts that variation (then unassigned stock if the variation is
-- short), all in the same locked transaction as before.

CREATE OR REPLACE FUNCTION inventory_variant_key(p_color TEXT, p_size TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $$
  SELECT lower(regexp_replace(trim(coalesce(p_color, '')), '\s+', ' ', 'g'))
      || '|' ||
         lower(regexp_replace(trim(coalesce(p_size, '')), '\s+', ' ', 'g'))
$$;

CREATE TABLE IF NOT EXISTS inventory_variants (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  product_id UUID NOT NULL REFERENCES products(id),
  warehouse_id UUID NOT NULL REFERENCES warehouses(id),
  business_id UUID REFERENCES businesses(id),
  variant_key TEXT NOT NULL,
  color TEXT,
  size TEXT,
  quantity INT NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (product_id, warehouse_id, variant_key)
);
CREATE INDEX IF NOT EXISTS idx_inv_variants_product ON inventory_variants(product_id);

-- Variation on the records that move stock around
ALTER TABLE inventory_movements ADD COLUMN IF NOT EXISTS color TEXT, ADD COLUMN IF NOT EXISTS size TEXT;
ALTER TABLE warehouse_transfers ADD COLUMN IF NOT EXISTS color TEXT, ADD COLUMN IF NOT EXISTS size TEXT;
ALTER TABLE returns             ADD COLUMN IF NOT EXISTS color TEXT, ADD COLUMN IF NOT EXISTS size TEXT;
ALTER TABLE damaged_goods       ADD COLUMN IF NOT EXISTS color TEXT, ADD COLUMN IF NOT EXISTS size TEXT;
ALTER TABLE stock_count_lines   ADD COLUMN IF NOT EXISTS color TEXT, ADD COLUMN IF NOT EXISTS size TEXT;

-- Replace the stock function (new colour/size parameters). The old
-- signature is dropped first so the app never sees two versions.
DROP FUNCTION IF EXISTS inventory_apply(UUID, UUID, UUID, INT, INT, INT, INT, INT, TEXT, INT, UUID, TEXT, TEXT, UUID, NUMERIC, TEXT, TIMESTAMPTZ, BOOLEAN);

CREATE OR REPLACE FUNCTION inventory_apply(
  p_product_id UUID,
  p_warehouse_id UUID,
  p_business_id UUID DEFAULT NULL,
  p_qty INT DEFAULT 0,
  p_sold INT DEFAULT 0,
  p_damaged INT DEFAULT 0,
  p_returned INT DEFAULT 0,
  p_inspection INT DEFAULT 0,
  p_movement_type TEXT DEFAULT NULL,
  p_movement_qty INT DEFAULT NULL,
  p_reference_id UUID DEFAULT NULL,
  p_reference_type TEXT DEFAULT NULL,
  p_notes TEXT DEFAULT NULL,
  p_staff_id UUID DEFAULT NULL,
  p_unit_cost NUMERIC DEFAULT NULL,
  p_supplier TEXT DEFAULT NULL,
  p_movement_at TIMESTAMPTZ DEFAULT NULL,
  p_clamp BOOLEAN DEFAULT false,
  p_color TEXT DEFAULT NULL,
  p_size TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  r inventory%ROWTYPE;
  v_qty INT := COALESCE(p_qty, 0);
  v_insp INT := COALESCE(p_inspection, 0);
  v_color TEXT := NULLIF(trim(coalesce(p_color, '')), '');
  v_size TEXT := NULLIF(trim(coalesce(p_size, '')), '');
  v_key TEXT := NULL;
  v_label TEXT := NULL;
  v_var_qty INT := 0;
  v_assigned INT := 0;
  v_unassigned INT := 0;
  v_delta INT;
  v_cap INT;
  v_from_var INT := 0;
  v_from_un INT := 0;
  v_name TEXT;
  v_wh TEXT;
BEGIN
  IF p_product_id IS NULL OR p_warehouse_id IS NULL THEN
    RAISE EXCEPTION 'A product and a warehouse are needed for a stock change';
  END IF;
  IF v_color IS NOT NULL OR v_size IS NOT NULL THEN
    v_key := inventory_variant_key(v_color, v_size);
    v_label := concat_ws(' / ', v_color, v_size);
  END IF;

  SELECT * INTO r FROM inventory
   WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id
   FOR UPDATE;

  IF NOT FOUND THEN
    IF v_qty - v_insp < 0 OR v_insp <> 0 THEN
      IF p_clamp THEN
        RETURN jsonb_build_object('applied', 0, 'requested', v_qty, 'physical', 0, 'available', 0,
                                  'variant', v_label, 'from_variant', 0, 'from_unassigned', 0);
      END IF;
      SELECT name INTO v_name FROM products WHERE id = p_product_id;
      SELECT name INTO v_wh FROM warehouses WHERE id = p_warehouse_id;
      RAISE EXCEPTION 'No stock of % in %', COALESCE(v_name, 'this product'), COALESCE(v_wh, 'this warehouse');
    END IF;
    INSERT INTO inventory (product_id, warehouse_id, business_id)
      VALUES (p_product_id, p_warehouse_id, p_business_id)
      ON CONFLICT (product_id, warehouse_id) DO NOTHING;
    SELECT * INTO r FROM inventory
     WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id
     FOR UPDATE;
  END IF;

  -- The inventory row lock above serialises every variant change for
  -- this product + warehouse (all of them go through this function)
  SELECT COALESCE(SUM(quantity), 0) INTO v_assigned FROM inventory_variants
   WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id;
  v_unassigned := GREATEST(COALESCE(r.quantity_available, 0) - v_assigned, 0);
  IF v_key IS NOT NULL THEN
    SELECT quantity INTO v_var_qty FROM inventory_variants
     WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id AND variant_key = v_key;
    v_var_qty := COALESCE(v_var_qty, 0);
  END IF;

  -- Change to sellable stock. Never below zero: the named variation,
  -- then stock with no colour/size recorded, must cover what leaves.
  v_delta := v_qty - v_insp;
  IF v_delta < 0 THEN
    v_cap := LEAST(v_unassigned + v_var_qty, GREATEST(COALESCE(r.quantity_available, 0), 0));
    IF -v_delta > v_cap THEN
      IF p_clamp AND v_insp = 0 THEN
        v_qty := -v_cap;
        v_delta := v_qty;
      ELSE
        SELECT name INTO v_name FROM products WHERE id = p_product_id;
        SELECT name INTO v_wh FROM warehouses WHERE id = p_warehouse_id;
        IF v_key IS NULL AND v_assigned > 0 THEN
          RAISE EXCEPTION 'Only % of % in % has no colour/size recorded — choose the colour/size',
            v_cap, COALESCE(v_name, 'this product'), COALESCE(v_wh, 'this warehouse');
        END IF;
        RAISE EXCEPTION 'Not enough stock: only % of % available in %',
          v_cap,
          COALESCE(v_name, 'this product') || CASE WHEN v_label IS NOT NULL THEN ' (' || v_label || ')' ELSE '' END,
          COALESCE(v_wh, 'this warehouse');
      END IF;
    END IF;
    v_from_var := LEAST(v_var_qty, -v_delta);
    v_from_un := -v_delta - v_from_var;
  END IF;
  IF COALESCE(r.quantity_inspection, 0) + v_insp < 0 THEN
    RAISE EXCEPTION 'Not enough units in inspection for this change';
  END IF;

  UPDATE inventory SET
    quantity_physical   = COALESCE(quantity_physical, 0) + v_qty,
    quantity_available  = COALESCE(quantity_available, 0) + v_qty - v_insp,
    quantity_inspection = COALESCE(quantity_inspection, 0) + v_insp,
    quantity_sold       = COALESCE(quantity_sold, 0) + COALESCE(p_sold, 0),
    quantity_damaged    = COALESCE(quantity_damaged, 0) + COALESCE(p_damaged, 0),
    quantity_returned   = COALESCE(quantity_returned, 0) + COALESCE(p_returned, 0),
    business_id         = COALESCE(business_id, p_business_id),
    updated_at          = NOW()
  WHERE id = r.id
  RETURNING * INTO r;

  IF v_key IS NOT NULL THEN
    IF v_delta > 0 THEN
      INSERT INTO inventory_variants (product_id, warehouse_id, business_id, variant_key, color, size, quantity)
        VALUES (p_product_id, p_warehouse_id, r.business_id, v_key, v_color, v_size, v_delta)
      ON CONFLICT (product_id, warehouse_id, variant_key)
        DO UPDATE SET quantity = inventory_variants.quantity + EXCLUDED.quantity, updated_at = NOW();
    ELSIF v_from_var > 0 THEN
      UPDATE inventory_variants SET quantity = quantity - v_from_var, updated_at = NOW()
       WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id AND variant_key = v_key;
    END IF;
  END IF;

  IF p_movement_type IS NOT NULL THEN
    INSERT INTO inventory_movements (
      product_id, warehouse_id, business_id, movement_type, quantity,
      reference_id, reference_type, unit_cost, total_cost, supplier, notes,
      staff_id, created_at, color, size)
    VALUES (
      p_product_id, p_warehouse_id, COALESCE(r.business_id, p_business_id), p_movement_type,
      COALESCE(p_movement_qty, v_qty),
      p_reference_id, p_reference_type, p_unit_cost,
      CASE WHEN p_unit_cost IS NULL THEN NULL ELSE p_unit_cost * ABS(v_qty) END,
      p_supplier, p_notes, p_staff_id, COALESCE(p_movement_at, NOW()), v_color, v_size);
  END IF;

  RETURN jsonb_build_object(
    'applied', v_qty, 'requested', COALESCE(p_qty, 0),
    'physical', r.quantity_physical, 'available', r.quantity_available,
    'variant', v_label, 'from_variant', v_from_var, 'from_unassigned', v_from_un);
END;
$$;

-- Move units between variations without changing the total — used to
-- split "no colour/size recorded" stock, or to correct a colour.
-- A NULL colour+size on either side means "no colour/size recorded".
CREATE OR REPLACE FUNCTION inventory_move_variant(
  p_product_id UUID,
  p_warehouse_id UUID,
  p_qty INT,
  p_from_color TEXT DEFAULT NULL,
  p_from_size TEXT DEFAULT NULL,
  p_to_color TEXT DEFAULT NULL,
  p_to_size TEXT DEFAULT NULL,
  p_staff_id UUID DEFAULT NULL,
  p_notes TEXT DEFAULT NULL
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  r inventory%ROWTYPE;
  v_from_c TEXT := NULLIF(trim(coalesce(p_from_color, '')), '');
  v_from_s TEXT := NULLIF(trim(coalesce(p_from_size, '')), '');
  v_to_c TEXT := NULLIF(trim(coalesce(p_to_color, '')), '');
  v_to_s TEXT := NULLIF(trim(coalesce(p_to_size, '')), '');
  v_from_key TEXT;
  v_to_key TEXT;
  v_have INT;
  v_assigned INT;
BEGIN
  IF COALESCE(p_qty, 0) <= 0 THEN RAISE EXCEPTION 'Enter a quantity greater than zero'; END IF;
  IF v_from_c IS NOT NULL OR v_from_s IS NOT NULL THEN v_from_key := inventory_variant_key(v_from_c, v_from_s); END IF;
  IF v_to_c IS NOT NULL OR v_to_s IS NOT NULL THEN v_to_key := inventory_variant_key(v_to_c, v_to_s); END IF;
  IF v_from_key IS NOT DISTINCT FROM v_to_key THEN RAISE EXCEPTION 'Choose a different variation to move to'; END IF;

  SELECT * INTO r FROM inventory WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'No stock of this product in this warehouse'; END IF;
  SELECT COALESCE(SUM(quantity), 0) INTO v_assigned FROM inventory_variants
   WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id;

  IF v_from_key IS NULL THEN
    v_have := GREATEST(COALESCE(r.quantity_available, 0) - v_assigned, 0);
  ELSE
    SELECT quantity INTO v_have FROM inventory_variants
     WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id AND variant_key = v_from_key;
    v_have := COALESCE(v_have, 0);
  END IF;
  IF v_have < p_qty THEN
    RAISE EXCEPTION 'Only % unit(s) in that variation to move', v_have;
  END IF;

  IF v_from_key IS NOT NULL THEN
    UPDATE inventory_variants SET quantity = quantity - p_qty, updated_at = NOW()
     WHERE product_id = p_product_id AND warehouse_id = p_warehouse_id AND variant_key = v_from_key;
  END IF;
  IF v_to_key IS NOT NULL THEN
    INSERT INTO inventory_variants (product_id, warehouse_id, business_id, variant_key, color, size, quantity)
      VALUES (p_product_id, p_warehouse_id, r.business_id, v_to_key, v_to_c, v_to_s, p_qty)
    ON CONFLICT (product_id, warehouse_id, variant_key)
      DO UPDATE SET quantity = inventory_variants.quantity + EXCLUDED.quantity, updated_at = NOW();
  END IF;

  INSERT INTO inventory_movements (product_id, warehouse_id, business_id, movement_type, quantity, notes, staff_id, color, size)
    VALUES (p_product_id, p_warehouse_id, r.business_id, 'variant_reassign', 0,
            p_qty || ' moved from ' || COALESCE(NULLIF(concat_ws(' / ', v_from_c, v_from_s), ''), 'no colour/size')
              || ' to ' || COALESCE(NULLIF(concat_ws(' / ', v_to_c, v_to_s), ''), 'no colour/size')
              || COALESCE(' — ' || p_notes, ''),
            p_staff_id, v_to_c, v_to_s);

  RETURN jsonb_build_object('moved', p_qty);
END;
$$;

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
