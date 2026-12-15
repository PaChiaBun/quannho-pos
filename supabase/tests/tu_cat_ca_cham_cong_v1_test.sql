-- =============================================================================
-- Test transactional cho 20261211_tu_cat_ca_cham_cong_v1.sql (tự ROLLBACK, không để lại rác)
-- =============================================================================
BEGIN;

DO $$
DECLARE
  v_store     UUID;
  v_user_a    UUID := gen_random_uuid(); -- có ca Sáng 07:00-12:00
  v_user_b    UUID := gen_random_uuid(); -- không có ca phân công
  v_user_c    UUID := gen_random_uuid(); -- có ca Đêm 22:00-06:00
  v_shift_am  UUID := gen_random_uuid();
  v_shift_nt  UUID := gen_random_uuid();
  v_rec       RECORD;
  v_s1        UUID;
  v_s2        UUID;
  v_s3        UUID;
  v_s4        UUID;
  v_closed    INTEGER;
  v_out       TIMESTAMPTZ;
  v_forgot    BOOLEAN;
  v_auto      TIMESTAMPTZ;
BEGIN
  SELECT id INTO v_store FROM public.stores LIMIT 1;
  IF v_store IS NULL THEN
    RAISE EXCEPTION 'FAIL: không có store nào để test';
  END IF;

  -- Tạo 3 tài khoản + 2 cấu hình ca thử (trong transaction sẽ tự ROLLBACK)
  INSERT INTO public.user_accounts (id, phone, password_hash, display_name)
  VALUES
    (v_user_a, '+84999000101', 'test_hash_a', 'NV Test A'),
    (v_user_b, '+84999000102', 'test_hash_b', 'NV Test B'),
    (v_user_c, '+84999000103', 'test_hash_c', 'NV Test C');

  INSERT INTO public.store_shift_configs (id, store_id, name, start_hour, start_minute, end_hour, end_minute, is_active)
  VALUES
    (v_shift_am, v_store, 'Ca Sáng Test', 7, 0, 12, 0, TRUE),
    (v_shift_nt, v_store, 'Ca Đêm Test', 22, 0, 6, 0, TRUE);

  INSERT INTO public.store_members (store_id, user_id, role, is_owner, shift_config_id)
  VALUES
    (v_store, v_user_a, 'waiter', FALSE, v_shift_am),
    (v_store, v_user_b, 'waiter', FALSE, NULL),
    (v_store, v_user_c, 'waiter', FALSE, v_shift_nt);

  -- TEST 1: NV có ca Sáng (07:00-12:00), vào lúc 06:55, kiểm tra lúc 14:30 -> trigger=14:00, auto_out=12:00
  SELECT * INTO v_rec FROM public.compute_shift_auto_cutoff_v1(
    v_store, v_user_a,
    '2026-12-10 06:55:00+07'::timestamptz,
    '2026-12-10 14:30:00+07'::timestamptz,
    14
  );
  IF v_rec.trigger_at <> '2026-12-10 14:00:00+07'::timestamptz
     OR v_rec.auto_clock_out <> '2026-12-10 12:00:00+07'::timestamptz
     OR v_rec.matched_shift <> 'Ca Sáng Test' THEN
    RAISE EXCEPTION 'FAIL Test 1: %', v_rec;
  END IF;
  RAISE NOTICE 'PASS Test 1: Khớp ca Sáng 07:00-12:00 -> trigger 14:00, cắt 12:00';

  -- TEST 2: NV có ca Sáng (07:00-12:00) nhưng đi làm thay ca Tối lúc 17:00 -> KHÔNG cắt ở 12:00, rơi về trần 14h & +8h
  SELECT * INTO v_rec FROM public.compute_shift_auto_cutoff_v1(
    v_store, v_user_a,
    '2026-12-10 17:00:00+07'::timestamptz,
    '2026-12-11 08:00:00+07'::timestamptz,
    14
  );
  IF v_rec.matched_shift IS NOT NULL
     OR v_rec.trigger_at <> '2026-12-11 07:00:00+07'::timestamptz
     OR v_rec.auto_clock_out <> '2026-12-11 01:00:00+07'::timestamptz THEN
    RAISE EXCEPTION 'FAIL Test 2: %', v_rec;
  END IF;
  RAISE NOTICE 'PASS Test 2: Làm trái khung ca -> fallback an toàn 14h / +8h';

  -- TEST 3: Ca Đêm qua nửa đêm (22:00-06:00), vào lúc 21:50 -> trigger 08:00 hôm sau, cắt 06:00 hôm sau
  SELECT * INTO v_rec FROM public.compute_shift_auto_cutoff_v1(
    v_store, v_user_c,
    '2026-12-10 21:50:00+07'::timestamptz,
    '2026-12-11 09:00:00+07'::timestamptz,
    14
  );
  IF v_rec.trigger_at <> '2026-12-11 08:00:00+07'::timestamptz
     OR v_rec.auto_clock_out <> '2026-12-11 06:00:00+07'::timestamptz
     OR v_rec.matched_shift <> 'Ca Đêm Test' THEN
    RAISE EXCEPTION 'FAIL Test 3: %', v_rec;
  END IF;
  RAISE NOTICE 'PASS Test 3: Ca qua đêm 22:00-06:00 -> trigger 08:00, cắt 06:00 (+1 ngày)';

  -- TEST 4: auto_close_stale_shifts_v1 đóng ca quá hạn & GIỮ NGUYÊN ca mới vào 2 tiếng trước
  INSERT INTO public.staff_shifts (store_id, user_id, clock_in)
  VALUES (v_store, v_user_b, NOW() - INTERVAL '30 hours') RETURNING id INTO v_s1;
  INSERT INTO public.staff_shifts (store_id, user_id, clock_in)
  VALUES (v_store, v_user_b, NOW() - INTERVAL '2 hours') RETURNING id INTO v_s2;

  SELECT count(*) INTO v_closed
  FROM public.auto_close_stale_shifts_v1(v_store, v_user_b, 14);
  IF v_closed <> 1 THEN
    RAISE EXCEPTION 'FAIL Test 4: expected 1 closed, got %', v_closed;
  END IF;

  SELECT clock_out, is_forgot_clockout, auto_closed_at INTO v_out, v_forgot, v_auto
  FROM public.staff_shifts WHERE id = v_s1;
  IF v_out IS NULL OR v_forgot <> TRUE OR v_auto IS NULL THEN
    RAISE EXCEPTION 'FAIL Test 4 s1 state: out=%, forgot=%, auto=%', v_out, v_forgot, v_auto;
  END IF;
  IF (SELECT clock_out FROM public.staff_shifts WHERE id = v_s2) IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL Test 4: ca mới 2h bị đóng nhầm';
  END IF;
  RAISE NOTICE 'PASS Test 4: RPC tự cắt đúng ca treo 30h và giữ nguyên ca đang làm 2h';

  -- TEST 5: Trigger BEFORE UPDATE chặn bấm RA CA sau 5 ngày (bảo vệ cả app bản cũ)
  INSERT INTO public.staff_shifts (store_id, user_id, clock_in)
  VALUES (v_store, v_user_b, NOW() - INTERVAL '120 hours') RETURNING id INTO v_s3;

  UPDATE public.staff_shifts SET clock_out = NOW() WHERE id = v_s3;
  SELECT clock_out, is_forgot_clockout, auto_closed_at INTO v_out, v_forgot, v_auto
  FROM public.staff_shifts WHERE id = v_s3;
  IF EXTRACT(EPOCH FROM (v_out - (SELECT clock_in FROM public.staff_shifts WHERE id = v_s3))) / 3600.0 > 8.1
     OR v_forgot <> TRUE OR v_auto IS NULL THEN
    RAISE EXCEPTION 'FAIL Test 5 trigger cap: out=%, forgot=%, auto=%', v_out, v_forgot, v_auto;
  END IF;
  RAISE NOTICE 'PASS Test 5: Trigger tự cắt khi bấm RA CA sau 120h (còn đúng 8h + cờ quên chốt)';

  -- TEST 6: Quản lý điều chỉnh (is_manager_overridden = true) được lưu giờ thực tế và gỡ cờ quên chốt
  UPDATE public.staff_shifts
  SET clock_out = clock_in + INTERVAL '10 hours',
      is_manager_overridden = TRUE,
      is_forgot_clockout = FALSE,
      override_reason = 'Đã xác nhận camera',
      override_by = 'Chủ quán'
  WHERE id = v_s3;
  SELECT clock_out, is_forgot_clockout INTO v_out, v_forgot
  FROM public.staff_shifts WHERE id = v_s3;
  IF ROUND(EXTRACT(EPOCH FROM (v_out - (SELECT clock_in FROM public.staff_shifts WHERE id = v_s3))) / 3600.0) <> 10
     OR v_forgot <> FALSE THEN
    RAISE EXCEPTION 'FAIL Test 6 manager override: out=%, forgot=%', v_out, v_forgot;
  END IF;
  RAISE NOTICE 'PASS Test 6: Quản lý điều chỉnh giữ đúng 10h & gỡ cờ quên chốt';

  -- TEST 7: Chặn clock_out < clock_in
  INSERT INTO public.staff_shifts (store_id, user_id, clock_in)
  VALUES (v_store, v_user_b, NOW()) RETURNING id INTO v_s4;
  BEGIN
    UPDATE public.staff_shifts SET clock_out = clock_in - INTERVAL '1 hour' WHERE id = v_s4;
    RAISE EXCEPTION 'FAIL Test 7: không chặn clock_out < clock_in';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%sớm hơn giờ vào ca%' THEN
      RAISE;
    END IF;
  END;
  RAISE NOTICE 'PASS Test 7: Chặn thành công clock_out < clock_in';

  RAISE NOTICE 'TẤT CẢ 7/7 TEST TỰ CẮT CA CHẤM CÔNG ĐẠT';
END $$;

ROLLBACK;
