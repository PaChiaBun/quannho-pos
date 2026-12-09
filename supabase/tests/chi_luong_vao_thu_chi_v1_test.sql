-- ============================================================================
-- TEST: Chi lương vào Thu Chi (20261106_chi_luong_vao_thu_chi_v1.sql)
-- Chạy trên DB đã áp migration (+ 20261022_khoa_duyet_tra_luong_v1, 20261023_khoa_phieu_bep_thu_chi_tu_dong_v1).
-- Một transaction, kết thúc ROLLBACK — không để lại dữ liệu.
-- ============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public._cl_as(p_role text, p_uid uuid DEFAULT NULL, p_store uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  EXECUTE 'RESET ROLE';
  IF p_role IN ('anon', 'authenticated') THEN
    EXECUTE format('SET LOCAL ROLE %I', p_role);
  END IF;
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::text, ''), true);
  PERFORM set_config('request.jwt.claims',
    CASE WHEN p_uid IS NULL THEN '{}'
         ELSE json_build_object('sub', p_uid::text, 'role', p_role, 'store_id', p_store::text)::text END, true);
  PERFORM set_config('request.headers',
    json_build_object('x-store-id', COALESCE(p_store::text, ''), 'x-user-id', COALESCE(p_uid::text, ''))::text, true);
END
$f$;

CREATE OR REPLACE FUNCTION public._cl_ok(p_cond boolean, p_msg text)
RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  IF p_cond IS NOT TRUE THEN RAISE EXCEPTION '❌ FAIL: %', p_msg; END IF;
  RAISE NOTICE '✅ PASS: %', p_msg;
END
$f$;

CREATE OR REPLACE FUNCTION public._cl_try(p_sql text)
RETURNS text LANGUAGE plpgsql AS $f$
DECLARE n integer;
BEGIN
  EXECUTE p_sql;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN 'ok:' || n;
EXCEPTION WHEN OTHERS THEN
  RETURN 'err:' || SQLSTATE;
END
$f$;

DO $test$
DECLARE
  A  uuid := gen_random_uuid();   -- chủ quán
  W  uuid := gen_random_uuid();   -- nhân viên
  S  uuid := gen_random_uuid();
  P  uuid := gen_random_uuid();   -- kỳ có lương
  P0 uuid := gen_random_uuid();   -- kỳ không ai có lương
  t  text;
  n  integer;
  v_cash numeric;
  v_bank numeric;
BEGIN
  RAISE NOTICE '>>> CHI LƯƠNG VÀO THU CHI v1: BẮT ĐẦU <<<';
  PERFORM public._cl_as('admin');
  INSERT INTO public.user_accounts (id, phone, password_hash, display_name) VALUES
    (A, '+84' || (900000000 + (random()*99999999)::int), 'x', 'Chu A'),
    (W, '+84' || (800000000 + (random()*99999999)::int), 'x', 'Nhan vien W');
  INSERT INTO public.stores (id, store_code, name, owner_user_id) VALUES (S, 'T' || substr(S::text, 1, 7), 'Quan chi luong', A);
  INSERT INTO public.store_members (user_id, store_id, role, is_owner) VALUES (A, S, 'owner', true), (W, S, 'waiter', false);
  INSERT INTO public.finance_categories (store_id, name, type, is_system)
  SELECT S, 'Lương nhân viên', 'expense', true
  WHERE NOT EXISTS (SELECT 1 FROM public.finance_categories WHERE store_id = S AND name = 'Lương nhân viên' AND type = 'expense');
  INSERT INTO public.payroll_periods (id, store_id, name, from_date, to_date, status) VALUES
    (P, S, 'Kỳ 10', '2026-10-01', '2026-10-31', 'approved'),
    (P0, S, 'Kỳ trống', '2026-09-01', '2026-09-30', 'approved');
  INSERT INTO public.payroll_records (store_id, period_id, user_id, staff_name, net_pay, payment_method, payment_status) VALUES
    (S, P, W, 'W1', 5000000, 'cash', 'paid'),
    (S, P, A, 'A1', 3000000, 'transfer', 'paid'),
    (S, P, W, 'W2', 2000000, 'transfer', 'paid'),
    (S, P, A, 'A2', 0, 'cash', 'paid');

  -- T1: app tự ghi phiếu chi lương tự động (kiểu recordPayrollExpense cũ) vẫn bị chặn
  PERFORM public._cl_as('authenticated', A, S);
  t := public._cl_try(format($q$INSERT INTO public.finance_records (id, store_id, type, amount, description, reference_id, is_auto, fund_type) VALUES (gen_random_uuid(), %L, 'expense', 10000000, 'x', %L, true, 'bank')$q$, S, P));
  PERFORM public._cl_ok(t = 'err:42501', 'T1 app không tự ghi phiếu chi lương tự động (' || t || ')');

  -- T2: chủ quán chốt kỳ đã trả → máy chủ ghi phiếu chi
  t := public._cl_try(format($q$UPDATE public.payroll_periods SET status = 'paid', paid_at = now() WHERE id = %L$q$, P));
  PERFORM public._cl_ok(t = 'ok:1', 'T2 chủ quán chốt kỳ đã trả (' || t || ')');

  PERFORM public._cl_as('admin');
  SELECT count(*), sum(amount) FILTER (WHERE fund_type = 'cash'), sum(amount) FILTER (WHERE fund_type = 'bank')
    INTO n, v_cash, v_bank
  FROM public.finance_records WHERE reference_id = P AND type = 'expense' AND is_auto;
  PERFORM public._cl_ok(n = 2, 'T3 ghi 2 phiếu (tiền mặt + chuyển khoản), có ' || n);
  PERFORM public._cl_ok(v_cash = 5000000 AND v_bank = 5000000, 'T3b đúng tiền từng quỹ: ' || v_cash || ' / ' || v_bank);
  PERFORM public._cl_ok(NOT EXISTS (SELECT 1 FROM public.finance_records WHERE reference_id = P AND (category_id IS NULL OR store_id <> S)),
    'T3c gắn danh mục Lương nhân viên, đúng quán');

  -- T4: cập nhật kỳ đã trả lần nữa không ghi trùng
  UPDATE public.payroll_periods SET status = 'paid' WHERE id = P;
  SELECT count(*) INTO n FROM public.finance_records WHERE reference_id = P;
  PERFORM public._cl_ok(n = 2, 'T4 không ghi trùng, vẫn ' || n);

  -- T5: kỳ không ai có lương → không ghi phiếu 0đ
  PERFORM public._cl_as('authenticated', A, S);
  t := public._cl_try(format($q$UPDATE public.payroll_periods SET status = 'paid', paid_at = now() WHERE id = %L$q$, P0));
  PERFORM public._cl_ok(t = 'ok:1', 'T5 chốt kỳ trống (' || t || ')');
  PERFORM public._cl_as('admin');
  SELECT count(*) INTO n FROM public.finance_records WHERE reference_id = P0;
  PERFORM public._cl_ok(n = 0, 'T5b kỳ trống không có phiếu, có ' || n);

  RAISE NOTICE '>>> CHI LƯƠNG VÀO THU CHI v1: TẤT CẢ PASS <<<';
END
$test$;

ROLLBACK;
