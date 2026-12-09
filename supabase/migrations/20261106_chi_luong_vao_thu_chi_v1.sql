-- ============================================================================
-- CHI LƯƠNG VÀO THU CHI (28/10/2026) — đối chiếu llms.txt
-- Lỗi cũ: Chủ quán "Chốt kỳ đã trả" (payroll_periods.status → 'paid') nhưng Thu Chi không có
--   phiếu chi lương → lãi/lỗ cao hơn thực tế. Hàm client TinhLuongRepository.recordPayrollExpense
--   không ai gọi, và nếu gọi thì guard_finance_auto_insert_v1 chặn (phiếu is_auto chỉ do hệ thống ghi).
-- Sửa: trigger máy chủ khi kỳ chuyển sang 'paid' ghi phiếu chi, tách theo quỹ:
--   payment_method 'cash' → quỹ cash; 'transfer'/'bank' → quỹ bank (Thu Chi chỉ hiểu cash/bank).
--   reference_id = id kỳ lương, is_auto = true, danh mục "Lương nhân viên" nếu quán còn danh mục này.
--   Hàm SECURITY DEFINER nên không đi qua guard của app; đã có phiếu chi tự động cho kỳ thì bỏ qua.
-- Kỳ đã 'paid' TRƯỚC migration này không được ghi bù (xem truy vấn kiểm cuối tệp).
-- Rollback: 20261106_chi_luong_vao_thu_chi_v1_ROLLBACK.sql
-- ============================================================================

DO $pf$
BEGIN
  IF to_regclass('public.payroll_periods') IS NULL OR to_regclass('public.payroll_records') IS NULL
     OR to_regclass('public.finance_records') IS NULL THEN
    RAISE EXCEPTION 'PREFLIGHT: thiếu payroll_periods / payroll_records / finance_records';
  END IF;
END
$pf$;

CREATE OR REPLACE FUNCTION public.payroll_paid_to_finance_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_cat uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM public.finance_records f
             WHERE f.store_id = NEW.store_id AND f.reference_id = NEW.id
               AND f.type = 'expense' AND f.is_auto) THEN
    RETURN NEW;
  END IF;

  SELECT c.id INTO v_cat FROM public.finance_categories c
  WHERE c.store_id = NEW.store_id AND c.type = 'expense' AND c.name = 'Lương nhân viên'
  ORDER BY c.is_system DESC LIMIT 1;

  INSERT INTO public.finance_records
    (id, store_id, type, amount, category_id, description, reference_id, is_auto, recorded_at, fund_type)
  SELECT gen_random_uuid(), NEW.store_id, 'expense', sum(r.net_pay), v_cat,
         'Chi lương: ' || NEW.name || CASE g.fund WHEN 'bank' THEN ' (chuyển khoản)' ELSE ' (tiền mặt)' END,
         NEW.id, true, COALESCE(NEW.paid_at, now()), g.fund
  FROM public.payroll_records r
  CROSS JOIN LATERAL (SELECT CASE WHEN r.payment_method IN ('transfer', 'bank') THEN 'bank' ELSE 'cash' END AS fund) g
  WHERE r.period_id = NEW.id AND r.net_pay > 0
  GROUP BY g.fund;

  RETURN NEW;
END
$fn$;

REVOKE ALL ON FUNCTION public.payroll_paid_to_finance_v1() FROM PUBLIC;

DROP TRIGGER IF EXISTS payroll_paid_to_finance_v1 ON public.payroll_periods;
CREATE TRIGGER payroll_paid_to_finance_v1
  AFTER UPDATE OF status ON public.payroll_periods
  FOR EACH ROW
  WHEN (NEW.status = 'paid' AND OLD.status IS DISTINCT FROM 'paid')
  EXECUTE FUNCTION public.payroll_paid_to_finance_v1();

-- Kiểm sau khi chạy (chỉ đọc): kỳ đã trả mà chưa có phiếu chi lương — Chủ quán quyết định có ghi bù không.
-- SELECT p.id, p.store_id, p.name, p.paid_at, p.total_amount FROM public.payroll_periods p
-- WHERE p.status = 'paid' AND NOT EXISTS (SELECT 1 FROM public.finance_records f
--   WHERE f.reference_id = p.id AND f.type = 'expense' AND f.is_auto);
