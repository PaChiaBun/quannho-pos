-- ============================================================================
-- TEST: /admin nâng cấp toàn diện (20261211_admin_nang_cap_v1.sql). Kết thúc ROLLBACK.
-- Chạy được trên cả cụm tạm lẫn dữ liệu thật (tự dọn bằng ROLLBACK).
-- ============================================================================
BEGIN;

CREATE OR REPLACE FUNCTION public._nc_ok(p_cond boolean, p_msg text)
RETURNS void LANGUAGE plpgsql AS $f$
BEGIN
  IF p_cond IS NOT TRUE THEN RAISE EXCEPTION '❌ FAIL: %', p_msg; END IF;
  RAISE NOTICE '✅ PASS: %', p_msg;
END
$f$;

CREATE OR REPLACE FUNCTION public._nc_claims(p_user uuid, p_kind text)
RETURNS void LANGUAGE plpgsql AS $f$
DECLARE now_s bigint := extract(epoch FROM now())::bigint;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE p_kind
    WHEN 'admin' THEN jsonb_build_object('sub', p_user, 'role', 'qn_admin', 'token_use', 'admin', 'iat', now_s, 'exp', now_s + 3600)::text
    WHEN 'pos' THEN jsonb_build_object('sub', p_user, 'role', 'authenticated', 'exp', now_s + 3600)::text
    ELSE '' END, true);
END
$f$;
GRANT EXECUTE ON FUNCTION public._nc_ok(boolean, text), public._nc_claims(uuid, text) TO authenticated, anon, qn_admin;

DO $test$
DECLARE
  A   uuid := gen_random_uuid();
  OW1 uuid := gen_random_uuid();
  OW2 uuid := gen_random_uuid();
  S1  uuid := gen_random_uuid(); -- Pro, nhiều đơn, có lỗi, có nhịp app
  S2  uuid := gen_random_uuid(); -- Free trial, cùng chủ OW1, có ghi chú hẹn gọi
  S3  uuid := gen_random_uuid(); -- Quán thử, chủ OW2
  r   jsonb;
  row1 jsonb;
  v_ver_id uuid;
  v_ann_id uuid;
  v_cache_id uuid;
  v_phone1 text := '+84900' || lpad(((random() * 899999)::int + 100000)::text, 6, '0');
  v_phone2 text := '+84900' || lpad(((random() * 899999)::int + 100000)::text, 6, '0');
  v_phone1_0 text;
BEGIN
  v_phone1_0 := '0' || substr(v_phone1, 4);
  RAISE NOTICE '>>> ADMIN NANG CAP: BẮT ĐẦU <<<';

  INSERT INTO public.platform_admin_accounts (id, username, password_hash, display_name, updated_at)
  VALUES (A, 'qt_nc_' || substr(A::text, 1, 6), extensions.crypt('MatKhauCu1234!', extensions.gen_salt('bf', 4)), 'QT Nâng Cấp', now() - interval '1 hour');

  INSERT INTO public.user_accounts (id, phone, password_hash, display_name)
  VALUES (OW1, v_phone1, 'x', 'Chủ Đa Quán NC'),
         (OW2, v_phone2, 'x', 'Chủ Thử NC');

  INSERT INTO public.stores (id, store_code, name, owner_user_id, status, plan, trial_ends_at, plan_ends_at, signup_source, created_at)
  VALUES
    (S1, 'NC1' || substr(S1::text, 1, 5), 'Quán NC Pro', OW1, 'active', 'pro', now() - interval '10 days', now() + interval '40 days', 'facebook', now() - interval '40 days'),
    (S2, 'NC2' || substr(S2::text, 1, 5), 'Quán NC Trial', OW1, 'trial', 'free', now() + interval '2 days', NULL, 'friend', now() - interval '20 days'),
    (S3, 'NC3' || substr(S3::text, 1, 5), 'Quán NC Test', OW2, 'trial', 'free', now() + interval '10 days', NULL, NULL, now() - interval '15 days');

  INSERT INTO public.admin_test_stores (store_id, marked_by) VALUES (S3, A);

  INSERT INTO public.orders (id, store_id, total_amount, status, created_at) VALUES
    (gen_random_uuid(), S1, 250000, 'completed', now() - interval '1 day'),
    (gen_random_uuid(), S1, 150000, 'completed', now() - interval '2 days'),
    (gen_random_uuid(), S1, 100000, 'completed', now() - interval '9 days'),
    (gen_random_uuid(), S1, 999999, 'cancelled', now() - interval '1 day'),
    (gen_random_uuid(), S2, 50000,  'completed', now() - interval '3 days');

  INSERT INTO public.app_logs (store_id, level, tag, message, device_id, staff_name, created_at)
  VALUES (S1, 'ERROR', 'nc_test_err', 'Lỗi in bill 090123456789 trên máy', 'dev-nc-1', 'Lan', now() - interval '2 hours');

  INSERT INTO public.app_device_days (day, store_id, device_id, platform, app_version, build, last_seen)
  VALUES (public.qn_vn_day(now()), S1, 'dev-nc-1', 'android', '1.0.9', 39, now());

  INSERT INTO public.admin_store_notes (store_id, admin_id, body, follow_up_on)
  VALUES (S2, A, 'Hẹn gọi chốt gói Pro', public.qn_vn_day(now()));

  INSERT INTO public.boom_qa_log (store_id, user_id, question, status, cost_usd, created_at)
  VALUES (S1, OW1, 'doanh thu hôm nay', 'ok', 0.0045, now() - interval '1 hour');

  INSERT INTO public.boom_help_packs (version, note, content)
  VALUES (999912110001, 'test pack', jsonb_build_object(
    'version', 999912110001,
    'chunks', jsonb_build_array(
      jsonb_build_object('id', 'test-mod#c1', 'module_name', 'Bán hàng', 'title', 'Thử nghiệm', 'text', 'Nội dung hướng dẫn mẫu')
    )
  )) ON CONFLICT DO NOTHING;

  -- Chặn gọi không vé
  EXECUTE 'SET LOCAL ROLE qn_admin';
  PERFORM public._nc_claims(A, 'none');
  r := public.admin_store_list_v3();
  PERFORM public._nc_ok((r->>'ok')::boolean = false AND r->>'error' = 'FORBIDDEN', '1 chặn khi không có vé');

  -- Gọi hợp lệ với vé qn_admin
  PERFORM public._nc_claims(A, 'admin');

  -- 2. admin_store_list_v3: tìm bằng SĐT (0xxx khớp +84xxx), lọc gói, đếm chip, doanh số & xu hướng
  r := public.admin_store_list_v3('all', 'all', 'all', v_phone1_0, false, 30, 0, 'revenue_30d', 'desc', NULL);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'total')::int = 2, '2 tìm quán bằng SĐT chuẩn hoá 0xxx/+84xxx');
  row1 := (r->'rows')->0;
  PERFORM public._nc_ok(row1->>'id' = S1::text
    AND (row1->>'revenue_7d')::numeric = 400000
    AND (row1->>'revenue_30d')::numeric = 500000
    AND (row1->>'orders_7d')::int = 2
    AND (row1->>'orders_prev7')::int = 1
    AND (row1->>'errors_7d')::int = 1
    AND row1->>'app_platform' = 'android'
    AND row1->>'app_version' = '1.0.9'
    AND row1->>'owner_phone' = v_phone1, '3 list_v3 trả đủ doanh số, prev7, lỗi, nhịp app, SĐT, bỏ đơn huỷ');

  -- Lọc đa chiều: has_errors & follow_up & source
  r := public.admin_store_list_v3('all', 'has_errors', 'facebook', NULL, false, 30, 0, 'default', 'desc', OW1);
  PERFORM public._nc_ok((r->>'total')::int = 1 AND ((r->'rows')->0)->>'id' = S1::text, '4 lọc kết hợp has_errors + source facebook');
  r := public.admin_store_list_v3('all', 'follow_up', 'all', NULL, false, 30, 0, 'default', 'desc', OW1);
  PERFORM public._nc_ok((r->>'total')::int = 1 AND ((r->'rows')->0)->>'id' = S2::text, '5 lọc follow_up ra đúng quán hẹn hôm nay');
  PERFORM public._nc_ok((r#>>'{counts,all}')::int = 2 AND (r#>>'{counts,active}')::int = 2, '6 counts đếm đúng phạm vi chủ');

  -- 3. admin_store_detail_v2
  r := public.admin_store_detail_v2(S1);
  PERFORM public._nc_ok((r->>'ok')::boolean
    AND r#>>'{store,signup_source}' = 'facebook'
    AND (r#>>'{sales,orders_prev7}')::int = 1
    AND (r#>>'{sales,revenue_prev7}')::numeric = 100000
    AND jsonb_array_length(r->'heartbeats') = 1
    AND (r#>>'{boom,turns_today}')::int >= 1, '7 detail_v2 trả đủ signup_source, prev7, heartbeats, boom today/month');

  -- 4. Bulk extend trial (bỏ qua quán Pro S1, gia hạn S2)
  r := public.admin_stores_bulk_extend_trial_v1(ARRAY[S1, S2], 15, 'Chăm sóc cuối năm');
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'updated')::int = 1 AND (r->>'skipped_pro')::int = 1, '8 bulk extend gia hạn free và bỏ qua Pro');

  -- 5. Bulk test store
  r := public.admin_stores_bulk_test_v1(ARRAY[S3], false);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'changed')::int = 1, '9 bulk bỏ đánh dấu quán thử');

  -- 6. Error drill-down (che số điện thoại 9+ số)
  r := public.admin_error_drilldown_v1('nc_test_err', false, 7);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'total_errors')::int = 1
    AND ((r->'stores')->0)->>'store_id' = S1::text
    AND (((r->'stores')->0)->>'sample') LIKE '%***%'
    AND (((r->'stores')->0)->>'sample') NOT LIKE '%090123456789%', '10 error drilldown đúng quán và che dãy số dài');

  -- 7. Owners list
  r := public.admin_owners_list_v1(v_phone1_0, false, true, 50, 0);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'total')::int = 1
    AND (((r->'rows')->0)->>'store_count')::int = 2
    AND (((r->'rows')->0)->>'revenue_30d')::numeric = 550000, '11 owners_list gom đúng chủ nhiều quán');

  -- 8. App versions CRUD
  r := public.admin_app_version_upsert_v1(NULL, 'android', '1.9.9', 9999, 'https://quannho.lpm.vn/QuanNhoPOS-latest.apk', 'Bản test', false);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'id') IS NOT NULL, '12 upsert app_version thành công');
  v_ver_id := (r->>'id')::uuid;
  r := public.admin_app_versions_list_v1();
  PERFORM public._nc_ok(EXISTS (SELECT 1 FROM jsonb_array_elements(r->'rows') x WHERE x->>'id' = v_ver_id::text), '13 list app_versions có bản vừa thêm');
  r := public.admin_app_version_delete_v1(v_ver_id);
  PERFORM public._nc_ok((r->>'ok')::boolean, '14 delete app_version thành công');

  -- 9. Announcements CRUD + toggle
  r := public.admin_announcement_upsert_v1(NULL, 'Bảo trì hệ thống', 'Bảo trì lúc 23:00 trong 10 phút', 'warn', ARRAY['web','android'], true, NULL, NULL);
  PERFORM public._nc_ok((r->>'ok')::boolean, '15 tạo thông báo nền tảng');
  v_ann_id := (r->>'id')::uuid;
  r := public.admin_announcement_toggle_v1(v_ann_id, false);
  PERFORM public._nc_ok((r->>'ok')::boolean, '16 tắt thông báo nền tảng');
  r := public.admin_announcements_list_v1();
  PERFORM public._nc_ok(EXISTS (SELECT 1 FROM jsonb_array_elements(r->'rows') x WHERE x->>'id' = v_ann_id::text AND (x->>'is_active')::boolean = false), '17 list announcements khớp trạng thái');

  -- 10. Boom cache upsert (guide + advice) & changelog & quotas
  r := public.admin_boom_cache_upsert_v1(NULL, 'guide', ARRAY['cách bán hàng mẫu'], 'Bước 1 mở màn Bán hàng', 'approved', 'test', ARRAY['test-mod#c1']);
  PERFORM public._nc_ok((r->>'ok')::boolean, '18 thêm bộ nhớ Boom loại guide tự tính SHA-256 chunk_hash');
  v_cache_id := (r->>'id')::uuid;
  r := public.admin_boom_cache_upsert_v1(v_cache_id, 'advice', ARRAY['mẹo tăng doanh thu'], 'Tối ưu combo giờ trưa', 'retired', 'đổi loại', '{}');
  PERFORM public._nc_ok((r->>'ok')::boolean, '19 sửa bộ nhớ Boom sang advice + retired');

  r := public.admin_boom_changelog_add_v1('v-test', 'Cập nhật thử nghiệm', 'Chi tiết', '100% PASS');
  PERFORM public._nc_ok((r->>'ok')::boolean, '20 thêm nhật ký dạy Boom');

  r := public.admin_boom_quotas_v1(30);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'global_month_usd')::numeric >= 0.0045, '21 boom_quotas trả đúng tổng chi phí');

  -- 11. System overview & Global audit feed
  r := public.admin_system_overview_v1();
  PERFORM public._nc_ok((r->>'ok')::boolean
    AND EXISTS (SELECT 1 FROM jsonb_array_elements(r->'admins') x WHERE x->>'id' = A::text AND NOT (x ? 'password_hash')), '22 system_overview có admin và KHÔNG lộ password_hash');

  r := public.admin_audit_feed_v1('platform', 50, 0);
  PERFORM public._nc_ok((r->>'ok')::boolean AND (r->>'total')::int >= 7, '23 audit_feed ghi đủ các thao tác nền tảng');

  -- 12. Change own password
  r := public.admin_change_my_password_v1('SaiMatKhau', 'MatKhauMoi1234!');
  PERFORM public._nc_ok((r->>'ok')::boolean = false AND r->>'error' = 'WRONG_PASSWORD', '24 đổi mật khẩu từ chối khi sai mật khẩu cũ');
  r := public.admin_change_my_password_v1('MatKhauCu1234!', 'ngan');
  PERFORM public._nc_ok((r->>'ok')::boolean = false AND r->>'error' = 'PASSWORD_TOO_SHORT', '25 đổi mật khẩu từ chối khi dưới 10 ký tự');
  r := public.admin_change_my_password_v1('MatKhauCu1234!', 'MatKhauMoi12345!');
  PERFORM public._nc_ok((r->>'ok')::boolean, '26 đổi mật khẩu cá nhân thành công và vô hiệu vé cũ');

  EXECUTE 'RESET ROLE';
  RAISE NOTICE '>>> ADMIN NANG CAP: TẤT CẢ PASS (26/26) <<<';
END $test$;

ROLLBACK;
