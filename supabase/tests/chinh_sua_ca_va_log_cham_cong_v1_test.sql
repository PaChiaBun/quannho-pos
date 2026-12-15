-- =============================================================================
-- Test transactional cho 20261213_chinh_sua_ca_va_log_cham_cong_v1.sql
-- (Chạy trong BEGIN ... ROLLBACK, không để lại dữ liệu rác)
-- =============================================================================

BEGIN;

DO $$
DECLARE
  v_store      UUID;
  v_staff_uid  UUID := gen_random_uuid();
  v_shift_id   UUID;
  v_manual_id  UUID;
  v_period_id  UUID;
  v_res        JSONB;
  v_row        RECORD;
  v_log_count  INTEGER;
BEGIN
  SELECT id INTO v_store FROM public.stores LIMIT 1;
  IF v_store IS NULL THEN
    RAISE EXCEPTION 'FAIL: không có store nào để test';
  END IF;

  INSERT INTO public.user_accounts (id, phone, password_hash, display_name)
  VALUES (v_staff_uid, '+84999000299', 'test_hash_adj', 'NV Test Điều Chỉnh');

  INSERT INTO public.store_members (store_id, user_id, role, is_owner)
  VALUES (v_store, v_staff_uid, 'waiter', FALSE);

  -- Tạo 1 ca chuẩn 08:00 - 16:00 (8 tiếng) ngày 2025-01-15 (không đụng kỳ hiện tại)
  INSERT INTO public.staff_shifts (store_id, user_id, clock_in, clock_out, is_late, late_minutes)
  VALUES (
    v_store,
    v_staff_uid,
    '2025-01-15 08:00:00+07'::timestamptz,
    '2025-01-15 16:00:00+07'::timestamptz,
    TRUE,
    18
  )
  RETURNING id INTO v_shift_id;

  -- TEST 1: Cộng +30 phút phải lưu time_adjustment_minutes = 30 và ghi log minh bạch
  v_res := public.adjust_staff_shift_v1(
    p_store_id      => v_store,
    p_shift_id      => v_shift_id,
    p_reason        => 'Hỗ trợ dọn kho cuối ca',
    p_delta_minutes => 30,
    p_actor_name    => 'Chủ quán Test'
  );
  IF (v_res->>'time_adjustment_minutes')::int <> 30
     OR v_res->>'action_type' <> 'add_remove_minutes' THEN
    RAISE EXCEPTION 'FAIL Test 1: %', v_res;
  END IF;

  -- TEST 2: Trừ -15 phút cộng dồn thành +15 phút, tổng 2 dòng log trong staff_shift_adjustments
  v_res := public.adjust_staff_shift_v1(
    p_store_id      => v_store,
    p_shift_id      => v_shift_id,
    p_reason        => 'Ra ngoài việc riêng 15 phút',
    p_delta_minutes => -15,
    p_actor_name    => 'Quản lý Test'
  );
  IF (v_res->>'time_adjustment_minutes')::int <> 15 THEN
    RAISE EXCEPTION 'FAIL Test 2: expected 15, got %', v_res;
  END IF;

  SELECT count(*) INTO v_log_count
  FROM public.staff_shift_adjustments
  WHERE shift_id = v_shift_id;
  IF v_log_count <> 2 THEN
    RAISE EXCEPTION 'FAIL Test 2 log count: expected 2, got %', v_log_count;
  END IF;

  -- TEST 3: Sửa giờ vào/ra phải bảo toàn original_clock_in/original_clock_out và miễn phạt muộn
  v_res := public.adjust_staff_shift_v1(
    p_store_id      => v_store,
    p_shift_id      => v_shift_id,
    p_reason        => 'Đi mua đá cho quán trước giờ vào ca',
    p_new_clock_in  => '2025-01-15 07:45:00+07'::timestamptz,
    p_waive_late    => TRUE,
    p_actor_name    => 'Chủ quán Test'
  );
  SELECT original_clock_in, clock_in, late_waived INTO v_row
  FROM public.staff_shifts WHERE id = v_shift_id;
  IF v_row.original_clock_in <> '2025-01-15 08:00:00+07'::timestamptz
     OR v_row.clock_in <> '2025-01-15 07:45:00+07'::timestamptz
     OR v_row.late_waived <> TRUE THEN
    RAISE EXCEPTION 'FAIL Test 3 original/late_waived: %', v_row;
  END IF;

  -- TEST 4: Bắt buộc nhập lý do (rỗng phải bị chặn)
  BEGIN
    PERFORM public.adjust_staff_shift_v1(
      p_store_id => v_store, p_shift_id => v_shift_id, p_reason => '   ', p_delta_minutes => 15
    );
    RAISE EXCEPTION 'FAIL Test 4: không chặn lý do trống';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%SHIFT_REASON_REQUIRED%' THEN RAISE; END IF;
  END;

  -- TEST 5: Trừ quá thời lượng ca khiến thời gian âm phải bị chặn
  BEGIN
    PERFORM public.adjust_staff_shift_v1(
      p_store_id => v_store, p_shift_id => v_shift_id, p_reason => 'Trừ quá tay', p_delta_minutes => -600
    );
    RAISE EXCEPTION 'FAIL Test 5: không chặn thời lượng âm';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%SHIFT_NEGATIVE_DURATION%' THEN RAISE; END IF;
  END;

  -- TEST 6: Tạo ca bù thủ công ghi đủ staff_shifts + staff_shift_adjustments
  v_res := public.create_manual_shift_v1(
    p_store_id   => v_store,
    p_user_id    => v_staff_uid,
    p_clock_in   => '2025-01-16 08:00:00+07'::timestamptz,
    p_clock_out  => '2025-01-16 14:00:00+07'::timestamptz,
    p_reason     => 'NV quên mang điện thoại nên quản lý tạo ca bù',
    p_actor_name => 'Chủ quán Test'
  );
  v_manual_id := (v_res->>'shift_id')::uuid;
  IF v_manual_id IS NULL THEN
    RAISE EXCEPTION 'FAIL Test 6 create_manual_shift_v1: %', v_res;
  END IF;
  SELECT count(*) INTO v_log_count
  FROM public.staff_shift_adjustments
  WHERE shift_id = v_manual_id AND action_type = 'create_manual_shift';
  IF v_log_count <> 1 THEN
    RAISE EXCEPTION 'FAIL Test 6 manual log count: %', v_log_count;
  END IF;

  -- TEST 7: Kỳ lương đã approved phải chặn tuyệt đối adjust_staff_shift_v1 & create_manual_shift_v1
  INSERT INTO public.payroll_periods (store_id, name, period_type, from_date, to_date, status)
  VALUES (v_store, 'Kỳ Test Khoá 01/2025', 'monthly', '2025-01-01', '2025-01-31', 'approved')
  RETURNING id INTO v_period_id;

  BEGIN
    PERFORM public.adjust_staff_shift_v1(
      p_store_id => v_store, p_shift_id => v_shift_id, p_reason => 'Cố sửa kỳ đã khoá', p_delta_minutes => 15
    );
    RAISE EXCEPTION 'FAIL Test 7a: không chặn sửa ca trong kỳ lương đã duyệt';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%SHIFT_PAYROLL_LOCKED%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.create_manual_shift_v1(
      p_store_id  => v_store,
      p_user_id   => v_staff_uid,
      p_clock_in  => '2025-01-20 08:00:00+07'::timestamptz,
      p_clock_out => '2025-01-20 12:00:00+07'::timestamptz,
      p_reason    => 'Cố thêm ca vào kỳ đã khoá'
    );
    RAISE EXCEPTION 'FAIL Test 7b: không chặn tạo ca bù trong kỳ đã duyệt';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%SHIFT_PAYROLL_LOCKED%' THEN RAISE; END IF;
  END;

  RAISE NOTICE 'TẤT CẢ 7/7 TEST CHỈNH SỬA CA & LOG CHẤM CÔNG ĐẠT';
END $$;

ROLLBACK;
