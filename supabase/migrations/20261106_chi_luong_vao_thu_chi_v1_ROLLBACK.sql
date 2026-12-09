-- HOÀN TÁC 20261106_chi_luong_vao_thu_chi_v1.sql — kỳ lương chốt "Đã trả" không còn tự ghi phiếu chi.
-- Phiếu chi lương đã ghi vẫn giữ (là chi thật); muốn bỏ thì Chủ quán xoá tay trong Thu Chi.
BEGIN;
DROP TRIGGER IF EXISTS payroll_paid_to_finance_v1 ON public.payroll_periods;
DROP FUNCTION IF EXISTS public.payroll_paid_to_finance_v1();
COMMIT;
