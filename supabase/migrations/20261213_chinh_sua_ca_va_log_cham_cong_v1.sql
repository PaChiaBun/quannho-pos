-- =============================================================================
-- Migration: 20261213_chinh_sua_ca_va_log_cham_cong_v1.sql
-- Mô tả:
--   1. Mở rộng public.staff_shifts để lưu giờ chấm gốc & điều chỉnh thời gian:
--      - original_clock_in, original_clock_out (giữ nguyên mốc chấm thực tế ban đầu)
--      - time_adjustment_minutes (số phút quản lý cộng/trừ thêm, âm hoặc dương)
--      - late_waived (miễn phạt đi muộn)
--      - last_adjusted_at, last_adjusted_by_name, last_adjustment_reason
--   2. Tạo bảng kiểm toán APPEND-ONLY public.staff_shift_adjustments (cô lập store_id):
--      - Ghi đầy đủ lịch sử cộng/trừ phút, sửa giờ, chốt hộ, thêm ca bù, duyệt OT,
--        miễn phạt muộn kèm lý do bắt buộc & tên người thực hiện.
--      - Nhân viên xem được minh bạch ngay trên màn Chấm công & Lương của tôi.
--   3. Hàm phân quyền & khoá kỳ lương:
--      - shift_manager_actor_v1(p_store_id): nhận diện Chủ quán / Quản lý (kể cả tên
--        vai trò tiếng Việt như "Quản lý nhà hàng", "Quản lý ca").
--      - is_shift_date_payroll_locked_v1(p_store_id, p_clock_in): chặn sửa/xoá ca
--        rơi vào kỳ lương đã duyệt/đã trả (approved/paid).
--   4. RPC SECURITY DEFINER:
--      - adjust_staff_shift_v1(...): cộng/trừ thời gian, sửa giờ vào/ra, chốt ca hộ,
--        xác nhận quên chốt, miễn phạt đi muộn — ghi log atomic.
--      - approve_shift_ot_v1(...): duyệt OT và ghi nhật ký staff_shift_adjustments.
--      - create_manual_shift_v1(...): thêm ca bù khi nhân viên quên chấm công.
--   5. Trigger bảo vệ trg_guard_staff_shifts_manager_v1:
--      - Chặn sửa/xoá ca thuộc kỳ lương đã duyệt/trả; chặn nhân viên thường tự sửa
--        các cột quản lý / giờ ca đã chốt.
-- Rollback: 20261213_chinh_sua_ca_va_log_cham_cong_v1_ROLLBACK.sql
-- =============================================================================

BEGIN;

-- Preflight: kiểm tra phụ thuộc bắt buộc
DO $pf$
BEGIN
  IF to_regclass('public.staff_shifts') IS NULL THEN
    RAISE EXCEPTION 'PREFLIGHT: thiếu bảng public.staff_shifts';
  END IF;
  IF to_regprocedure('public.verify_staff_qr_membership_v4(uuid,boolean,boolean)') IS NULL THEN
    RAISE EXCEPTION 'PREFLIGHT: thiếu public.verify_staff_qr_membership_v4';
  END IF;
  RAISE NOTICE 'PREFLIGHT chinh_sua_ca_va_log_cham_cong_v1: OK';
END
$pf$;

-- 1. Bổ sung cột trên public.staff_shifts (idempotent)
ALTER TABLE public.staff_shifts
  ADD COLUMN IF NOT EXISTS original_clock_in       TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS original_clock_out      TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS time_adjustment_minutes INTEGER     NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS late_waived             BOOLEAN     NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS last_adjusted_at        TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS last_adjusted_by_name   TEXT,
  ADD COLUMN IF NOT EXISTS last_adjustment_reason  TEXT;

-- 2. Bảng lịch sử điều chỉnh ca làm việc (APPEND-ONLY cho client, cô lập store_id)
CREATE TABLE IF NOT EXISTS public.staff_shift_adjustments (
  id                UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id          UUID        NOT NULL,
  shift_id          UUID        NOT NULL REFERENCES public.staff_shifts(id) ON DELETE CASCADE,
  user_id           UUID        NOT NULL,
  action_type       TEXT        NOT NULL CHECK (action_type IN (
                      'add_remove_minutes',
                      'edit_clock_time',
                      'close_shift_manual',
                      'override_forgot',
                      'approve_ot',
                      'waive_late',
                      'create_manual_shift',
                      'reassign_shift'
                    )),
  delta_minutes     INTEGER     NOT NULL DEFAULT 0,
  old_clock_in      TIMESTAMPTZ,
  old_clock_out     TIMESTAMPTZ,
  new_clock_in      TIMESTAMPTZ,
  new_clock_out     TIMESTAMPTZ,
  reason            TEXT        NOT NULL CHECK (length(trim(reason)) > 0),
  adjusted_by       UUID,
  adjusted_by_name  TEXT        NOT NULL DEFAULT 'Quản lý',
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_staff_shift_adjustments_shift
  ON public.staff_shift_adjustments (shift_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_staff_shift_adjustments_store_user
  ON public.staff_shift_adjustments (store_id, user_id, created_at DESC);

ALTER TABLE public.staff_shift_adjustments ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.staff_shift_adjustments FROM PUBLIC;
GRANT SELECT ON public.staff_shift_adjustments TO anon, authenticated, service_role;
GRANT INSERT, UPDATE, DELETE ON public.staff_shift_adjustments TO service_role;

DROP POLICY IF EXISTS staff_shift_adjustments_select_v1 ON public.staff_shift_adjustments;
CREATE POLICY staff_shift_adjustments_select_v1
  ON public.staff_shift_adjustments
  FOR SELECT
  TO anon, authenticated
  USING (store_id = (SELECT public.current_store_id()));

-- 3. Hàm nhận diện Chủ quán / Quản lý (hỗ trợ chuẩn canonical tiếng Việt & tiếng Anh)
CREATE OR REPLACE FUNCTION public.shift_manager_actor_v1(
  p_store_id UUID,
  OUT uid        UUID,
  OUT is_owner   BOOLEAN,
  OUT is_manager BOOLEAN,
  OUT actor_name TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_m      RECORD;
  v_role   TEXT;
  v_name   TEXT;
BEGIN
  uid        := NULL;
  is_owner   := FALSE;
  is_manager := FALSE;
  actor_name := NULL;

  BEGIN
    SELECT * INTO v_m
    FROM public.verify_staff_qr_membership_v4(p_store_id, FALSE, FALSE);
  EXCEPTION WHEN OTHERS THEN
    RETURN;
  END;

  uid    := v_m.member_user_id;
  v_role := lower(trim(COALESCE(v_m.member_role, '')));

  is_owner := COALESCE(v_m.is_owner_member, FALSE)
    OR v_role IN ('owner', 'chủ quán', 'chu quan', 'chủ cửa hàng', 'chu cua hang');

  is_manager := is_owner
    OR v_role IN ('manager', 'admin', 'quản lý', 'quan ly', 'ql', 'quản trị', 'quan tri')
    OR v_role LIKE '%quản lý%'
    OR v_role LIKE '%quan ly%'
    OR v_role LIKE '%manager%'
    OR v_role LIKE '%quản trị%'
    OR v_role LIKE '%quan tri%';

  IF uid IS NOT NULL THEN
    SELECT COALESCE(
      NULLIF(trim(sm.name), ''),
      NULLIF(trim(ua.display_name), '')
    )
    INTO v_name
    FROM (SELECT uid AS id) u
    LEFT JOIN public.staff_members sm ON sm.id = u.id AND sm.store_id = p_store_id
    LEFT JOIN public.user_accounts ua ON ua.id = u.id;
    actor_name := v_name;
  END IF;
END
$fn$;

REVOKE ALL ON FUNCTION public.shift_manager_actor_v1(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.shift_manager_actor_v1(UUID) TO anon, authenticated, service_role;

-- 4. Kiểm tra ngày ca làm có rơi vào kỳ lương đã duyệt/đã trả hay không
CREATE OR REPLACE FUNCTION public.is_shift_date_payroll_locked_v1(
  p_store_id UUID,
  p_clock_in TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_local_date DATE;
BEGIN
  IF p_store_id IS NULL OR p_clock_in IS NULL THEN
    RETURN FALSE;
  END IF;
  IF to_regclass('public.payroll_periods') IS NULL THEN
    RETURN FALSE;
  END IF;
  v_local_date := (p_clock_in AT TIME ZONE 'Asia/Ho_Chi_Minh')::DATE;
  RETURN EXISTS (
    SELECT 1
    FROM public.payroll_periods pp
    WHERE pp.store_id = p_store_id
      AND pp.status IN ('approved', 'paid')
      AND v_local_date >= pp.from_date
      AND v_local_date <= pp.to_date
  );
END
$fn$;

REVOKE ALL ON FUNCTION public.is_shift_date_payroll_locked_v1(UUID, TIMESTAMPTZ) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_shift_date_payroll_locked_v1(UUID, TIMESTAMPTZ) TO anon, authenticated, service_role;

-- 5. RPC điều chỉnh ca (cộng/trừ phút, sửa giờ vào/ra, chốt hộ, miễn phạt muộn) + ghi log minh bạch
CREATE OR REPLACE FUNCTION public.adjust_staff_shift_v1(
  p_store_id      UUID,
  p_shift_id      UUID,
  p_reason        TEXT,
  p_delta_minutes INTEGER     DEFAULT 0,
  p_new_clock_in  TIMESTAMPTZ DEFAULT NULL,
  p_new_clock_out TIMESTAMPTZ DEFAULT NULL,
  p_waive_late    BOOLEAN     DEFAULT NULL,
  p_clear_forgot  BOOLEAN     DEFAULT TRUE,
  p_action_type   TEXT        DEFAULT NULL,
  p_actor_name    TEXT        DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_is_admin      BOOLEAN := current_user IN ('postgres', 'supabase_admin', 'service_role');
  v_jwt_role      TEXT    := NULLIF(current_setting('request.jwt.claim.role', true), '');
  v_actor         RECORD;
  v_actor_uid     UUID    := NULL;
  v_actor_label   TEXT;
  v_reason        TEXT    := trim(COALESCE(p_reason, ''));
  v_delta         INTEGER := COALESCE(p_delta_minutes, 0);
  v_shift         RECORD;
  v_eff_in        TIMESTAMPTZ;
  v_eff_out       TIMESTAMPTZ;
  v_orig_in       TIMESTAMPTZ;
  v_orig_out      TIMESTAMPTZ;
  v_new_adj_min   INTEGER;
  v_raw_mins      INTEGER;
  v_billable_mins INTEGER;
  v_action        TEXT;
  v_adj_id        UUID;
  v_new_late_waiv BOOLEAN;
  v_new_forgot    BOOLEAN;
  v_has_time_edit BOOLEAN;
BEGIN
  IF v_jwt_role = 'service_role' THEN
    v_is_admin := TRUE;
  END IF;

  IF p_store_id IS NULL OR p_shift_id IS NULL THEN
    RAISE EXCEPTION 'SHIFT_INVALID_INPUT: Thiếu mã quán hoặc mã ca làm việc' USING ERRCODE = '22023';
  END IF;

  IF length(v_reason) = 0 THEN
    RAISE EXCEPTION 'SHIFT_REASON_REQUIRED: Vui lòng nhập lý do điều chỉnh để nhân viên đối chiếu' USING ERRCODE = '22023';
  END IF;

  IF length(v_reason) > 400 THEN
    v_reason := left(v_reason, 400);
  END IF;

  IF v_delta < -720 OR v_delta > 720 THEN
    RAISE EXCEPTION 'SHIFT_DELTA_OUT_OF_RANGE: Mỗi lần chỉ cộng hoặc trừ tối đa 12 giờ (720 phút)' USING ERRCODE = '22023';
  END IF;

  IF NOT v_is_admin THEN
    SELECT * INTO v_actor FROM public.shift_manager_actor_v1(p_store_id);
    IF NOT COALESCE(v_actor.is_manager, FALSE) THEN
      RAISE EXCEPTION 'SHIFT_MANAGER_ONLY: Chỉ Chủ quán hoặc Quản lý được chỉnh sửa ca làm việc' USING ERRCODE = '42501';
    END IF;
    v_actor_uid := v_actor.uid;
    v_actor_label := COALESCE(
      NULLIF(trim(v_actor.actor_name), ''),
      NULLIF(trim(p_actor_name), ''),
      CASE WHEN v_actor.is_owner THEN 'Chủ quán' ELSE 'Quản lý' END
    );
  ELSE
    v_actor_label := COALESCE(NULLIF(trim(p_actor_name), ''), 'Quản lý');
  END IF;

  SELECT * INTO v_shift
  FROM public.staff_shifts
  WHERE id = p_shift_id AND store_id = p_store_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SHIFT_NOT_FOUND: Không tìm thấy ca làm việc trong quán này' USING ERRCODE = 'P0002';
  END IF;

  v_eff_in  := COALESCE(p_new_clock_in, v_shift.clock_in);
  v_eff_out := COALESCE(p_new_clock_out, v_shift.clock_out);

  IF public.is_shift_date_payroll_locked_v1(p_store_id, v_shift.clock_in)
     OR public.is_shift_date_payroll_locked_v1(p_store_id, v_eff_in) THEN
    RAISE EXCEPTION 'SHIFT_PAYROLL_LOCKED: Kỳ lương chứa ca này đã duyệt hoặc đã trả, không thể chỉnh sửa' USING ERRCODE = '42501';
  END IF;

  IF v_eff_out IS NOT NULL AND v_eff_out <= v_eff_in THEN
    RAISE EXCEPTION 'SHIFT_INVALID_RANGE: Giờ ra ca phải sau giờ vào ca' USING ERRCODE = '22023';
  END IF;

  v_new_adj_min := COALESCE(v_shift.time_adjustment_minutes, 0) + v_delta;

  IF v_eff_out IS NOT NULL THEN
    v_raw_mins := FLOOR(EXTRACT(EPOCH FROM (v_eff_out - v_eff_in)) / 60.0)::INTEGER;
    IF v_raw_mins > 1440 THEN
      RAISE EXCEPTION 'SHIFT_TOO_LONG: Thời lượng một ca không được vượt quá 24 giờ' USING ERRCODE = '22023';
    END IF;
    v_billable_mins := v_raw_mins + v_new_adj_min;
    IF v_billable_mins < 0 THEN
      RAISE EXCEPTION 'SHIFT_NEGATIVE_DURATION: Tổng thời gian sau điều chỉnh không thể âm' USING ERRCODE = '22023';
    END IF;
    IF v_billable_mins > 1440 THEN
      RAISE EXCEPTION 'SHIFT_TOO_LONG: Tổng thời gian sau điều chỉnh không được vượt quá 24 giờ' USING ERRCODE = '22023';
    END IF;
  END IF;

  v_has_time_edit := (p_new_clock_in IS NOT NULL AND p_new_clock_in IS DISTINCT FROM v_shift.clock_in)
                  OR (p_new_clock_out IS NOT NULL AND p_new_clock_out IS DISTINCT FROM v_shift.clock_out);

  v_orig_in := CASE
    WHEN p_new_clock_in IS NOT NULL AND p_new_clock_in IS DISTINCT FROM v_shift.clock_in
      THEN COALESCE(v_shift.original_clock_in, v_shift.clock_in)
    ELSE v_shift.original_clock_in
  END;

  v_orig_out := CASE
    WHEN p_new_clock_out IS NOT NULL AND p_new_clock_out IS DISTINCT FROM v_shift.clock_out
      THEN COALESCE(v_shift.original_clock_out, v_shift.clock_out)
    ELSE v_shift.original_clock_out
  END;

  v_new_late_waiv := COALESCE(p_waive_late, COALESCE(v_shift.late_waived, FALSE));
  v_new_forgot := CASE
    WHEN COALESCE(p_clear_forgot, TRUE) AND v_eff_out IS NOT NULL THEN FALSE
    ELSE COALESCE(v_shift.is_forgot_clockout, FALSE)
  END;

  -- Xác định loại hành động chuẩn cho log hiển thị minh bạch với nhân viên
  v_action := NULLIF(trim(COALESCE(p_action_type, '')), '');
  IF v_action IS NULL THEN
    IF v_shift.clock_out IS NULL AND p_new_clock_out IS NOT NULL THEN
      v_action := 'close_shift_manual';
    ELSIF COALESCE(v_shift.is_forgot_clockout, FALSE) AND p_new_clock_out IS NOT NULL THEN
      v_action := 'override_forgot';
    ELSIF v_has_time_edit THEN
      v_action := 'edit_clock_time';
    ELSIF v_delta <> 0 THEN
      v_action := 'add_remove_minutes';
    ELSIF p_waive_late IS NOT NULL THEN
      v_action := 'waive_late';
    ELSE
      v_action := 'override_forgot';
    END IF;
  END IF;

  UPDATE public.staff_shifts
  SET clock_in                = v_eff_in,
      clock_out               = v_eff_out,
      original_clock_in       = v_orig_in,
      original_clock_out      = v_orig_out,
      time_adjustment_minutes = v_new_adj_min,
      late_waived             = v_new_late_waiv,
      is_manager_overridden   = TRUE,
      is_forgot_clockout      = v_new_forgot,
      override_reason         = v_reason,
      override_by             = v_actor_label,
      last_adjusted_at        = NOW(),
      last_adjusted_by_name   = v_actor_label,
      last_adjustment_reason  = v_reason
  WHERE id = p_shift_id AND store_id = p_store_id;

  INSERT INTO public.staff_shift_adjustments (
    store_id, shift_id, user_id, action_type, delta_minutes,
    old_clock_in, old_clock_out, new_clock_in, new_clock_out,
    reason, adjusted_by, adjusted_by_name
  )
  VALUES (
    p_store_id, p_shift_id, v_shift.user_id, v_action, v_delta,
    v_shift.clock_in, v_shift.clock_out, v_eff_in, v_eff_out,
    v_reason, v_actor_uid, v_actor_label
  )
  RETURNING id INTO v_adj_id;

  BEGIN
    INSERT INTO public.app_logs (
      store_id, device_id, staff_name, level, tag, message, details, created_at
    )
    VALUES (
      p_store_id,
      'POS_APP',
      v_actor_label,
      'INFO',
      'STAFF_SHIFT_AUDIT',
      format('Điều chỉnh ca (%s) cho nhân viên', v_action),
      format('Shift: %s | Delta: %s phút | Lý do: %s | Người chỉnh: %s', p_shift_id, v_delta, v_reason, v_actor_label),
      NOW()
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'shift_id', p_shift_id,
    'adjustment_id', v_adj_id,
    'action_type', v_action,
    'clock_in', v_eff_in,
    'clock_out', v_eff_out,
    'time_adjustment_minutes', v_new_adj_min,
    'late_waived', v_new_late_waiv,
    'adjusted_by_name', v_actor_label
  );
END
$fn$;

REVOKE ALL ON FUNCTION public.adjust_staff_shift_v1(UUID, UUID, TEXT, INTEGER, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, BOOLEAN, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.adjust_staff_shift_v1(UUID, UUID, TEXT, INTEGER, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, BOOLEAN, TEXT, TEXT)
  TO anon, authenticated, service_role;

-- 6. RPC duyệt OT và ghi đồng thời vào bảng log minh bạch staff_shift_adjustments
CREATE OR REPLACE FUNCTION public.approve_shift_ot_v1(
  p_store_id   UUID,
  p_shift_id   UUID,
  p_reason     TEXT,
  p_actor_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_is_admin    BOOLEAN := current_user IN ('postgres', 'supabase_admin', 'service_role');
  v_jwt_role    TEXT    := NULLIF(current_setting('request.jwt.claim.role', true), '');
  v_actor       RECORD;
  v_actor_uid   UUID    := NULL;
  v_actor_label TEXT;
  v_reason      TEXT    := trim(COALESCE(p_reason, ''));
  v_shift       RECORD;
  v_adj_id      UUID;
BEGIN
  IF v_jwt_role = 'service_role' THEN
    v_is_admin := TRUE;
  END IF;

  IF length(v_reason) = 0 THEN
    RAISE EXCEPTION 'SHIFT_REASON_REQUIRED: Vui lòng nhập lý do duyệt tăng ca (OT)' USING ERRCODE = '22023';
  END IF;

  IF NOT v_is_admin THEN
    SELECT * INTO v_actor FROM public.shift_manager_actor_v1(p_store_id);
    IF NOT COALESCE(v_actor.is_manager, FALSE) THEN
      RAISE EXCEPTION 'SHIFT_MANAGER_ONLY: Chỉ Chủ quán hoặc Quản lý được duyệt tăng ca (OT)' USING ERRCODE = '42501';
    END IF;
    v_actor_uid := v_actor.uid;
    v_actor_label := COALESCE(
      NULLIF(trim(v_actor.actor_name), ''),
      NULLIF(trim(p_actor_name), ''),
      CASE WHEN v_actor.is_owner THEN 'Chủ quán' ELSE 'Quản lý' END
    );
  ELSE
    v_actor_label := COALESCE(NULLIF(trim(p_actor_name), ''), 'Quản lý');
  END IF;

  SELECT * INTO v_shift
  FROM public.staff_shifts
  WHERE id = p_shift_id AND store_id = p_store_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SHIFT_NOT_FOUND: Không tìm thấy ca làm việc trong quán này' USING ERRCODE = 'P0002';
  END IF;

  IF public.is_shift_date_payroll_locked_v1(p_store_id, v_shift.clock_in) THEN
    RAISE EXCEPTION 'SHIFT_PAYROLL_LOCKED: Kỳ lương chứa ca này đã duyệt hoặc đã trả, không thể thay đổi' USING ERRCODE = '42501';
  END IF;

  UPDATE public.staff_shifts
  SET is_ot_approved         = TRUE,
      ot_reason              = v_reason,
      ot_approved_by         = v_actor_label,
      last_adjusted_at       = NOW(),
      last_adjusted_by_name  = v_actor_label,
      last_adjustment_reason = v_reason
  WHERE id = p_shift_id AND store_id = p_store_id;

  INSERT INTO public.staff_shift_adjustments (
    store_id, shift_id, user_id, action_type, delta_minutes,
    old_clock_in, old_clock_out, new_clock_in, new_clock_out,
    reason, adjusted_by, adjusted_by_name
  )
  VALUES (
    p_store_id, p_shift_id, v_shift.user_id, 'approve_ot', 0,
    v_shift.clock_in, v_shift.clock_out, v_shift.clock_in, v_shift.clock_out,
    v_reason, v_actor_uid, v_actor_label
  )
  RETURNING id INTO v_adj_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'shift_id', p_shift_id,
    'adjustment_id', v_adj_id,
    'adjusted_by_name', v_actor_label
  );
END
$fn$;

REVOKE ALL ON FUNCTION public.approve_shift_ot_v1(UUID, UUID, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.approve_shift_ot_v1(UUID, UUID, TEXT, TEXT)
  TO anon, authenticated, service_role;

-- 7. RPC tạo ca bù thủ công (khi nhân viên đi làm nhưng quên chấm công)
CREATE OR REPLACE FUNCTION public.create_manual_shift_v1(
  p_store_id   UUID,
  p_user_id    UUID,
  p_clock_in   TIMESTAMPTZ,
  p_clock_out  TIMESTAMPTZ,
  p_reason     TEXT,
  p_actor_name TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_is_admin    BOOLEAN := current_user IN ('postgres', 'supabase_admin', 'service_role');
  v_jwt_role    TEXT    := NULLIF(current_setting('request.jwt.claim.role', true), '');
  v_actor       RECORD;
  v_actor_uid   UUID    := NULL;
  v_actor_label TEXT;
  v_reason      TEXT    := trim(COALESCE(p_reason, ''));
  v_raw_mins    INTEGER;
  v_shift_id    UUID;
  v_adj_id      UUID;
  v_is_member   BOOLEAN;
BEGIN
  IF v_jwt_role = 'service_role' THEN
    v_is_admin := TRUE;
  END IF;

  IF p_store_id IS NULL OR p_user_id IS NULL OR p_clock_in IS NULL OR p_clock_out IS NULL THEN
    RAISE EXCEPTION 'SHIFT_INVALID_INPUT: Thiếu thông tin nhân viên hoặc thời gian ca bù' USING ERRCODE = '22023';
  END IF;

  IF length(v_reason) = 0 THEN
    RAISE EXCEPTION 'SHIFT_REASON_REQUIRED: Vui lòng nhập lý do tạo ca bù' USING ERRCODE = '22023';
  END IF;

  IF p_clock_out <= p_clock_in THEN
    RAISE EXCEPTION 'SHIFT_INVALID_RANGE: Giờ ra ca phải sau giờ vào ca' USING ERRCODE = '22023';
  END IF;

  v_raw_mins := FLOOR(EXTRACT(EPOCH FROM (p_clock_out - p_clock_in)) / 60.0)::INTEGER;
  IF v_raw_mins > 1440 THEN
    RAISE EXCEPTION 'SHIFT_TOO_LONG: Một ca bù không được dài quá 24 giờ' USING ERRCODE = '22023';
  END IF;

  IF NOT v_is_admin THEN
    SELECT * INTO v_actor FROM public.shift_manager_actor_v1(p_store_id);
    IF NOT COALESCE(v_actor.is_manager, FALSE) THEN
      RAISE EXCEPTION 'SHIFT_MANAGER_ONLY: Chỉ Chủ quán hoặc Quản lý được thêm ca bù' USING ERRCODE = '42501';
    END IF;
    v_actor_uid := v_actor.uid;
    v_actor_label := COALESCE(
      NULLIF(trim(v_actor.actor_name), ''),
      NULLIF(trim(p_actor_name), ''),
      CASE WHEN v_actor.is_owner THEN 'Chủ quán' ELSE 'Quản lý' END
    );
  ELSE
    v_actor_label := COALESCE(NULLIF(trim(p_actor_name), ''), 'Quản lý');
  END IF;

  -- Đảm bảo nhân viên thuộc quán này
  SELECT EXISTS (
    SELECT 1 FROM public.store_members sm WHERE sm.store_id = p_store_id AND sm.user_id = p_user_id
    UNION ALL
    SELECT 1 FROM public.staff_members st WHERE st.store_id = p_store_id AND st.id = p_user_id
  ) INTO v_is_member;

  IF NOT v_is_member THEN
    RAISE EXCEPTION 'SHIFT_STAFF_NOT_IN_STORE: Nhân viên không thuộc cửa hàng này' USING ERRCODE = '42501';
  END IF;

  IF public.is_shift_date_payroll_locked_v1(p_store_id, p_clock_in) THEN
    RAISE EXCEPTION 'SHIFT_PAYROLL_LOCKED: Kỳ lương của ngày này đã duyệt/đã trả, không thể thêm ca bù' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.staff_shifts (
    store_id, user_id, clock_in, clock_out, source, note,
    is_manager_overridden, override_reason, override_by,
    last_adjusted_at, last_adjusted_by_name, last_adjustment_reason
  )
  VALUES (
    p_store_id, p_user_id, p_clock_in, p_clock_out, 'manager_manual',
    format('[Ca bù do %s tạo]: %s', v_actor_label, v_reason),
    TRUE, v_reason, v_actor_label,
    NOW(), v_actor_label, v_reason
  )
  RETURNING id INTO v_shift_id;

  INSERT INTO public.staff_shift_adjustments (
    store_id, shift_id, user_id, action_type, delta_minutes,
    old_clock_in, old_clock_out, new_clock_in, new_clock_out,
    reason, adjusted_by, adjusted_by_name
  )
  VALUES (
    p_store_id, v_shift_id, p_user_id, 'create_manual_shift', 0,
    NULL, NULL, p_clock_in, p_clock_out,
    v_reason, v_actor_uid, v_actor_label
  )
  RETURNING id INTO v_adj_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'shift_id', v_shift_id,
    'adjustment_id', v_adj_id,
    'adjusted_by_name', v_actor_label
  );
END
$fn$;

REVOKE ALL ON FUNCTION public.create_manual_shift_v1(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_manual_shift_v1(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT)
  TO anon, authenticated, service_role;

-- 8. Trigger bảo vệ trực tiếp bảng public.staff_shifts (chống bypass từ client)
CREATE OR REPLACE FUNCTION public.guard_staff_shifts_manager_v1()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_catalog, pg_temp
AS $fn$
DECLARE
  v_actor RECORD;
  v_is_manager_edit BOOLEAN := FALSE;
BEGIN
  -- Chỉ chặn kết nối trực tiếp từ client (anon/authenticated); RPC SECURITY DEFINER và cron được thông qua
  IF current_user NOT IN ('anon', 'authenticated') THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF public.is_shift_date_payroll_locked_v1(OLD.store_id, OLD.clock_in) THEN
      RAISE EXCEPTION 'SHIFT_PAYROLL_LOCKED: Kỳ lương đã duyệt/đã trả, không thể xoá ca này' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_actor FROM public.shift_manager_actor_v1(OLD.store_id);
    IF NOT COALESCE(v_actor.is_manager, FALSE) THEN
      RAISE EXCEPTION 'SHIFT_MANAGER_ONLY: Chỉ Chủ quán hoặc Quản lý được xoá ca làm việc' USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  -- UPDATE: kiểm tra khoá kỳ lương nếu chạm dữ liệu thời gian / tính lương
  IF public.is_shift_date_payroll_locked_v1(OLD.store_id, OLD.clock_in)
     OR public.is_shift_date_payroll_locked_v1(NEW.store_id, NEW.clock_in) THEN
    RAISE EXCEPTION 'SHIFT_PAYROLL_LOCKED: Kỳ lương đã duyệt/đã trả, không thể chỉnh sửa ca này' USING ERRCODE = '42501';
  END IF;

  -- Phát hiện sửa cột quản lý hoặc sửa giờ ca đã chốt
  v_is_manager_edit :=
    NEW.user_id IS DISTINCT FROM OLD.user_id
    OR NEW.clock_in IS DISTINCT FROM OLD.clock_in
    OR (OLD.clock_out IS NOT NULL AND NEW.clock_out IS DISTINCT FROM OLD.clock_out)
    OR NEW.time_adjustment_minutes IS DISTINCT FROM OLD.time_adjustment_minutes
    OR NEW.late_waived IS DISTINCT FROM OLD.late_waived
    OR NEW.is_ot_approved IS DISTINCT FROM OLD.is_ot_approved
    OR NEW.ot_reason IS DISTINCT FROM OLD.ot_reason
    OR NEW.ot_approved_by IS DISTINCT FROM OLD.ot_approved_by
    OR NEW.is_manager_overridden IS DISTINCT FROM OLD.is_manager_overridden
    OR NEW.override_reason IS DISTINCT FROM OLD.override_reason
    OR NEW.override_by IS DISTINCT FROM OLD.override_by
    OR NEW.original_clock_in IS DISTINCT FROM OLD.original_clock_in
    OR NEW.original_clock_out IS DISTINCT FROM OLD.original_clock_out;

  IF v_is_manager_edit THEN
    SELECT * INTO v_actor FROM public.shift_manager_actor_v1(OLD.store_id);
    IF NOT COALESCE(v_actor.is_manager, FALSE) THEN
      RAISE EXCEPTION 'SHIFT_MANAGER_ONLY: Chỉ Chủ quán hoặc Quản lý được chỉnh sửa ca làm việc' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_guard_staff_shifts_manager_v1 ON public.staff_shifts;
CREATE TRIGGER trg_guard_staff_shifts_manager_v1
  BEFORE UPDATE OR DELETE ON public.staff_shifts
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_staff_shifts_manager_v1();

COMMIT;
