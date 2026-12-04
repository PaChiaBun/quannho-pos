-- ============================================================================
-- TEST: 20261204_nhan_vien_nhieu_quan.sql — chủ quán thêm nhân viên đã làm ở quán khác.
-- Một giao dịch, kết thúc ROLLBACK. Chạy SAU khi áp migration (trước khi áp: N2 phải FAIL).
-- ============================================================================
BEGIN;
LOAD 'safeupdate';

CREATE OR REPLACE FUNCTION public._nq_as(p_role text, p_uid uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  EXECUTE 'RESET ROLE';
  IF p_role IN ('anon', 'authenticated') THEN EXECUTE format('SET LOCAL ROLE %I', p_role); END IF;
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::text, ''), true);
  PERFORM set_config('request.jwt.claims',
    CASE WHEN p_uid IS NULL THEN '{}' ELSE json_build_object('sub', p_uid::text, 'role', p_role)::text END, true);
END
$f$;

CREATE OR REPLACE FUNCTION public._nq_ok(p_cond boolean, p_msg text)
RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  IF p_cond IS NOT TRUE THEN RAISE EXCEPTION '❌ FAIL: %', p_msg; END IF;
  RAISE NOTICE '✅ PASS: %', p_msg;
END
$f$;

DO $test$
DECLARE
  A uuid := gen_random_uuid();  -- chủ quán 1
  C uuid := gen_random_uuid();  -- chủ quán 2
  M uuid := gen_random_uuid();  -- quản lý quán 1
  N uuid := gen_random_uuid();  -- nhân viên
  S1 uuid := gen_random_uuid(); S2 uuid := gen_random_uuid();
  pN text := '+849' || lpad((random()*99999999)::int::text, 8, '0');
  j jsonb; v_store uuid; v_name text; v_role text;
BEGIN
  RAISE NOTICE '>>> NHÂN VIÊN NHIỀU QUÁN: BẮT ĐẦU <<<';
  PERFORM public._nq_as('admin');
  INSERT INTO public.user_accounts (id, phone, password_hash, display_name) VALUES
    (A, '+848' || lpad((random()*99999999)::int::text, 8, '0'), 'x', 'Chu A'),
    (C, '+847' || lpad((random()*99999999)::int::text, 8, '0'), 'x', 'Chu C'),
    (M, '+846' || lpad((random()*99999999)::int::text, 8, '0'), 'x', 'Quan ly M'),
    (N, pN, 'x', 'Nhan vien N');
  INSERT INTO public.stores (id, store_code, name, owner_user_id) VALUES
    (S1, 'T' || substr(S1::text, 1, 7), 'Quan test 1', A),
    (S2, 'T' || substr(S2::text, 1, 7), 'Quan test 2', C);
  INSERT INTO public.store_members (user_id, store_id, role, is_owner) VALUES
    (A, S1, 'owner', true), (C, S2, 'owner', true), (M, S1, 'manager', false);

  -- N1: quán 1 thêm N như cũ → có hồ sơ ở quán 1.
  PERFORM public._nq_as('authenticated', A);
  j := public.admin_create_staff_member_v4(S1, 'Ngan Q1', pN, 'cashier');
  PERFORM public._nq_ok((j->>'success')::boolean, 'N1 quán 1 thêm nhân viên — ' || j::text);

  -- N2: quán 2 (chủ khác) thêm cùng số → được, không còn STAFF_SCHEMA_MULTI_STORE_BLOCKED.
  PERFORM public._nq_as('authenticated', C);
  j := public.admin_create_staff_member_v4(S2, 'Ngan Q2', pN, 'waiter');
  PERFORM public._nq_ok((j->>'success')::boolean AND (j->>'staff_id')::uuid = N,
    'N2 quán 2 thêm nhân viên đã làm ở quán 1 — ' || j::text);

  PERFORM public._nq_as('admin');
  SELECT role INTO v_role FROM public.store_members WHERE user_id = N AND store_id = S2;
  PERFORM public._nq_ok(v_role = 'waiter', 'N3 có thành viên quán 2 với vai trò waiter: ' || COALESCE(v_role, 'null'));
  SELECT role INTO v_role FROM public.store_members WHERE user_id = N AND store_id = S1;
  PERFORM public._nq_ok(v_role = 'cashier', 'N4 vai trò ở quán 1 giữ nguyên cashier: ' || COALESCE(v_role, 'null'));
  SELECT store_id, name INTO v_store, v_name FROM public.staff_members WHERE id = N;
  PERFORM public._nq_ok(v_store = S1, 'N5 hồ sơ staff_members vẫn ở quán 1, không bị quán 2 ghi đè');

  -- N6: nhân viên vào được quán 2 với quyền thu tiền (kiểm quyền đọc store_members).
  PERFORM public._nq_as('authenticated', N);
  BEGIN
    PERFORM public.verify_staff_qr_membership_v4(S2, p_require_checkout => true);
    PERFORM public._nq_ok(true, 'N6 nhân viên qua kiểm quyền thu tiền ở quán 2');
  EXCEPTION WHEN insufficient_privilege THEN
    PERFORM public._nq_ok(false, 'N6 nhân viên bị chặn ở quán 2: ' || SQLERRM);
  END;

  -- N7: thêm lại ở quán 2 (đổi vai trò) vẫn chạy, không tạo trùng.
  PERFORM public._nq_as('authenticated', C);
  j := public.admin_create_staff_member_v4(S2, 'Ngan Q2', pN, 'cashier');
  PERFORM public._nq_as('admin');
  PERFORM public._nq_ok((j->>'success')::boolean
    AND (SELECT count(*) FROM public.store_members WHERE user_id = N AND store_id = S2) = 1
    AND (SELECT role FROM public.store_members WHERE user_id = N AND store_id = S2) = 'cashier',
    'N7 thêm lại ở quán 2 chỉ đổi vai trò — ' || j::text);

  -- N8: quản lý quán 1 không thêm được ai vào quán 2 (không phải người của quán 2).
  PERFORM public._nq_as('authenticated', M);
  j := public.admin_create_staff_member_v4(S2, 'X', pN, 'waiter');
  PERFORM public._nq_ok(j->>'error_code' = 'FORBIDDEN', 'N8 người ngoài quán 2 bị từ chối — ' || j::text);

  -- N9: số chưa đăng ký vẫn báo ACCOUNT_NOT_REGISTERED.
  PERFORM public._nq_as('authenticated', C);
  j := public.admin_create_staff_member_v4(S2, 'X', '+8410' || lpad((random()*9999999)::int::text, 7, '0'), 'waiter');
  PERFORM public._nq_ok(j->>'error_code' = 'ACCOUNT_NOT_REGISTERED', 'N9 số chưa có tài khoản — ' || j::text);

  -- N10: quán 1 thêm lại (đổi tên) vẫn cập nhật hồ sơ như trước.
  PERFORM public._nq_as('authenticated', A);
  j := public.admin_create_staff_member_v4(S1, 'Ngan Q1 moi', pN, 'cashier');
  PERFORM public._nq_as('admin');
  SELECT store_id, name INTO v_store, v_name FROM public.staff_members WHERE id = N;
  PERFORM public._nq_ok((j->>'success')::boolean AND v_store = S1,
    'N10 quán 1 thêm lại vẫn chạy, hồ sơ ở quán 1 (tên theo tài khoản: ' || COALESCE(v_name, 'null') || ')');

  -- N11–N13: người KHÔNG thuộc quán 2 (quản lý quán 1) không đổi vai trò / khoá / gỡ nhân viên quán 2.
  PERFORM public._nq_as('authenticated', M);
  j := public.admin_update_staff_role_v4(S2, N, 'manager');
  PERFORM public._nq_ok(j->>'error_code' = 'FORBIDDEN', 'N11 người ngoài đổi vai trò bị từ chối — ' || j::text);
  j := public.admin_set_staff_status_v4(S2, N, false);
  PERFORM public._nq_ok(j->>'error_code' = 'FORBIDDEN', 'N12 người ngoài khoá nhân viên bị từ chối — ' || j::text);
  j := public.admin_revoke_staff_membership_v4(S2, N);
  PERFORM public._nq_ok(j->>'error_code' = 'FORBIDDEN', 'N13 người ngoài gỡ nhân viên bị từ chối — ' || j::text);
  PERFORM public._nq_as('admin');
  PERFORM public._nq_ok((SELECT role FROM public.store_members WHERE user_id = N AND store_id = S2) = 'cashier',
    'N14 vai trò ở quán 2 không bị người ngoài đổi');

  -- N15: chủ quán 2 vẫn đổi vai trò và gỡ được nhân viên của mình.
  PERFORM public._nq_as('authenticated', C);
  j := public.admin_update_staff_role_v4(S2, N, 'waiter');
  PERFORM public._nq_ok((j->>'success')::boolean, 'N15a chủ quán 2 đổi vai trò — ' || j::text);
  j := public.admin_revoke_staff_membership_v4(S2, N);
  PERFORM public._nq_as('admin');
  PERFORM public._nq_ok((j->>'success')::boolean
    AND NOT EXISTS (SELECT 1 FROM public.store_members WHERE user_id = N AND store_id = S2)
    AND EXISTS (SELECT 1 FROM public.store_members WHERE user_id = N AND store_id = S1)
    AND (SELECT is_active FROM public.staff_members WHERE id = N),
    'N15b chủ quán 2 gỡ nhân viên: mất quán 2, còn quán 1, hồ sơ quán 1 vẫn hoạt động — ' || j::text);

  RAISE NOTICE '>>> NHÂN VIÊN NHIỀU QUÁN: TẤT CẢ PASS <<<';
END
$test$;

ROLLBACK;
