-- =============================================================================
-- ROLLBACK: 20261211_tu_cat_ca_cham_cong_v1_ROLLBACK.sql
-- Hoàn tác trigger & hàm tự cắt ca (KHÔNG xoá cột dữ liệu để bảo toàn audit).
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_guard_staff_shifts_clock_out_v1 ON public.staff_shifts;
DROP FUNCTION IF EXISTS public.guard_staff_shifts_clock_out_v1();
DROP FUNCTION IF EXISTS public.auto_close_stale_shifts_v1(UUID, UUID, INTEGER);
DROP FUNCTION IF EXISTS public.compute_shift_auto_cutoff_v1(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, INTEGER);
DROP INDEX IF EXISTS public.idx_staff_shifts_open;

COMMIT;
