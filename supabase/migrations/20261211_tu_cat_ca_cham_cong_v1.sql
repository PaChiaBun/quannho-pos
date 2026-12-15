-- =============================================================================
-- Migration: 20261211_tu_cat_ca_cham_cong_v1.sql
-- Mô tả:
--   1. Bổ sung 7 cột còn thiếu trên public.staff_shifts (is_forgot_clockout,
--      auto_closed_at, is_ot_approved, ot_reason, ot_approved_by,
--      is_manager_overridden, override_reason, override_by).
--   2. Hàm thuần public.compute_shift_auto_cutoff_v1(...) tính mốc tự cắt ca:
--      - Nếu NV có gán ca trong store_shift_configs (active) và giờ vào ca khớp
--        khung ca đó (sớm tối đa 3h, trước giờ kết thúc ít nhất 15p, thời lượng <= 14h):
--          * trigger_at = LEAST(giờ kết thúc ca + 2h, clock_in + 14h)
--          * auto_clock_out = LEAST(giờ kết thúc ca, now)
--      - Ngược lại (chưa gán ca hoặc làm trái ca được phân):
--          * trigger_at = clock_in + 14h
--          * auto_clock_out = LEAST(clock_in + 8h, now)
--   3. RPC public.auto_close_stale_shifts_v1(p_store_id, p_user_id, p_max_hours):
--      - Chạy được từ VPS cron (supabase_admin/postgres/service_role) trên toàn bộ quán,
--        hoặc từ App (authenticated/anon) nhưng bị cô lập chặt theo current_store_id().
--      - Tự đóng ca treo quá ngưỡng, bật is_forgot_clockout = true, ghi auto_closed_at.
--   4. Trigger BEFORE UPDATE guard_staff_shifts_clock_out_v1:
--      - Bảo vệ cả app bản cũ: nếu tự bấm RA CA khi ca đã kéo dài > 14h (chưa có
--        is_manager_overridden = true), tự cắt clock_out theo quy tắc trên và gắn cờ quên chốt.
--      - Chặn clock_out <= clock_in mọi trường hợp.
-- =============================================================================

BEGIN;

-- 1. Bổ sung cột còn thiếu trên public.staff_shifts (idempotent)
ALTER TABLE public.staff_shifts
  ADD COLUMN IF NOT EXISTS is_forgot_clockout     BOOLEAN     NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS auto_closed_at         TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS is_ot_approved         BOOLEAN     NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS ot_reason              TEXT,
  ADD COLUMN IF NOT EXISTS ot_approved_by         TEXT,
  ADD COLUMN IF NOT EXISTS is_manager_overridden  BOOLEAN     NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS override_reason        TEXT,
  ADD COLUMN IF NOT EXISTS override_by            TEXT;

-- Chỉ mục tối ưu truy vấn ca đang mở (chỉ vài chục dòng thay vì quét toàn bảng)
CREATE INDEX IF NOT EXISTS idx_staff_shifts_open
  ON public.staff_shifts (store_id, user_id, clock_in)
  WHERE clock_out IS NULL;

-- Gắn cờ quên chốt cho các ca lịch sử ĐÃ đóng > 14h (KHÔNG đổi clock_out quá khứ)
UPDATE public.staff_shifts
SET is_forgot_clockout = TRUE
WHERE clock_out IS NOT NULL
  AND is_manager_overridden = FALSE
  AND is_forgot_clockout = FALSE
  AND (clock_out - clock_in) >= INTERVAL '14 hours';

-- 2. Hàm tính mốc tự cắt ca theo khung ca phân công (Asia/Ho_Chi_Minh) + đệm 2h / trần 14h
CREATE OR REPLACE FUNCTION public.compute_shift_auto_cutoff_v1(
  p_store_id  UUID,
  p_user_id   UUID,
  p_clock_in  TIMESTAMPTZ,
  p_now       TIMESTAMPTZ DEFAULT NOW(),
  p_max_hours INTEGER     DEFAULT 14
)
RETURNS TABLE (
  trigger_at     TIMESTAMPTZ,
  auto_clock_out TIMESTAMPTZ,
  matched_shift  TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_max_hrs        INTEGER := GREATEST(COALESCE(p_max_hours, 14), 4);
  v_shift          RECORD;
  v_ci_local       TIMESTAMP;
  v_now_local      TIMESTAMP;
  v_base_day       TIMESTAMP;
  v_day_offset     INTEGER;
  v_day_candidate  TIMESTAMP;
  v_start_mins     INTEGER;
  v_end_mins       INTEGER;
  v_sched_start    TIMESTAMP;
  v_sched_end      TIMESTAMP;
  v_best_end       TIMESTAMP := NULL;
  v_best_dist      DOUBLE PRECISION := NULL;
  v_dist           DOUBLE PRECISION;
  v_end_utc        TIMESTAMPTZ;
  v_trigger        TIMESTAMPTZ;
  v_capped_out     TIMESTAMPTZ;
BEGIN
  v_ci_local  := p_clock_in AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_now_local := p_now      AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_base_day  := date_trunc('day', v_ci_local);

  -- Tra cứu ca làm việc được phân cho nhân viên này (nếu còn hoạt động)
  SELECT sc.name, sc.start_hour, sc.start_minute, sc.end_hour, sc.end_minute
  INTO v_shift
  FROM public.store_members sm
  JOIN public.store_shift_configs sc
    ON sc.id = sm.shift_config_id
   AND sc.store_id = sm.store_id
   AND sc.is_active = TRUE
  WHERE sm.store_id = p_store_id
    AND sm.user_id  = p_user_id
  LIMIT 1;

  IF FOUND THEN
    v_start_mins := v_shift.start_hour * 60 + COALESCE(v_shift.start_minute, 0);
    v_end_mins   := v_shift.end_hour   * 60 + COALESCE(v_shift.end_minute, 0);

    IF v_start_mins <> v_end_mins THEN
      -- Duyệt ngày hôm trước / hôm nay / ngày mai (xử lý chuẩn ca qua đêm 22:00–06:00)
      FOR v_day_offset IN -1..1 LOOP
        v_day_candidate := v_base_day + make_interval(days => v_day_offset);
        v_sched_start   := v_day_candidate + make_interval(mins => v_start_mins);
        IF v_end_mins > v_start_mins THEN
          v_sched_end := v_day_candidate + make_interval(mins => v_end_mins);
        ELSE
          v_sched_end := v_day_candidate + INTERVAL '1 day' + make_interval(mins => v_end_mins);
        END IF;

        -- Khớp ca nếu vào sớm tối đa 3h, trước lúc kết ca ít nhất 15p, tổng giờ <= trần tối đa
        IF v_ci_local >= (v_sched_start - INTERVAL '3 hours')
           AND v_ci_local <= (v_sched_end - INTERVAL '15 minutes')
           AND (v_sched_end - v_ci_local) <= make_interval(hours => v_max_hrs)
        THEN
          v_dist := ABS(EXTRACT(EPOCH FROM (v_ci_local - v_sched_start)));
          IF v_best_end IS NULL OR v_dist < v_best_dist THEN
            v_best_end  := v_sched_end;
            v_best_dist := v_dist;
          END IF;
        END IF;
      END LOOP;
    END IF;
  END IF;

  IF v_best_end IS NOT NULL THEN
    v_end_utc    := v_best_end AT TIME ZONE 'Asia/Ho_Chi_Minh';
    v_trigger    := LEAST(v_end_utc + INTERVAL '2 hours', p_clock_in + make_interval(hours => v_max_hrs));
    v_capped_out := LEAST(v_end_utc, p_now);
    IF v_capped_out <= p_clock_in THEN
      v_capped_out := LEAST(p_clock_in + INTERVAL '1 minute', p_now);
    END IF;
    RETURN QUERY SELECT v_trigger, v_capped_out, v_shift.name::TEXT;
    RETURN;
  END IF;

  -- Fallback chuẩn khi NV chưa gán ca hoặc làm trái khung ca: trần 14h, tạm cắt +8h
  v_trigger    := p_clock_in + make_interval(hours => v_max_hrs);
  v_capped_out := LEAST(p_clock_in + INTERVAL '8 hours', p_now);
  IF v_capped_out <= p_clock_in THEN
    v_capped_out := LEAST(p_clock_in + INTERVAL '1 minute', p_now);
  END IF;
  RETURN QUERY SELECT v_trigger, v_capped_out, NULL::TEXT;
END;
$$;

-- 3. RPC tự động cắt các ca đang mở vượt ngưỡng (chạy từ Cron VPS hoặc từ App)
CREATE OR REPLACE FUNCTION public.auto_close_stale_shifts_v1(
  p_store_id  UUID    DEFAULT NULL,
  p_user_id   UUID    DEFAULT NULL,
  p_max_hours INTEGER DEFAULT 14
)
RETURNS TABLE (
  closed_shift_id UUID,
  store_id        UUID,
  user_id         UUID,
  clock_in        TIMESTAMPTZ,
  clock_out       TIMESTAMPTZ,
  matched_shift   TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_is_admin  BOOLEAN := current_user IN ('postgres', 'supabase_admin', 'service_role');
  v_jwt_role  TEXT    := NULLIF(current_setting('request.jwt.claim.role', true), '');
  v_eff_store UUID;
  v_now       TIMESTAMPTZ := NOW();
  v_row       RECORD;
  v_cutoff    RECORD;
  v_note_line TEXT;
  v_new_note  TEXT;
BEGIN
  IF v_jwt_role = 'service_role' THEN
    v_is_admin := TRUE;
  END IF;

  IF v_is_admin THEN
    v_eff_store := p_store_id; -- NULL = quét toàn bộ quán (cron VPS)
  ELSE
    -- Người dùng từ App chỉ được xử lý đúng quán hiện tại của mình (fail-closed)
    v_eff_store := public.current_store_id();
    IF v_eff_store IS NULL THEN
      RETURN;
    END IF;
    IF p_store_id IS NOT NULL AND p_store_id <> v_eff_store THEN
      RETURN;
    END IF;
  END IF;

  FOR v_row IN
    SELECT s.id, s.store_id, s.user_id, s.clock_in, s.note
    FROM public.staff_shifts s
    WHERE s.clock_out IS NULL
      AND (v_eff_store IS NULL OR s.store_id = v_eff_store)
      AND (p_user_id   IS NULL OR s.user_id  = p_user_id)
    ORDER BY s.clock_in ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO v_cutoff
    FROM public.compute_shift_auto_cutoff_v1(
      v_row.store_id,
      v_row.user_id,
      v_row.clock_in,
      v_now,
      p_max_hours
    );

    IF v_now >= v_cutoff.trigger_at THEN
      IF v_cutoff.matched_shift IS NOT NULL THEN
        v_note_line := format(
          '[Hệ thống tự cắt công lúc %s theo %s do quên ra ca]',
          to_char(v_cutoff.auto_clock_out AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'),
          v_cutoff.matched_shift
        );
      ELSE
        v_note_line := format(
          '[Hệ thống tự cắt công +8h lúc %s do quên ra ca quá %sh]',
          to_char(v_cutoff.auto_clock_out AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'),
          GREATEST(COALESCE(p_max_hours, 14), 4)
        );
      END IF;

      v_new_note := CASE
        WHEN COALESCE(TRIM(v_row.note), '') = '' THEN v_note_line
        ELSE v_row.note || E'\n' || v_note_line
      END;

      UPDATE public.staff_shifts AS ss
      SET clock_out          = v_cutoff.auto_clock_out,
          is_forgot_clockout = TRUE,
          auto_closed_at     = v_now,
          note               = v_new_note
      WHERE ss.id = v_row.id
        AND ss.clock_out IS NULL;

      IF FOUND THEN
        closed_shift_id := v_row.id;
        store_id        := v_row.store_id;
        user_id         := v_row.user_id;
        clock_in        := v_row.clock_in;
        clock_out       := v_cutoff.auto_clock_out;
        matched_shift   := v_cutoff.matched_shift;
        RETURN NEXT;
      END IF;
    END IF;
  END LOOP;
END;
$$;

-- 4. Trigger bảo vệ BEFORE UPDATE trên public.staff_shifts
--    Chặn ghi nhận ca > 14h khi nhân viên tự bấm RA CA muộn (bảo vệ cả app bản cũ)
CREATE OR REPLACE FUNCTION public.guard_staff_shifts_clock_out_v1()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cutoff    RECORD;
  v_note_line TEXT;
BEGIN
  -- Chỉ xử lý khi cập nhật clock_out thành có giá trị
  IF NEW.clock_out IS NULL THEN
    RETURN NEW;
  END IF;

  -- Chặn clock_out nhỏ hơn clock_in
  IF NEW.clock_out < NEW.clock_in THEN
    RAISE EXCEPTION 'Giờ ra ca không thể sớm hơn giờ vào ca.';
  END IF;

  -- Bỏ qua nếu đã được tự cắt từ RPC hoặc đã được Quản lý điều chỉnh thủ công
  IF NEW.auto_closed_at IS NOT NULL OR COALESCE(NEW.is_manager_overridden, FALSE) = TRUE THEN
    RETURN NEW;
  END IF;

  -- Khi đóng ca từ trạng thái đang mở mà thời lượng đã vượt ngưỡng (> 14h hoặc quá ca + 2h)
  IF OLD.clock_out IS NULL THEN
    SELECT * INTO v_cutoff
    FROM public.compute_shift_auto_cutoff_v1(
      NEW.store_id,
      NEW.user_id,
      NEW.clock_in,
      NEW.clock_out,
      14
    );

    IF NEW.clock_out >= v_cutoff.trigger_at THEN
      NEW.clock_out          := v_cutoff.auto_clock_out;
      NEW.is_forgot_clockout := TRUE;
      NEW.auto_closed_at     := NOW();

      IF v_cutoff.matched_shift IS NOT NULL THEN
        v_note_line := format(
          '[Hệ thống tự cắt công lúc %s theo %s do ra ca quá hạn]',
          to_char(v_cutoff.auto_clock_out AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM'),
          v_cutoff.matched_shift
        );
      ELSE
        v_note_line := format(
          '[Hệ thống tự cắt công +8h lúc %s do ra ca quá 14h]',
          to_char(v_cutoff.auto_clock_out AT TIME ZONE 'Asia/Ho_Chi_Minh', 'HH24:MI DD/MM')
        );
      END IF;

      NEW.note := CASE
        WHEN COALESCE(TRIM(NEW.note), '') = '' THEN v_note_line
        ELSE NEW.note || E'\n' || v_note_line
      END;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_staff_shifts_clock_out_v1 ON public.staff_shifts;
CREATE TRIGGER trg_guard_staff_shifts_clock_out_v1
  BEFORE UPDATE ON public.staff_shifts
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_staff_shifts_clock_out_v1();

GRANT EXECUTE ON FUNCTION public.compute_shift_auto_cutoff_v1(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER)
  TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.auto_close_stale_shifts_v1(UUID, UUID, INTEGER)
  TO anon, authenticated, service_role;

COMMIT;
