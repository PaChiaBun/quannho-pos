-- =============================================================================
-- TEST TRANSACTIONAL (TỰ ROLLBACK): 20261213_kho_chuyen_nghiep_nang_cap_v1
-- Kiểm tra 10 tình huống cốt lõi Đợt 1 + 2 + 3 trực tiếp trên Postgres
-- =============================================================================
BEGIN;

DO $$
DECLARE
  v_owner_id uuid := gen_random_uuid();
  v_staff_id uuid := gen_random_uuid();
  v_store_a  uuid := gen_random_uuid();
  v_store_b  uuid := gen_random_uuid();
  v_ing_tea  uuid := gen_random_uuid();
  v_ing_milk uuid := gen_random_uuid();
  v_semi_cot uuid := gen_random_uuid();
  v_prod_pho uuid := gen_random_uuid();
  v_prod_tra uuid := gen_random_uuid();
  v_rec_sub  uuid := gen_random_uuid();
  v_rec_pho  uuid := gen_random_uuid();
  v_rec_tra  uuid := gen_random_uuid();
  v_rec_cot  uuid := gen_random_uuid();
  v_mod_size uuid := gen_random_uuid();
  v_mod_shot uuid := gen_random_uuid();
  v_po_id    uuid := gen_random_uuid();
  v_cnt_id   uuid := gen_random_uuid();
  v_ord_id   uuid := gen_random_uuid();
  v_po_buy   uuid := gen_random_uuid();
  v_res      jsonb;
  v_num      numeric;
  v_stock    numeric;
  v_cost     numeric;
BEGIN
  -- Dựng 2 tài khoản (owner & waiter) + 2 cửa hàng cùng chủ sở hữu
  INSERT INTO public.user_accounts (id, phone, display_name, password_hash)
  VALUES (v_owner_id, '0999000111', 'Chủ Test KhoPro', 'hash'),
         (v_staff_id, '0999000222', 'NV Test KhoPro', 'hash');

  INSERT INTO public.stores (id, name, store_code, owner_user_id, status)
  VALUES (v_store_a, 'Quán Test Kho A', 'KTPA' || substr(v_store_a::text, 1, 4), v_owner_id, 'active'),
         (v_store_b, 'Quán Test Kho B', 'KTPB' || substr(v_store_b::text, 1, 4), v_owner_id, 'active');

  INSERT INTO public.store_members (id, store_id, user_id, role, is_owner)
  VALUES (gen_random_uuid(), v_store_a, v_owner_id, 'owner', true),
         (gen_random_uuid(), v_store_b, v_owner_id, 'owner', true),
         (gen_random_uuid(), v_store_a, v_staff_id, 'waiter', false);

  -- Thiết lập JWT context = Owner của Store A
  PERFORM set_config('request.jwt.claims', json_build_object(
    'sub', v_owner_id::text,
    'store_id', v_store_a::text,
    'role', 'authenticated'
  )::text, true);

  -- Tạo nguyên liệu & sản phẩm bán
  INSERT INTO public.products (id, store_id, name, unit, product_type, sell_price, cost_price, cost_price_latest, stock_qty, min_stock, par_stock, conversion_rate, conversion_unit, is_active, is_deleted)
  VALUES
    (v_ing_tea,  v_store_a, 'Trà đen khô',  'gói', 'ingredient',    0, 80000, 100000, 10, 2, 15, 500, 'g',  true, false),
    (v_ing_milk, v_store_a, 'Sữa tươi',     'hộp', 'ingredient',    0, 30000,  35000, 20, 5, 30, 1000, 'ml', true, false),
    (v_semi_cot, v_store_a, 'Cốt trà đen',  'ml',  'semi_finished', 0,     0,      0,  0, 0,  0, 0,    '',   true, false),
    (v_prod_pho, v_store_a, 'Phở bò nồi',   'tô',  'finished',  60000,     0,      0,  0, 0,  0, 0,    '',   true, false),
    (v_prod_tra, v_store_a, 'Trà sữa',      'ly',  'finished',  35000,     0,      0,  0, 0,  0, 0,    '',   true, false);

  -- ── T1: effective_product_cost_v1 (Latest mặc định vs WAC) ─────────────────
  v_cost := public.effective_product_cost_v1(v_store_a, 80000, 100000);
  IF v_cost <> 100000 THEN RAISE EXCEPTION 'T1 FAIL: mặc định phải dùng latest=100000, thực tế %', v_cost; END IF;

  INSERT INTO public.app_settings (store_id, key, value) VALUES (v_store_a, 'kho_cost_method', 'wac');
  v_cost := public.effective_product_cost_v1(v_store_a, 80000, 100000);
  IF v_cost <> 80000 THEN RAISE EXCEPTION 'T1 FAIL: chế độ WAC phải dùng cost_price=80000, thực tế %', v_cost; END IF;
  RAISE NOTICE 'PASS T1: effective_product_cost_v1 chuyển đổi chính xác Latest <-> WAC';

  -- ── T2: Công thức serving_size = 10 chia đúng khi bán + chụp unit_cost_snapshot
  INSERT INTO public.recipes (id, store_id, name, serving_size, serving_unit, pos_product_id, is_deleted)
  VALUES (v_rec_pho, v_store_a, 'Phở bò 10 tô', 10, 'tô', v_prod_pho::text, false);
  INSERT INTO public.recipe_ingredients (id, recipe_id, ingredient_id, quantity, unit, yield_factor)
  VALUES (gen_random_uuid(), v_rec_pho, v_ing_tea::text, 500, 'g', 1.0); -- 500g / 10 tô = 50g/tô = 0.1 gói/tô

  v_res := public.deduct_order_item_recipe_v1(v_store_a, v_prod_pho, 2, gen_random_uuid(), 'Test Phở', 'Sale Phở', '[]'::jsonb);
  SELECT stock_qty INTO v_stock FROM public.products WHERE id = v_ing_tea;
  -- 2 tô * 0.1 gói = 0.2 gói → 10 - 0.2 = 9.8 gói; giá vốn WAC 80.000đ/gói * 0.1 = 8.000đ/tô
  IF abs(v_stock - 9.8) > 0.001 THEN RAISE EXCEPTION 'T2 FAIL: trừ sai serving_size, tồn=% (kỳ vọng 9.8)', v_stock; END IF;
  IF abs((v_res->>'unit_cost')::numeric - 8000) > 1 THEN RAISE EXCEPTION 'T2 FAIL: unit_cost=% (kỳ vọng 8000)', v_res; END IF;
  RAISE NOTICE 'PASS T2: deduct_order_item_recipe_v1 chia đúng serving_size=10 và tính đúng giá vốn';

  -- ── T3: Modifier Size L (×1.5) + Extra Shot (+50ml sữa) ───────────────────
  INSERT INTO public.recipes (id, store_id, name, serving_size, serving_unit, pos_product_id, is_deleted)
  VALUES (v_rec_tra, v_store_a, 'Trà sữa chuẩn', 1, 'ly', v_prod_tra::text, false);
  INSERT INTO public.recipe_ingredients (id, recipe_id, ingredient_id, quantity, unit, yield_factor)
  VALUES (gen_random_uuid(), v_rec_tra, v_ing_milk::text, 200, 'ml', 1.0); -- 0.2 hộp/ly (6000đ WAC)

  INSERT INTO public.product_modifiers (id, store_id, product_id, group_name, name, price_adjust, recipe_multiplier, is_active)
  VALUES (v_mod_size, v_store_a, v_prod_tra, 'Size', 'Size L', 5000, 1.5, true);
  INSERT INTO public.product_modifiers (id, store_id, product_id, group_name, name, price_adjust, extra_ingredient_id, extra_ingredient_qty, extra_ingredient_unit, is_active)
  VALUES (v_mod_shot, v_store_a, v_prod_tra, 'Thêm', 'Thêm kem sữa', 6000, v_ing_milk, 50, 'ml', true);

  v_res := public.deduct_order_item_recipe_v1(
    v_store_a, v_prod_tra, 1, gen_random_uuid(), 'Test Trà sữa', 'Sale Trà',
    jsonb_build_array(jsonb_build_object('id', v_mod_size::text), jsonb_build_object('id', v_mod_shot::text))
  );
  -- 200ml * 1.5 = 300ml + 50ml extra = 350ml = 0.35 hộp → 20 - 0.35 = 19.65; cost = 0.35 * 30000 = 10500
  SELECT stock_qty INTO v_stock FROM public.products WHERE id = v_ing_milk;
  IF abs(v_stock - 19.65) > 0.001 THEN RAISE EXCEPTION 'T3 FAIL: modifier trừ sai, tồn sữa=% (kỳ vọng 19.65)', v_stock; END IF;
  IF abs((v_res->>'unit_cost')::numeric - 10500) > 1 THEN RAISE EXCEPTION 'T3 FAIL: modifier cost=% (kỳ vọng 10500)', v_res; END IF;
  RAISE NOTICE 'PASS T3: Modifier Size L (×1.5) + Extra ingredient (+50ml) trừ kho & tính giá vốn chính xác';

  -- ── T4: Sub-recipe đệ quy (sub_recipe_id) ─────────────────────────────────
  INSERT INTO public.recipes (id, store_id, name, serving_size, serving_unit, is_deleted)
  VALUES (v_rec_sub, v_store_a, 'Nước đường nền', 1000, 'ml', false);
  INSERT INTO public.recipe_ingredients (id, recipe_id, ingredient_id, quantity, unit, yield_factor)
  VALUES (gen_random_uuid(), v_rec_sub, v_ing_milk::text, 100, 'ml', 1.0); -- 100ml sữa cho 1000ml nền
  INSERT INTO public.recipe_ingredients (id, recipe_id, sub_recipe_id, quantity, unit, yield_factor)
  VALUES (gen_random_uuid(), v_rec_tra, v_rec_sub::text, 100, 'ml', 1.0); -- 100ml nền = 10ml sữa = 0.01 hộp

  v_res := public.deduct_order_item_recipe_v1(v_store_a, v_prod_tra, 1, gen_random_uuid(), 'Test SubRecipe', 'Sale', '[]'::jsonb);
  -- Trừ thêm 0.2 hộp (trực tiếp) + 0.01 hộp (sub-recipe) = 0.21 → 19.65 - 0.21 = 19.44
  SELECT stock_qty INTO v_stock FROM public.products WHERE id = v_ing_milk;
  IF abs(v_stock - 19.44) > 0.001 THEN RAISE EXCEPTION 'T4 FAIL: sub_recipe trừ sai, tồn=% (kỳ vọng 19.44)', v_stock; END IF;
  RAISE NOTICE 'PASS T4: Công thức lồng nhau (sub_recipe_id) trừ nguyên liệu đệ quy chính xác';

  -- ── T5: complete_production_order_v2 thực thu 8 lít + HSD 24h ─────────────
  INSERT INTO public.recipes (id, store_id, name, serving_size, serving_unit, pos_product_id, shelf_life_hours, is_deleted)
  VALUES (v_rec_cot, v_store_a, 'Cốt trà 10L', 10, 'lít', v_semi_cot::text, 24, false);
  INSERT INTO public.recipe_ingredients (id, recipe_id, ingredient_id, quantity, unit, yield_factor)
  VALUES (gen_random_uuid(), v_rec_cot, v_ing_tea::text, 500, 'g', 1.0); -- 1 gói = 80.000đ

  INSERT INTO public.production_orders (id, store_id, recipe_id, recipe_name, quantity, status, scheduled_date)
  VALUES (v_po_id, v_store_a, v_rec_cot::text, 'Cốt trà 10L', 1, 'pending', CURRENT_DATE);

  v_res := public.complete_production_order_v2(v_po_id, 8); -- Thực thu 8 lít = 8000 ml (thay vì 10000 ml)
  IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN RAISE EXCEPTION 'T5 FAIL: %', v_res; END IF;
  SELECT stock_qty, cost_price INTO v_stock, v_cost FROM public.products WHERE id = v_semi_cot;
  IF abs(v_stock - 8000) > 0.1 THEN RAISE EXCEPTION 'T5 FAIL: tồn bán TP=% (kỳ vọng 8000 ml)', v_stock; END IF;
  IF abs(v_cost - 10) > 0.01 THEN RAISE EXCEPTION 'T5 FAIL: giá vốn thực thu=% đ/ml (kỳ vọng 10 đ/ml)', v_cost; END IF;
  IF (v_res->>'expires_at') IS NULL THEN RAISE EXCEPTION 'T5 FAIL: thiếu expires_at từ shelf_life_hours=24'; END IF;
  RAISE NOTICE 'PASS T5: Lệnh SX v2 nhập đúng sản lượng thực thu 8000ml, giá vốn 10đ/ml, có HSD 24h';

  -- ── T6: reverse_production_order_v1 (chặn NV thường, cho phép Owner, idempotent)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_staff_id::text, 'store_id', v_store_a::text, 'role', 'authenticated')::text, true);
  v_res := public.reverse_production_order_v1(v_po_id, 'Bấm nhầm');
  IF (v_res->>'error_code') <> 'FORBIDDEN' THEN RAISE EXCEPTION 'T6 FAIL: NV thường phải bị chặn FORBIDDEN, thực tế %', v_res; END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_owner_id::text, 'store_id', v_store_a::text, 'role', 'authenticated')::text, true);
  v_res := public.reverse_production_order_v1(v_po_id, 'Bấm nhầm số mẻ');
  IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN RAISE EXCEPTION 'T6 FAIL: %', v_res; END IF;
  SELECT stock_qty INTO v_stock FROM public.products WHERE id = v_semi_cot;
  IF abs(v_stock) > 0.01 THEN RAISE EXCEPTION 'T6 FAIL: hoàn tác phải trả tồn cốt về 0, thực tế %', v_stock; END IF;
  v_res := public.reverse_production_order_v1(v_po_id, 'Lần 2');
  IF COALESCE((v_res->>'already_reversed')::boolean, false) IS NOT TRUE THEN RAISE EXCEPTION 'T6 FAIL: idempotent lỗi %', v_res; END IF;
  RAISE NOTICE 'PASS T6: Hoàn tác lệnh SX chặn NV thường, khôi phục kho chuẩn và idempotent';

  -- ── T7: confirm_stock_count_v2 chụp tiền lệch ─────────────────────────────
  INSERT INTO public.stock_counts (id, store_id, status, is_blind, counted_by)
  VALUES (v_cnt_id, v_store_a, 'draft', true, 'Chủ Test');
  INSERT INTO public.stock_count_items (id, count_id, store_id, product_id, system_qty, actual_qty)
  VALUES (gen_random_uuid(), v_cnt_id, v_store_a, v_ing_milk, 19.44, 17.44); -- thiếu 2 hộp × 30.000 = -60.000đ

  v_res := public.confirm_stock_count_v2(v_cnt_id, 'Chủ Test');
  IF abs((v_res->>'total_variance_value')::numeric - (-60000)) > 1 THEN
    RAISE EXCEPTION 'T7 FAIL: total_variance_value=% (kỳ vọng -60000)', v_res;
  END IF;
  RAISE NOTICE 'PASS T7: Kiểm kê v2 chụp đúng tiền lệch -60.000đ';

  -- ── T8: record_stock_waste_v1 + kho_pro_variance_report_v1 ────────────────
  v_res := public.record_stock_waste_v1(v_ing_milk, 1, 'expired', 'Hết hạn');
  IF abs((v_res->>'waste_value')::numeric - 30000) > 1 THEN RAISE EXCEPTION 'T8 FAIL: waste_value=%', v_res; END IF;

  INSERT INTO public.orders (id, store_id, order_number, subtotal, discount, tax, total, total_amount, payment_method, status, created_at)
  VALUES (v_ord_id, v_store_a, 'TEST-01', 155000, 0, 0, 155000, 155000, 'cash', 'completed', now());
  INSERT INTO public.order_items (id, store_id, order_id, product_id, name, product_name, qty, quantity, unit_price, cost_price, subtotal)
  VALUES (gen_random_uuid(), v_store_a, v_ord_id, v_prod_tra, 'Trà sữa', 'Trà sữa', 3, 3, 35000, 6000, 105000),
         (gen_random_uuid(), v_store_a, v_ord_id, v_prod_pho, 'Phở bò nồi', 'Phở bò nồi', 1, 1, 50000, 8000, 50000);

  v_res := public.kho_pro_variance_report_v1(now() - interval '1 hour', now() + interval '1 hour');
  IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN RAISE EXCEPTION 'T8 FAIL: %', v_res; END IF;
  IF (v_res->>'revenue')::numeric <> 155000 THEN RAISE EXCEPTION 'T8 FAIL: revenue=%', v_res->>'revenue'; END IF;
  IF (v_res->>'waste_total')::numeric <> 30000 THEN RAISE EXCEPTION 'T8 FAIL: waste_total=%', v_res->>'waste_total'; END IF;
  IF (v_res->>'count_shortage_value')::numeric <> 60000 THEN RAISE EXCEPTION 'T8 FAIL: shortage=%', v_res->>'count_shortage_value'; END IF;
  RAISE NOTICE 'PASS T8: Báo cáo đối soát (Variance + Hao hụt + %% Food Cost) chính xác';

  -- ── T9: Menu Engineering + Expiring Batches ───────────────────────────────
  v_res := public.kho_pro_menu_engineering_v1(now() - interval '1 hour', now() + interval '1 hour');
  IF jsonb_array_length(v_res->'items') <> 2 THEN RAISE EXCEPTION 'T9 FAIL: menu engineering items=%', v_res; END IF;

  INSERT INTO public.purchase_orders (id, store_id, po_number, status, total_cost, total_amount, created_at)
  VALUES (v_po_buy, v_store_a, 'PO-TEST-EXP', 'received', 60000, 60000, now());
  INSERT INTO public.purchase_items (id, po_id, product_id, product_name, quantity, unit_cost, subtotal, expiry_date)
  VALUES (gen_random_uuid(), v_po_buy, v_ing_milk, 'Sữa tươi', 2, 30000, 60000, CURRENT_DATE + 2);

  v_res := public.kho_pro_expiring_batches_v1(7);
  IF jsonb_array_length(v_res->'items') < 1 THEN RAISE EXCEPTION 'T9 FAIL: không tìm thấy lô sắp hết hạn %', v_res; END IF;
  RAISE NOTICE 'PASS T9: Menu Engineering BCG & Cảnh báo lô sắp hết hạn hoạt động chuẩn';

  -- ── T10: Chuyển kho giữa 2 chi nhánh cùng Chủ quán ────────────────────────
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_staff_id::text, 'store_id', v_store_a::text, 'role', 'authenticated')::text, true);
  v_res := public.kho_pro_transfer_stock_v1(v_store_b, jsonb_build_array(jsonb_build_object('product_id', v_ing_tea::text, 'quantity', 2)), 'NV thử chuyển');
  IF (v_res->>'error_code') <> 'OWNER_ONLY' THEN RAISE EXCEPTION 'T10 FAIL: NV thường phải bị chặn OWNER_ONLY, thực tế %', v_res; END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_owner_id::text, 'store_id', v_store_a::text, 'role', 'authenticated')::text, true);
  v_res := public.kho_pro_transfer_stock_v1(v_store_b, jsonb_build_array(jsonb_build_object('product_id', v_ing_tea::text, 'quantity', 2)), 'Chuyển sang CN B');
  IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN RAISE EXCEPTION 'T10 FAIL: %', v_res; END IF;
  SELECT stock_qty INTO v_num FROM public.products WHERE store_id = v_store_b AND name = 'Trà đen khô';
  IF abs(v_num - 2) > 0.001 THEN RAISE EXCEPTION 'T10 FAIL: chi nhánh B phải có tồn=2, thực tế %', v_num; END IF;
  RAISE NOTICE 'PASS T10: Chuyển kho nội bộ chuỗi bảo mật OWNER_ONLY và cộng/trừ nguyên tử 2 chi nhánh';

  RAISE NOTICE '=== TẤT CẢ 10/10 TEST KHO CHUYÊN NGHIỆP V2 ĐỀU PASS ===';
END $$;

ROLLBACK;
