-- =============================================================================
-- ROLLBACK cho 20261213_chinh_sua_ca_va_log_cham_cong_v1.sql
-- Lưu ý: Không tự động xoá dữ liệu cột lịch sử trên staff_shifts hay bảng
--        staff_shift_adjustments để tránh mất nhật ký kiểm toán đã phát sinh.
--        Chỉ gỡ trigger và các RPC/hàm mới tạo.
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_guard_staff_shifts_manager_v1 ON public.staff_shifts;
DROP FUNCTION IF EXISTS public.guard_staff_shifts_manager_v1();
DROP FUNCTION IF EXISTS public.create_manual_shift_v1(UUID, UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.approve_shift_ot_v1(UUID, UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.adjust_staff_shift_v1(UUID, UUID, TEXT, INTEGER, TIMESTAMPTZ, TIMESTAMPTZ, BOOLEAN, BOOLEAN, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.is_shift_date_payroll_locked_v1(UUID, TIMESTAMPTZ);
DROP FUNCTION IF EXISTS public.shift_manager_actor_v1(UUID);

COMMIT;
