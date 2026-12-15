-- =============================================================================
-- 20261213 — Nâng cấp toàn diện Module Kho Chuyên Nghiệp (F&B v2)
-- Gồm Đợt 1 + Đợt 2 + Đợt 3:
--   1. Mở rộng cột: par_stock, preferred_supplier_id, shelf_life_hours, sop_steps,
--      product_modifiers (recipe_multiplier, extra_ingredient_*),
--      stock_movements (unit_cost_snapshot, expiry_date), purchase_items.expiry_date,
--      production_orders (actual_output_qty, reversed_*, expires_at),
--      stock_counts (is_blind, total_variance_value, confirmed_by),
--      stock_count_items (unit_cost_snapshot, variance_value).
--   2. Bảng mới: stock_transfers & stock_transfer_items (chuyển kho chuỗi, RLS cô lập).
--   3. Hàm lõi: effective_product_cost_v1, deduct_recipe_lines_v1 (hỗ trợ serving_size &
--      sub_recipe_id đệ quy), deduct_order_item_recipe_v1 (hỗ trợ modifier Size/Extra + chụp
--      unit_cost_snapshot & cập nhật order_items.cost_price).
--   4. Vá phẫu thuật idempotent complete_pos_sale_v1 & settle_ban_session_v5 (giữ nguyên
--      100% logic cọc, ví, voucher, topping L7/L10/Q6).
--   5. Nâng cấp complete_production_order_v2 (thực thu + HSD) + v1 delegate,
--      reverse_production_order_v1 (hoàn tác SX append-only có lý do),
--      confirm_stock_count_v2 (chụp tiền lệch) + v1 delegate,
--      record_stock_waste_v1 (chụp unit_cost_snapshot).
--   6. RPC báo cáo & vận hành mới: kho_pro_variance_report_v1, kho_pro_menu_engineering_v1,
--      kho_pro_expiring_batches_v1, kho_pro_transfer_stock_v1.
-- Hoàn tác: 20261213_kho_chuyen_nghiep_nang_cap_v1_ROLLBACK.sql
-- =============================================================================
SET search_path = public, extensions, pg_catalog, pg_temp;

-- ── 1. MỞ RỘNG CỘT (ADDITIVE, AN TOÀN, ZERO-DOWNTIME) ────────────────────────
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS par_stock numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS preferred_supplier_id uuid,
  ADD COLUMN IF NOT EXISTS shelf_life_hours numeric;

ALTER TABLE public.recipes
  ADD COLUMN IF NOT EXISTS sop_steps jsonb NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS shelf_life_hours numeric;

ALTER TABLE public.product_modifiers
  ADD COLUMN IF NOT EXISTS recipe_multiplier numeric,
  ADD COLUMN IF NOT EXISTS extra_ingredient_id uuid,
  ADD COLUMN IF NOT EXISTS extra_ingredient_qty numeric,
  ADD COLUMN IF NOT EXISTS extra_ingredient_unit text;

ALTER TABLE public.stock_movements
  ADD COLUMN IF NOT EXISTS unit_cost_snapshot numeric,
  ADD COLUMN IF NOT EXISTS expiry_date date;

ALTER TABLE public.purchase_items
  ADD COLUMN IF NOT EXISTS expiry_date date;

ALTER TABLE public.production_orders
  ADD COLUMN IF NOT EXISTS actual_output_qty numeric,
  ADD COLUMN IF NOT EXISTS reversed_at timestamptz,
  ADD COLUMN IF NOT EXISTS reversed_by text,
  ADD COLUMN IF NOT EXISTS reverse_reason text,
  ADD COLUMN IF NOT EXISTS expires_at timestamptz;

ALTER TABLE public.stock_counts
  ADD COLUMN IF NOT EXISTS is_blind boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS total_variance_value numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS confirmed_by text;

ALTER TABLE public.stock_count_items
  ADD COLUMN IF NOT EXISTS unit_cost_snapshot numeric,
  ADD COLUMN IF NOT EXISTS variance_value numeric NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_stock_movements_store_reason_created
  ON public.stock_movements (store_id, reason, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_purchase_items_expiry
  ON public.purchase_items (expiry_date)
  WHERE expiry_date IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_production_orders_expires
  ON public.production_orders (store_id, expires_at)
  WHERE expires_at IS NOT NULL;

-- ── 2. BẢNG CHUYỂN KHO CHUỖI (MULTI-STORE TRANSFER) ──────────────────────────
CREATE TABLE IF NOT EXISTS public.stock_transfers (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  from_store_id   uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  to_store_id     uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  transfer_number text NOT NULL,
  status          text NOT NULL DEFAULT 'completed' CHECK (status IN ('completed', 'cancelled')),
  total_value     numeric NOT NULL DEFAULT 0,
  note            text,
  created_by      text,
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.stock_transfer_items (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  transfer_id     uuid NOT NULL REFERENCES public.stock_transfers(id) ON DELETE CASCADE,
  from_product_id uuid NOT NULL REFERENCES public.products(id),
  to_product_id   uuid REFERENCES public.products(id),
  product_name    text NOT NULL,
  quantity        numeric NOT NULL,
  unit            text NOT NULL,
  unit_cost       numeric NOT NULL DEFAULT 0,
  subtotal        numeric NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_stock_transfers_from ON public.stock_transfers (from_store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_transfers_to   ON public.stock_transfers (to_store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_transfer_items_tid ON public.stock_transfer_items (transfer_id);

ALTER TABLE public.stock_transfers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_transfer_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS stock_transfers_isolation_v1 ON public.stock_transfers;
CREATE POLICY stock_transfers_isolation_v1 ON public.stock_transfers TO anon, authenticated
  USING (
    from_store_id = (SELECT public.current_store_id())
    OR to_store_id = (SELECT public.current_store_id())
  )
  WITH CHECK (from_store_id = (SELECT public.current_store_id()));

DROP POLICY IF EXISTS stock_transfer_items_isolation_v1 ON public.stock_transfer_items;
CREATE POLICY stock_transfer_items_isolation_v1 ON public.stock_transfer_items TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stock_transfers t
      WHERE t.id = transfer_id
        AND (t.from_store_id = (SELECT public.current_store_id())
             OR t.to_store_id = (SELECT public.current_store_id()))
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.stock_transfers t
      WHERE t.id = transfer_id
        AND t.from_store_id = (SELECT public.current_store_id())
    )
  );

GRANT SELECT, INSERT, UPDATE ON public.stock_transfers, public.stock_transfer_items TO anon, authenticated, service_role;

-- ── 3. HÀM TÍNH GIÁ VỐN HIỆU LỰC (THEO PHƯƠNG PHÁP WAC HOẶC LATEST) ──────────
CREATE OR REPLACE FUNCTION public.effective_product_cost_v1(
  p_store_id uuid,
  p_cost_price numeric,
  p_cost_price_latest numeric
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_method text;
BEGIN
  SELECT lower(trim(COALESCE(value, '')))
    INTO v_method
    FROM public.app_settings
   WHERE store_id = p_store_id AND key = 'kho_cost_method'
   LIMIT 1;

  IF v_method = 'wac' THEN
    RETURN CASE
      WHEN COALESCE(p_cost_price, 0) > 0 THEN p_cost_price
      ELSE COALESCE(p_cost_price_latest, 0)
    END;
  END IF;

  -- Mặc định giữ tương thích ngược ('latest' ưu tiên giá nhập gần nhất)
  RETURN CASE
    WHEN COALESCE(p_cost_price_latest, 0) > 0 THEN p_cost_price_latest
    ELSE COALESCE(p_cost_price, 0)
  END;
END;
$$;

REVOKE ALL ON FUNCTION public.effective_product_cost_v1(uuid, numeric, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.effective_product_cost_v1(uuid, numeric, numeric) TO anon, authenticated, service_role;

-- ── 4. HÀM TRỪ NGUYÊN LIỆU CÔNG THỨC (HỖ TRỢ SERVING_SIZE + SUB_RECIPE) ──────
CREATE OR REPLACE FUNCTION public.deduct_recipe_lines_v1(
  p_store_id uuid,
  p_recipe_id uuid,
  p_servings numeric,
  p_reason text,
  p_ref_id uuid,
  p_note text,
  p_depth integer DEFAULT 0
)
RETURNS numeric
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_recipe record;
  v_ing record;
  v_prod record;
  v_sub record;
  v_serving_div numeric;
  v_actual numeric;
  v_need numeric;
  v_unit_cost numeric;
  v_total_cost numeric := 0;
  v_sub_batches numeric;
BEGIN
  IF p_depth > 3 OR COALESCE(p_servings, 0) <= 0 THEN
    RETURN 0;
  END IF;

  SELECT * INTO v_recipe
    FROM public.recipes
   WHERE id = p_recipe_id AND store_id = p_store_id AND is_deleted = false;
  IF NOT FOUND THEN
    RETURN 0;
  END IF;

  -- Nếu gọi cho món bán (p_depth = 0 và không phải 'production'): chia theo serving_size nếu công thức khai báo theo lô > 1
  -- Với lệnh sản xuất hoặc gọi đệ quy công thức con (p_depth > 0): p_servings đã là số mẻ thực tế
  v_serving_div := CASE
    WHEN p_reason = 'production' OR p_depth > 0 THEN 1.0
    ELSE GREATEST(COALESCE(v_recipe.serving_size, 1), 1.0)
  END;

  FOR v_ing IN
    SELECT ri.*
      FROM public.recipe_ingredients ri
     WHERE ri.recipe_id = p_recipe_id
     ORDER BY ri.sort_order, ri.id
  LOOP
    IF v_ing.ingredient_id IS NOT NULL THEN
      SELECT * INTO v_prod
        FROM public.products
       WHERE id::text = v_ing.ingredient_id::text AND store_id = p_store_id
         FOR UPDATE;
      IF NOT FOUND THEN
        CONTINUE;
      END IF;

      v_actual := (
        v_ing.quantity
        / CASE WHEN v_ing.yield_factor IS NULL OR v_ing.yield_factor <= 0 THEN 1.0 ELSE v_ing.yield_factor END
      ) * (p_servings / v_serving_div);

      v_need := public.convert_recipe_ingredient_qty_v1(
        v_actual, v_ing.unit, v_prod.unit,
        COALESCE(v_prod.conversion_rate, 0), COALESCE(v_prod.conversion_unit, '')
      );
      IF v_need <= 0 THEN
        CONTINUE;
      END IF;

      v_unit_cost := public.effective_product_cost_v1(p_store_id, v_prod.cost_price, v_prod.cost_price_latest);
      v_total_cost := v_total_cost + (v_need * v_unit_cost);

      INSERT INTO public.stock_movements (
        id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at
      ) VALUES (
        gen_random_uuid(), p_store_id, v_prod.id, -round(v_need, 4), p_reason, p_ref_id,
        p_note, round(v_unit_cost, 4), now()
      );

      UPDATE public.products
         SET stock_qty = COALESCE(stock_qty, 0) - v_need,
             updated_at = extract(epoch from now()) * 1000
       WHERE id = v_prod.id AND store_id = p_store_id;

    ELSIF v_ing.sub_recipe_id IS NOT NULL THEN
      SELECT * INTO v_sub
        FROM public.recipes
       WHERE id::text = v_ing.sub_recipe_id::text AND store_id = p_store_id AND is_deleted = false;
      IF FOUND THEN
        v_actual := (
          v_ing.quantity
          / CASE WHEN v_ing.yield_factor IS NULL OR v_ing.yield_factor <= 0 THEN 1.0 ELSE v_ing.yield_factor END
        ) * (p_servings / v_serving_div);
        v_sub_batches := public.convert_recipe_ingredient_qty_v1(
          v_actual, v_ing.unit, COALESCE(v_sub.serving_unit, v_ing.unit), 0, ''
        ) / GREATEST(COALESCE(v_sub.serving_size, 1), 1.0);
        v_total_cost := v_total_cost + public.deduct_recipe_lines_v1(
          p_store_id, v_sub.id, v_sub_batches,
          CASE WHEN p_reason = 'production' THEN 'production' ELSE 'recipe_usage' END,
          p_ref_id, p_note || ' [' || v_sub.name || ']', p_depth + 1
        );
      END IF;
    END IF;
  END LOOP;

  RETURN round(v_total_cost, 4);
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_recipe_lines_v1(uuid, uuid, numeric, text, uuid, text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_recipe_lines_v1(uuid, uuid, numeric, text, uuid, text, integer) TO anon, authenticated, service_role;

-- ── 5. HÀM TRỪ KHO 1 DÒNG BÁN (CÔNG THỨC + MODIFIER SIZE/EXTRA + CHỤP GIÁ VỐN)
CREATE OR REPLACE FUNCTION public.deduct_order_item_recipe_v1(
  p_store_id uuid,
  p_product_id uuid,
  p_qty numeric,
  p_ref_id uuid,
  p_recipe_note text,
  p_sale_note text,
  p_modifiers_json jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_recipe_id uuid;
  v_has_recipe boolean := false;
  v_mult numeric := 1.0;
  v_total_cost numeric := 0;
  v_prod record;
  v_unit_cost numeric := 0;
  v_mod jsonb;
  v_pm record;
  v_extra_prod record;
  v_extra_need numeric;
  v_extra_cost numeric;
BEGIN
  IF COALESCE(p_qty, 0) <= 0 OR p_product_id IS NULL THEN
    RETURN jsonb_build_object('has_recipe', false, 'unit_cost', 0, 'total_cost', 0);
  END IF;

  -- Đọc hệ số recipe_multiplier từ các modifier đã chọn (VD: Size L = ×1.35)
  IF p_modifiers_json IS NOT NULL AND jsonb_typeof(p_modifiers_json) = 'array' THEN
    FOR v_mod IN SELECT * FROM jsonb_array_elements(p_modifiers_json) LOOP
      IF (v_mod->>'id') IS NOT NULL THEN
        SELECT id, recipe_multiplier, extra_ingredient_id, extra_ingredient_qty, extra_ingredient_unit, name
          INTO v_pm
          FROM public.product_modifiers
         WHERE store_id = p_store_id
           AND id::text = (v_mod->>'id')
           AND is_active = true
         LIMIT 1;
        IF FOUND THEN
          IF COALESCE(v_pm.recipe_multiplier, 0) > 0 THEN
            v_mult := v_mult * v_pm.recipe_multiplier;
          END IF;

          -- Nguyên liệu cộng thêm của modifier (VD: Thêm 1 shot = +18g cà phê)
          IF v_pm.extra_ingredient_id IS NOT NULL AND COALESCE(v_pm.extra_ingredient_qty, 0) > 0 THEN
            SELECT * INTO v_extra_prod
              FROM public.products
             WHERE id = v_pm.extra_ingredient_id AND store_id = p_store_id
               FOR UPDATE;
            IF FOUND THEN
              v_extra_need := public.convert_recipe_ingredient_qty_v1(
                v_pm.extra_ingredient_qty * p_qty,
                COALESCE(NULLIF(trim(v_pm.extra_ingredient_unit), ''), v_extra_prod.unit),
                v_extra_prod.unit,
                COALESCE(v_extra_prod.conversion_rate, 0),
                COALESCE(v_extra_prod.conversion_unit, '')
              );
              IF v_extra_need > 0 THEN
                v_extra_cost := public.effective_product_cost_v1(
                  p_store_id, v_extra_prod.cost_price, v_extra_prod.cost_price_latest
                );
                v_total_cost := v_total_cost + (v_extra_need * v_extra_cost);

                INSERT INTO public.stock_movements (
                  id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at
                ) VALUES (
                  gen_random_uuid(), p_store_id, v_extra_prod.id, -round(v_extra_need, 4),
                  'recipe_usage', p_ref_id, p_recipe_note || ' (+ ' || v_pm.name || ')',
                  round(v_extra_cost, 4), now()
                );

                UPDATE public.products
                   SET stock_qty = COALESCE(stock_qty, 0) - v_extra_need,
                       updated_at = extract(epoch from now()) * 1000
                 WHERE id = v_extra_prod.id AND store_id = p_store_id;
              END IF;
            END IF;
          END IF;
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- Tìm công thức gắn với sản phẩm bán
  SELECT r.id INTO v_recipe_id
    FROM public.recipes r
   WHERE r.pos_product_id::text = p_product_id::text
     AND r.store_id = p_store_id
     AND r.is_deleted = false
     AND EXISTS (SELECT 1 FROM public.recipe_ingredients ri WHERE ri.recipe_id = r.id)
   ORDER BY r.updated_at DESC NULLS LAST, r.created_at DESC
   LIMIT 1;

  IF v_recipe_id IS NOT NULL THEN
    v_has_recipe := true;
    v_total_cost := v_total_cost + public.deduct_recipe_lines_v1(
      p_store_id, v_recipe_id, p_qty * v_mult, 'recipe_usage', p_ref_id,
      CASE WHEN v_mult <> 1.0 THEN p_recipe_note || ' (×' || round(v_mult, 2)::text || ')' ELSE p_recipe_note END,
      0
    );
  ELSE
    SELECT * INTO v_prod
      FROM public.products
     WHERE id = p_product_id AND store_id = p_store_id
       FOR UPDATE;
    IF FOUND THEN
      v_unit_cost := public.effective_product_cost_v1(p_store_id, v_prod.cost_price, v_prod.cost_price_latest);
      v_total_cost := v_total_cost + (p_qty * v_unit_cost);

      INSERT INTO public.stock_movements (
        id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at
      ) VALUES (
        gen_random_uuid(), p_store_id, v_prod.id, -round(p_qty, 4), 'sale', p_ref_id,
        p_sale_note, round(v_unit_cost, 4), now()
      );

      UPDATE public.products
         SET stock_qty = COALESCE(stock_qty, 0) - p_qty,
             updated_at = extract(epoch from now()) * 1000
       WHERE id = v_prod.id AND store_id = p_store_id;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'has_recipe', v_has_recipe,
    'unit_cost',  round(v_total_cost / NULLIF(p_qty, 0), 2),
    'total_cost', round(v_total_cost, 2)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_item_recipe_v1(uuid, uuid, numeric, uuid, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_order_item_recipe_v1(uuid, uuid, numeric, uuid, text, text, jsonb) TO anon, authenticated, service_role;

-- ── 6. VÁ PHẪU THUẬT complete_pos_sale_v1 & settle_ban_session_v5 (IDEMPOTENT)
DO $patch_pos$
DECLARE
  v_fn constant regprocedure :=
    'public.complete_pos_sale_v1(uuid,text,jsonb,text,uuid,numeric,numeric,text,text,text,text,numeric,uuid[])'::regprocedure;
  v_def text := pg_get_functiondef(v_fn);
  v_old text := $old$    v_has_recipe := false;
    IF EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = 'recipes'
    ) AND EXISTS (
      SELECT 1 FROM information_schema.tables
      WHERE table_schema = 'public' AND table_name = 'recipe_ingredients'
    ) THEN
      EXECUTE '
        SELECT EXISTS (
          SELECT 1 FROM public.recipes r
          JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
          WHERE r.pos_product_id::text = $1::text AND r.is_deleted = false
        )
      ' INTO v_has_recipe USING v_prod.id;
    END IF;

    IF v_has_recipe THEN
      FOR v_rec_ing IN EXECUTE '
        SELECT ri.ingredient_id, ri.quantity, ri.yield_factor, ri.unit AS recipe_unit,
               p.unit AS prod_unit, COALESCE(p.conversion_rate, 0) AS conversion_rate,
               COALESCE(p.conversion_unit, '''') AS conversion_unit, p.name AS prod_name
        FROM public.recipes r
        JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
        LEFT JOIN public.products p ON p.id::text = ri.ingredient_id::text AND p.store_id = $2
        WHERE r.pos_product_id::text = $1::text
          AND r.is_deleted = false
          AND ri.ingredient_id IS NOT NULL
      ' USING v_prod.id, p_store_id
      LOOP
        -- Quy đổi số lượng nguyên liệu chuẩn F&B theo đơn vị kho và hệ số hao hụt
        v_actual_ing_qty := public.convert_recipe_ingredient_qty_v1(
          (v_rec_ing.quantity / CASE WHEN v_rec_ing.yield_factor IS NULL OR v_rec_ing.yield_factor <= 0 THEN 1.0 ELSE v_rec_ing.yield_factor END) * v_qty,
          v_rec_ing.recipe_unit,
          v_rec_ing.prod_unit,
          v_rec_ing.conversion_rate,
          v_rec_ing.conversion_unit
        );

        INSERT INTO public.stock_movements (
          id, store_id, product_id, delta, reason, reference_id, note, created_at
        ) VALUES (
          gen_random_uuid(), p_store_id, v_rec_ing.ingredient_id::uuid,
          -v_actual_ing_qty, 'recipe_usage', v_order_id,
          'POS công thức #' || v_order_number || ': ' || v_prod.name, now()
        );

        UPDATE public.products
        SET stock_qty = COALESCE(stock_qty, 0) - v_actual_ing_qty,
            updated_at = extract(epoch from now()) * 1000
        WHERE id = v_rec_ing.ingredient_id::uuid AND store_id = p_store_id;
      END LOOP;
    ELSE
      INSERT INTO public.stock_movements (
        id, store_id, product_id, delta, reason, reference_id, note, created_at
      ) VALUES (
        gen_random_uuid(), p_store_id, v_prod.id, -v_qty, 'sale', v_order_id,
        'POS bán hàng #' || v_order_number, now()
      );
      UPDATE public.products
      SET stock_qty = COALESCE(stock_qty, 0) - v_qty,
          updated_at = extract(epoch from now()) * 1000
      WHERE id = v_prod.id AND store_id = p_store_id;
    END IF;$old$;
  v_new text := $new$    DECLARE
      v_deduct_res jsonb;
    BEGIN
      v_deduct_res := public.deduct_order_item_recipe_v1(
        p_store_id,
        v_prod.id,
        v_qty,
        v_order_id,
        'POS công thức #' || v_order_number || ': ' || v_prod.name,
        'POS bán hàng #' || v_order_number,
        CASE WHEN jsonb_typeof(v_line->'modifiers') = 'array' THEN v_line->'modifiers' ELSE '[]'::jsonb END
      );
      IF COALESCE((v_deduct_res->>'unit_cost')::numeric, 0) > 0 THEN
        UPDATE public.order_items
           SET cost_price = (v_deduct_res->>'unit_cost')::numeric
         WHERE id = v_order_item_id;
      END IF;
    END;$new$;
BEGIN
  IF position('deduct_order_item_recipe_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'KHO_PRO_PATCH: complete_pos_sale_v1 đã được vá trước đó — bỏ qua';
    RETURN;
  END IF;
  IF position(v_old IN v_def) = 0 THEN
    RAISE EXCEPTION 'KHO_PRO_PATCH: không khớp đoạn trừ kho của complete_pos_sale_v1 — dừng an toàn';
  END IF;
  v_def := replace(v_def, v_old, v_new);
  EXECUTE v_def;
  RAISE NOTICE 'KHO_PRO_PATCH: đã vá complete_pos_sale_v1 (chụp giá vốn công thức + modifier + unit_cost_snapshot)';
END;
$patch_pos$;

DO $patch_ban$
DECLARE
  v_fn constant regprocedure :=
    'public.settle_ban_session_v5(uuid,uuid,text,text,uuid,integer,numeric,text,numeric)'::regprocedure;
  v_def text := pg_get_functiondef(v_fn);
  v_old_main text := $oldm$      v_has_recipe := false;
      IF EXISTS (
        SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'recipes'
      ) AND EXISTS (
        SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'recipe_ingredients'
      ) THEN
        EXECUTE '
          SELECT EXISTS (
            SELECT 1 FROM public.recipes r
            JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
            WHERE r.pos_product_id::text = $1::text AND r.is_deleted = false
          )
        ' INTO v_has_recipe USING v_item.product_id;
      END IF;

      IF v_has_recipe THEN
        FOR v_rec_ing IN EXECUTE '
          SELECT ri.ingredient_id, ri.quantity, ri.yield_factor, ri.unit AS recipe_unit,
                 p.unit AS prod_unit, COALESCE(p.conversion_rate, 0) AS conversion_rate,
                 COALESCE(p.conversion_unit, '''') AS conversion_unit, p.name AS prod_name
          FROM public.recipes r
          JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
          LEFT JOIN public.products p ON p.id::text = ri.ingredient_id::text AND p.store_id = $2
          WHERE r.pos_product_id::text = $1::text AND r.is_deleted = false AND ri.ingredient_id IS NOT NULL
        ' USING v_item.product_id, p_store_id
        LOOP
          -- Quy đổi định lượng nguyên liệu F&B đa đơn vị
          v_actual_ing_qty := public.convert_recipe_ingredient_qty_v1(
            (v_rec_ing.quantity / CASE WHEN v_rec_ing.yield_factor IS NULL OR v_rec_ing.yield_factor <= 0 THEN 1.0 ELSE v_rec_ing.yield_factor END) * v_item.quantity,
            v_rec_ing.recipe_unit,
            v_rec_ing.prod_unit,
            v_rec_ing.conversion_rate,
            v_rec_ing.conversion_unit
          );

          INSERT INTO public.stock_movements (
            id, store_id, product_id, delta, reason, reference_id, note, created_at
          ) VALUES (
            gen_random_uuid(), p_store_id, v_rec_ing.ingredient_id::uuid, -v_actual_ing_qty,
            'recipe_usage', v_settlement_id, 'Xuất kho công thức bàn ' || COALESCE(v_table.label, v_table.name, 'bàn') || ': ' || v_item.product_name, now()
          );

          UPDATE public.products
          SET stock_qty = COALESCE(stock_qty, 0) - v_actual_ing_qty,
              updated_at = extract(epoch from now()) * 1000
          WHERE id = v_rec_ing.ingredient_id::uuid AND store_id = p_store_id;
        END LOOP;
      ELSE
        INSERT INTO public.stock_movements (
          id, store_id, product_id, delta, reason, reference_id, note, created_at
        ) VALUES (
          gen_random_uuid(), p_store_id, v_item.product_id, -v_item.quantity,
          'sale', v_settlement_id, 'Bán hàng bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'), now()
        );

        UPDATE public.products
        SET stock_qty = COALESCE(stock_qty, 0) - v_item.quantity,
            updated_at = extract(epoch from now()) * 1000
        WHERE id = v_item.product_id AND store_id = p_store_id;
      END IF;$oldm$;
  v_new_main text := $newm$      DECLARE
        v_deduct_res jsonb;
      BEGIN
        v_deduct_res := public.deduct_order_item_recipe_v1(
          p_store_id,
          v_item.product_id,
          v_item.quantity,
          v_settlement_id,
          'Xuất kho công thức bàn ' || COALESCE(v_table.label, v_table.name, 'bàn') || ': ' || v_item.product_name,
          'Bán hàng bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'),
          v_item.modifiers_json
        );
        IF COALESCE((v_deduct_res->>'unit_cost')::numeric, 0) > 0 THEN
          UPDATE public.order_items
             SET cost_price = (v_deduct_res->>'unit_cost')::numeric
           WHERE id = v_item.id;
        END IF;
      END;$newm$;
  v_old_top text := $oldt$          IF (v_mod->>'id') IS NOT NULL AND EXISTS (SELECT 1 FROM public.products WHERE store_id = p_store_id AND id::text = (v_mod->>'id')) THEN
            v_has_recipe := false;
            IF EXISTS (
              SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'recipes'
            ) AND EXISTS (
              SELECT 1 FROM information_schema.tables WHERE table_schema = 'public' AND table_name = 'recipe_ingredients'
            ) THEN
              EXECUTE '
                SELECT EXISTS (
                  SELECT 1 FROM public.recipes r
                  JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
                  WHERE r.pos_product_id::text = $1::text AND r.is_deleted = false
                )
              ' INTO v_has_recipe USING (v_mod->>'id')::uuid;
            END IF;

            IF v_has_recipe THEN
              FOR v_rec_ing IN EXECUTE '
                SELECT ri.ingredient_id, ri.quantity, ri.yield_factor, ri.unit AS recipe_unit,
                       p.unit AS prod_unit, COALESCE(p.conversion_rate, 0) AS conversion_rate,
                       COALESCE(p.conversion_unit, '''') AS conversion_unit, p.name AS prod_name
                FROM public.recipes r
                JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
                LEFT JOIN public.products p ON p.id::text = ri.ingredient_id::text AND p.store_id = $2
                WHERE r.pos_product_id::text = $1::text AND r.is_deleted = false AND ri.ingredient_id IS NOT NULL
              ' USING (v_mod->>'id')::uuid, p_store_id
              LOOP
                v_actual_ing_qty := public.convert_recipe_ingredient_qty_v1(
                  (v_rec_ing.quantity / CASE WHEN v_rec_ing.yield_factor IS NULL OR v_rec_ing.yield_factor <= 0 THEN 1.0 ELSE v_rec_ing.yield_factor END) * (COALESCE((jsonb_path_query_first(v_mod, '$.qty.double()', '{}', true))::numeric, COALESCE((jsonb_path_query_first(v_mod, '$.quantity.double()', '{}', true))::numeric, 1) * v_item.quantity)),
                  v_rec_ing.recipe_unit,
                  v_rec_ing.prod_unit,
                  v_rec_ing.conversion_rate,
                  v_rec_ing.conversion_unit
                );

                INSERT INTO public.stock_movements (
                  id, store_id, product_id, delta, reason, reference_id, note, created_at
                ) VALUES (
                  gen_random_uuid(), p_store_id, v_rec_ing.ingredient_id::uuid, -v_actual_ing_qty,
                  'recipe_usage', v_settlement_id, 'Xuất kho topping công thức bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'), now()
                );

                UPDATE public.products
                SET stock_qty = COALESCE(stock_qty, 0) - v_actual_ing_qty,
                    updated_at = extract(epoch from now()) * 1000
                WHERE id = v_rec_ing.ingredient_id::uuid AND store_id = p_store_id;
              END LOOP;
            ELSE
              INSERT INTO public.stock_movements (
                id, store_id, product_id, delta, reason, reference_id, note, created_at
              ) VALUES (
                gen_random_uuid(), p_store_id, (v_mod->>'id')::uuid,
                -(COALESCE((jsonb_path_query_first(v_mod, '$.qty.double()', '{}', true))::numeric, COALESCE((jsonb_path_query_first(v_mod, '$.quantity.double()', '{}', true))::numeric, 1) * v_item.quantity)),
                'sale', v_settlement_id, 'Bán topping bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'), now()
              );

              UPDATE public.products
              SET stock_qty = COALESCE(stock_qty, 0) - (COALESCE((jsonb_path_query_first(v_mod, '$.qty.double()', '{}', true))::numeric, COALESCE((jsonb_path_query_first(v_mod, '$.quantity.double()', '{}', true))::numeric, 1) * v_item.quantity)),
                  updated_at = extract(epoch from now()) * 1000
              WHERE id = (v_mod->>'id')::uuid AND store_id = p_store_id;
            END IF;
          END IF;$oldt$;
  v_new_top text := $newt$          IF (v_mod->>'id') IS NOT NULL AND EXISTS (SELECT 1 FROM public.products WHERE store_id = p_store_id AND id::text = (v_mod->>'id')) THEN
            DECLARE
              v_top_qty numeric := COALESCE(
                (jsonb_path_query_first(v_mod, '$.qty.double()', '{}', true))::numeric,
                COALESCE((jsonb_path_query_first(v_mod, '$.quantity.double()', '{}', true))::numeric, 1) * v_item.quantity
              );
              v_top_res jsonb;
            BEGIN
              v_top_res := public.deduct_order_item_recipe_v1(
                p_store_id,
                (v_mod->>'id')::uuid,
                v_top_qty,
                v_settlement_id,
                'Xuất kho topping công thức bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'),
                'Bán topping bàn ' || COALESCE(v_table.label, v_table.name, 'bàn'),
                '[]'::jsonb
              );
              IF COALESCE((v_top_res->>'total_cost')::numeric, 0) > 0 AND v_item.quantity > 0 THEN
                UPDATE public.order_items
                   SET cost_price = COALESCE(cost_price, 0) + round((v_top_res->>'total_cost')::numeric / v_item.quantity, 2)
                 WHERE id = v_item.id;
              END IF;
            END;
          END IF;$newt$;
BEGIN
  IF position('deduct_order_item_recipe_v1' IN v_def) > 0 THEN
    RAISE NOTICE 'KHO_PRO_PATCH: settle_ban_session_v5 đã được vá trước đó — bỏ qua';
    RETURN;
  END IF;
  IF position(v_old_main IN v_def) = 0 THEN
    RAISE EXCEPTION 'KHO_PRO_PATCH: không khớp đoạn trừ kho món chính của settle_ban_session_v5 — dừng an toàn';
  END IF;
  IF position(v_old_top IN v_def) = 0 THEN
    RAISE EXCEPTION 'KHO_PRO_PATCH: không khớp đoạn trừ kho topping của settle_ban_session_v5 — dừng an toàn';
  END IF;
  v_def := replace(v_def, v_old_main, v_new_main);
  v_def := replace(v_def, v_old_top, v_new_top);
  EXECUTE v_def;
  RAISE NOTICE 'KHO_PRO_PATCH: đã vá settle_ban_session_v5 (chụp giá vốn công thức + modifier Size/Extra + topping L7/L10/Q6 giữ nguyên)';
END;
$patch_ban$;

-- ── 7. NÂNG CẤP LỆNH SẢN XUẤT (SẢN LƯỢNG THỰC THU + HSD + HOÀN TÁC) ──────────
CREATE OR REPLACE FUNCTION public.complete_production_order_v2(
  p_order_id uuid,
  p_actual_output_qty numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_order record; v_recipe record; v_ing record; v_prod record; v_out record;
  v_actual numeric; v_need numeric; v_unit_cost numeric; v_total_cost numeric := 0;
  v_out_qty numeric := 0; v_out_unit text := NULL; v_out_name text := NULL;
  v_old_stock numeric; v_old_cost numeric; v_new_cost numeric;
  v_batches numeric; v_deducted int := 0;
  v_target_recipe_output numeric;
  v_shelf_hours numeric;
  v_expires_at timestamptz := NULL;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED', 'message', 'Chưa xác thực quán');
  END IF;

  SELECT * INTO v_order FROM public.production_orders WHERE id = p_order_id AND store_id = v_store FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'NOT_FOUND', 'message', 'Không tìm thấy lệnh sản xuất');
  END IF;
  IF v_order.status = 'done' THEN
    RETURN jsonb_build_object('success', true, 'already_completed', true);
  END IF;
  IF v_order.status NOT IN ('pending', 'in_progress') THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'BAD_STATUS', 'message', 'Lệnh đã hủy hoặc không còn hợp lệ');
  END IF;
  IF COALESCE(v_order.quantity, 0) <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'BAD_QTY', 'message', 'Số lượng sản xuất phải lớn hơn 0');
  END IF;
  IF p_actual_output_qty IS NOT NULL AND p_actual_output_qty <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'BAD_ACTUAL_QTY', 'message', 'Sản lượng thực thu phải lớn hơn 0');
  END IF;

  SELECT * INTO v_recipe FROM public.recipes WHERE id::text = v_order.recipe_id::text AND store_id = v_store;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'RECIPE_NOT_FOUND', 'message', 'Công thức của lệnh này không còn tồn tại');
  END IF;
  v_batches := v_order.quantity;

  -- 1. Trừ nguyên liệu trực tiếp & ghi production_logs
  FOR v_ing IN
    SELECT ri.* FROM public.recipe_ingredients ri
    WHERE ri.recipe_id::text = v_recipe.id::text
    ORDER BY ri.sort_order, ri.id
  LOOP
    IF v_ing.ingredient_id IS NOT NULL THEN
      SELECT * INTO v_prod FROM public.products WHERE id::text = v_ing.ingredient_id::text AND store_id = v_store FOR UPDATE;
      IF NOT FOUND THEN CONTINUE; END IF;

      v_actual := (v_ing.quantity / CASE WHEN v_ing.yield_factor IS NULL OR v_ing.yield_factor <= 0 THEN 1.0 ELSE v_ing.yield_factor END) * v_batches;
      v_need := public.convert_recipe_ingredient_qty_v1(v_actual, v_ing.unit, v_prod.unit,
                  COALESCE(v_prod.conversion_rate, 0), COALESCE(v_prod.conversion_unit, ''));

      v_unit_cost := public.effective_product_cost_v1(v_store, v_prod.cost_price, v_prod.cost_price_latest);

      UPDATE public.products SET stock_qty = COALESCE(stock_qty, 0) - v_need,
             updated_at = extract(epoch from now()) * 1000 WHERE id = v_prod.id;
      INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at)
      VALUES (gen_random_uuid(), v_store, v_prod.id, -round(v_need, 4), 'production', p_order_id,
              'Lệnh SX: ' || v_order.recipe_name || ' × ' || v_batches::text, round(v_unit_cost, 4), now());

      v_total_cost := v_total_cost + (v_unit_cost * v_need);

      INSERT INTO public.production_logs (id, production_order_id, store_id, ingredient_id, ingredient_name,
                                          qty_used, unit, cost_at_time, total_cost, created_at)
      VALUES (gen_random_uuid(), p_order_id::text, v_store, v_prod.id::text, v_prod.name,
              v_actual, v_ing.unit,
              v_unit_cost * public.convert_recipe_ingredient_qty_v1(1, v_ing.unit, v_prod.unit,
                COALESCE(v_prod.conversion_rate, 0), COALESCE(v_prod.conversion_unit, '')),
              v_unit_cost * v_need, now());
      v_deducted := v_deducted + 1;
    ELSIF v_ing.sub_recipe_id IS NOT NULL THEN
      DECLARE
        v_sub_rec record;
        v_sub_batches numeric;
      BEGIN
        SELECT * INTO v_sub_rec
          FROM public.recipes
         WHERE id::text = v_ing.sub_recipe_id::text AND store_id = v_store AND is_deleted = false;
        IF FOUND THEN
          v_actual := (v_ing.quantity / CASE WHEN v_ing.yield_factor IS NULL OR v_ing.yield_factor <= 0 THEN 1.0 ELSE v_ing.yield_factor END) * v_batches;
          v_sub_batches := public.convert_recipe_ingredient_qty_v1(
            v_actual, v_ing.unit, COALESCE(v_sub_rec.serving_unit, v_ing.unit), 0, ''
          ) / GREATEST(COALESCE(v_sub_rec.serving_size, 1), 1.0);
          v_total_cost := v_total_cost + public.deduct_recipe_lines_v1(
            v_store, v_sub_rec.id, v_sub_batches, 'production', p_order_id,
            'Lệnh SX (công thức con): ' || v_order.recipe_name || ' [' || v_sub_rec.name || ']', 1
          );
          v_deducted := v_deducted + 1;
        END IF;
      END;
    END IF;
  END LOOP;

  -- 2. Cộng thành phẩm / bán thành phẩm vào kho (dùng sản lượng thực thu nếu có)
  v_shelf_hours := COALESCE(v_recipe.shelf_life_hours, 0);
  IF v_recipe.pos_product_id IS NOT NULL THEN
    SELECT * INTO v_out FROM public.products
     WHERE id::text = v_recipe.pos_product_id::text AND store_id = v_store FOR UPDATE;
    IF FOUND AND COALESCE(v_out.product_type, '') IN ('semi_finished', 'ingredient') THEN
      IF v_shelf_hours <= 0 THEN
        v_shelf_hours := COALESCE(v_out.shelf_life_hours, 0);
      END IF;
      IF v_shelf_hours > 0 THEN
        v_expires_at := now() + make_interval(secs => v_shelf_hours * 3600.0);
      END IF;

      v_target_recipe_output := COALESCE(p_actual_output_qty, COALESCE(v_recipe.serving_size, 1) * v_batches);
      v_out_qty := public.convert_recipe_ingredient_qty_v1(
                     v_target_recipe_output, COALESCE(v_recipe.serving_unit, ''), v_out.unit,
                     COALESCE(v_out.conversion_rate, 0), COALESCE(v_out.conversion_unit, ''));
      IF v_out_qty > 0 THEN
        v_old_stock := COALESCE(v_out.stock_qty, 0);
        v_old_cost  := public.effective_product_cost_v1(v_store, v_out.cost_price, v_out.cost_price_latest);
        IF v_total_cost > 0 THEN
          v_new_cost := CASE WHEN v_old_stock > 0 AND v_old_cost > 0
                             THEN (v_old_stock * v_old_cost + v_total_cost) / (v_old_stock + v_out_qty)
                             ELSE v_total_cost / v_out_qty END;
          UPDATE public.products
             SET cost_price = round(v_new_cost, 4),
                 cost_price_latest = round(v_total_cost / v_out_qty, 4)
           WHERE id = v_out.id;
        END IF;
        UPDATE public.products
           SET stock_qty = COALESCE(stock_qty, 0) + v_out_qty,
               updated_at = extract(epoch from now()) * 1000
         WHERE id = v_out.id;
        INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, expiry_date, created_at)
        VALUES (gen_random_uuid(), v_store, v_out.id, round(v_out_qty, 4), 'production_output', p_order_id,
                'Lệnh SX: ' || v_order.recipe_name || ' × ' || v_batches::text
                  || CASE WHEN p_actual_output_qty IS NOT NULL THEN ' (thực thu ' || round(v_out_qty, 2)::text || ' ' || v_out.unit || ')' ELSE ' → nhập thành phẩm' END,
                CASE WHEN v_out_qty > 0 THEN round(v_total_cost / v_out_qty, 4) ELSE 0 END,
                CASE WHEN v_expires_at IS NOT NULL THEN (v_expires_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date ELSE NULL END,
                now());
        v_out_unit := v_out.unit; v_out_name := v_out.name;
      END IF;
    END IF;
  ELSIF v_shelf_hours > 0 THEN
    v_expires_at := now() + make_interval(secs => v_shelf_hours * 3600.0);
  END IF;

  UPDATE public.production_orders
     SET status = 'done',
         completed_at = now(),
         actual_output_qty = CASE WHEN v_out_qty > 0 THEN round(v_out_qty, 4) ELSE actual_output_qty END,
         expires_at = v_expires_at
   WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'success', true,
    'already_completed', false,
    'ingredients_deducted', v_deducted,
    'total_cost', round(v_total_cost, 2),
    'output_qty', round(v_out_qty, 3),
    'output_unit', v_out_unit,
    'output_name', v_out_name,
    'expires_at', v_expires_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_production_order_v1(p_order_id uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
  SELECT public.complete_production_order_v2(p_order_id, NULL);
$$;

REVOKE ALL ON FUNCTION public.complete_production_order_v2(uuid, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.complete_production_order_v2(uuid, numeric) TO anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.complete_production_order_v1(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.complete_production_order_v1(uuid) TO anon, authenticated, service_role;

-- Hoàn tác lệnh sản xuất đã hoàn thành (append-only, bắt buộc lý do, chỉ quản lý/chủ quán)
CREATE OR REPLACE FUNCTION public.reverse_production_order_v1(
  p_order_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_reason text := trim(COALESCE(p_reason, ''));
  v_actor record;
  v_order record;
  v_mv record;
  v_reversed int := 0;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED', 'message', 'Chưa xác thực quán');
  END IF;
  IF char_length(v_reason) < 2 THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'REASON_REQUIRED', 'message', 'Vui lòng nhập lý do hoàn tác lệnh sản xuất');
  END IF;

  -- Kiểm tra quyền Quản lý / Chủ quán
  SELECT * INTO v_actor FROM public.shift_manager_actor_v1(v_store);
  IF NOT FOUND OR NOT COALESCE(v_actor.is_manager, false) THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'FORBIDDEN', 'message', 'Chỉ Chủ quán hoặc Quản lý mới được hoàn tác lệnh sản xuất');
  END IF;

  SELECT * INTO v_order FROM public.production_orders WHERE id = p_order_id AND store_id = v_store FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'NOT_FOUND', 'message', 'Không tìm thấy lệnh sản xuất');
  END IF;
  IF v_order.reversed_at IS NOT NULL THEN
    RETURN jsonb_build_object('success', true, 'already_reversed', true, 'reversed_movements', 0);
  END IF;
  IF v_order.status <> 'done' THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'BAD_STATUS', 'message', 'Chỉ hoàn tác được lệnh đã hoàn thành');
  END IF;

  FOR v_mv IN
    SELECT * FROM public.stock_movements
     WHERE store_id = v_store
       AND reference_id = p_order_id
       AND reason IN ('production', 'production_output')
     ORDER BY product_id, id
  LOOP
    PERFORM 1 FROM public.products WHERE id = v_mv.product_id AND store_id = v_store FOR UPDATE;
    UPDATE public.products
       SET stock_qty = COALESCE(stock_qty, 0) - v_mv.delta,
           updated_at = extract(epoch from now()) * 1000
     WHERE id = v_mv.product_id AND store_id = v_store;

    INSERT INTO public.stock_movements (
      id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at
    ) VALUES (
      gen_random_uuid(), v_store, v_mv.product_id, -v_mv.delta, 'production_reverse', p_order_id,
      'Hoàn tác lệnh SX (' || v_order.recipe_name || '): ' || v_reason,
      v_mv.unit_cost_snapshot, now()
    );
    v_reversed := v_reversed + 1;
  END LOOP;

  UPDATE public.production_orders
     SET status = 'cancelled',
         reversed_at = now(),
         reversed_by = COALESCE(v_actor.actor_name, 'Quản lý'),
         reverse_reason = v_reason
   WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'success', true,
    'already_reversed', false,
    'reversed_movements', v_reversed
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reverse_production_order_v1(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reverse_production_order_v1(uuid, text) TO anon, authenticated, service_role;

-- ── 8. NÂNG CẤP KIỂM KÊ (CHỤP TIỀN LỆCH + NGƯỜI DUYỆT) & GHI HAO HỤT ────────
CREATE OR REPLACE FUNCTION public.confirm_stock_count_v2(
  p_count_id uuid,
  p_confirmed_by text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_count record;
  v_it record;
  v_prod record;
  v_diff numeric;
  v_unit_cost numeric;
  v_var_val numeric;
  v_total_var numeric := 0;
  v_changed int := 0;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED', 'message', 'Chưa xác thực quán');
  END IF;
  SELECT * INTO v_count FROM public.stock_counts WHERE id = p_count_id AND store_id = v_store FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'NOT_FOUND', 'message', 'Phiên kiểm kê không tồn tại');
  END IF;
  IF v_count.status = 'confirmed' THEN
    RETURN jsonb_build_object('success', true, 'already_confirmed', true, 'changed', 0, 'total_variance_value', v_count.total_variance_value);
  END IF;
  IF v_count.status <> 'draft' THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'BAD_STATUS', 'message', 'Phiên không còn ở trạng thái nháp');
  END IF;

  FOR v_it IN
    SELECT * FROM public.stock_count_items WHERE count_id = p_count_id AND store_id = v_store ORDER BY product_id
  LOOP
    SELECT id, stock_qty, cost_price, cost_price_latest INTO v_prod
      FROM public.products WHERE id = v_it.product_id AND store_id = v_store FOR UPDATE;
    IF NOT FOUND THEN CONTINUE; END IF;

    v_diff := round(v_it.actual_qty - v_it.system_qty, 4);
    v_unit_cost := public.effective_product_cost_v1(v_store, v_prod.cost_price, v_prod.cost_price_latest);
    v_var_val := round(v_diff * v_unit_cost, 2);

    UPDATE public.stock_count_items
       SET unit_cost_snapshot = round(v_unit_cost, 4),
           variance_value = v_var_val
     WHERE id = v_it.id;

    v_total_var := v_total_var + v_var_val;

    IF v_diff = 0 THEN CONTINUE; END IF;

    UPDATE public.products
       SET stock_qty = COALESCE(stock_qty, 0) + v_diff,
           updated_at = extract(epoch from now()) * 1000
     WHERE id = v_it.product_id;

    INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at)
    VALUES (
      gen_random_uuid(), v_store, v_it.product_id, v_diff, 'stock_count', p_count_id,
      CASE WHEN v_diff > 0 THEN 'Kiểm kê: thừa ' ELSE 'Kiểm kê: thiếu ' END || abs(v_diff)::text
        || ' (đếm ' || v_it.actual_qty::text || ', sổ sách ' || v_it.system_qty::text || ')',
      round(v_unit_cost, 4), now()
    );
    v_changed := v_changed + 1;
  END LOOP;

  UPDATE public.stock_counts
     SET status = 'confirmed',
         confirmed_at = now(),
         confirmed_by = COALESCE(NULLIF(trim(COALESCE(p_confirmed_by, '')), ''), confirmed_by, counted_by),
         total_variance_value = round(v_total_var, 2)
   WHERE id = p_count_id;

  RETURN jsonb_build_object(
    'success', true,
    'already_confirmed', false,
    'changed', v_changed,
    'total_variance_value', round(v_total_var, 2)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.confirm_stock_count_v1(p_count_id uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
  SELECT public.confirm_stock_count_v2(p_count_id, NULL);
$$;

REVOKE ALL ON FUNCTION public.confirm_stock_count_v2(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.confirm_stock_count_v2(uuid, text) TO anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.confirm_stock_count_v1(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.confirm_stock_count_v1(uuid) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.record_stock_waste_v1(
  p_product_id uuid,
  p_qty numeric,
  p_reason text DEFAULT 'waste',
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_prod record;
  v_new numeric;
  v_unit_cost numeric;
BEGIN
  IF v_store IS NULL THEN RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED', 'message', 'Chưa xác thực quán'); END IF;
  IF p_qty IS NULL OR p_qty <= 0 THEN RETURN jsonb_build_object('success', false, 'error_code', 'BAD_QTY', 'message', 'Số lượng hao hụt phải lớn hơn 0'); END IF;
  IF p_reason NOT IN ('waste','expired','damaged','spill','loss') THEN RETURN jsonb_build_object('success', false, 'error_code', 'BAD_REASON', 'message', 'Lý do không hợp lệ'); END IF;

  SELECT id, name, unit, stock_qty, cost_price, cost_price_latest INTO v_prod
    FROM public.products WHERE id = p_product_id AND store_id = v_store FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('success', false, 'error_code', 'NOT_FOUND', 'message', 'Không tìm thấy sản phẩm'); END IF;

  v_unit_cost := public.effective_product_cost_v1(v_store, v_prod.cost_price, v_prod.cost_price_latest);
  v_new := COALESCE(v_prod.stock_qty, 0) - p_qty;

  UPDATE public.products
     SET stock_qty = v_new, updated_at = extract(epoch from now()) * 1000
   WHERE id = p_product_id;

  INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at)
  VALUES (gen_random_uuid(), v_store, p_product_id, -p_qty, p_reason, NULL,
          NULLIF(trim(COALESCE(p_note, '')), ''), round(v_unit_cost, 4), now());

  RETURN jsonb_build_object(
    'success', true,
    'new_stock', v_new,
    'unit', v_prod.unit,
    'name', v_prod.name,
    'waste_value', round(p_qty * v_unit_cost, 2)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.record_stock_waste_v1(uuid, numeric, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.record_stock_waste_v1(uuid, numeric, text, text) TO anon, authenticated, service_role;

-- ── 9. BÁO CÁO ĐỐI SOÁT LÝ THUYẾT VS THỰC TẾ + HAO HỤT + % FOOD COST ────────
CREATE OR REPLACE FUNCTION public.kho_pro_variance_report_v1(
  p_from timestamptz,
  p_to timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_revenue numeric := 0;
  v_theoretical_cogs numeric := 0;
  v_waste_total numeric := 0;
  v_count_var_net numeric := 0;
  v_count_shortage numeric := 0;
  v_count_surplus numeric := 0;
  v_actual_cogs numeric := 0;
  v_waste_by_reason jsonb := '[]'::jsonb;
  v_top_variance jsonb := '[]'::jsonb;
  v_daily jsonb := '[]'::jsonb;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED');
  END IF;

  -- 1. Doanh thu đơn hoàn tất trong kỳ
  SELECT COALESCE(SUM(COALESCE(total_amount, total, 0)), 0)
    INTO v_revenue
    FROM public.orders
   WHERE store_id = v_store
     AND status = 'completed'
     AND created_at >= p_from AND created_at < p_to;

  -- 2. Giá vốn lý thuyết (recipe_usage + sale) dùng unit_cost_snapshot lịch sử, fallback giá hiện tại
  SELECT COALESCE(SUM(
           ABS(sm.delta) * COALESCE(
             NULLIF(sm.unit_cost_snapshot, 0),
             public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
           )
         ), 0)
    INTO v_theoretical_cogs
    FROM public.stock_movements sm
    LEFT JOIN public.products p ON p.id = sm.product_id AND p.store_id = v_store
   WHERE sm.store_id = v_store
     AND sm.reason IN ('recipe_usage', 'sale')
     AND sm.delta < 0
     AND sm.created_at >= p_from AND sm.created_at < p_to;

  -- 3. Hao hụt theo 5 lý do
  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb),
         COALESCE(SUM(t.total_value), 0)
    INTO v_waste_by_reason, v_waste_total
    FROM (
      SELECT sm.reason,
             COUNT(*)::int AS count,
             round(SUM(ABS(sm.delta) * COALESCE(
               NULLIF(sm.unit_cost_snapshot, 0),
               public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
             )), 2) AS total_value
        FROM public.stock_movements sm
        LEFT JOIN public.products p ON p.id = sm.product_id AND p.store_id = v_store
       WHERE sm.store_id = v_store
         AND sm.reason IN ('waste', 'expired', 'damaged', 'spill', 'loss')
         AND sm.delta < 0
         AND sm.created_at >= p_from AND sm.created_at < p_to
       GROUP BY sm.reason
       ORDER BY total_value DESC
    ) t;

  -- 4. Chênh lệch kiểm kê (stock_count)
  SELECT COALESCE(SUM(sm.delta * COALESCE(
           NULLIF(sm.unit_cost_snapshot, 0),
           public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
         )), 0),
         COALESCE(SUM(CASE WHEN sm.delta < 0 THEN ABS(sm.delta) * COALESCE(
           NULLIF(sm.unit_cost_snapshot, 0),
           public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
         ) ELSE 0 END), 0),
         COALESCE(SUM(CASE WHEN sm.delta > 0 THEN sm.delta * COALESCE(
           NULLIF(sm.unit_cost_snapshot, 0),
           public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
         ) ELSE 0 END), 0)
    INTO v_count_var_net, v_count_shortage, v_count_surplus
    FROM public.stock_movements sm
    LEFT JOIN public.products p ON p.id = sm.product_id AND p.store_id = v_store
   WHERE sm.store_id = v_store
     AND sm.reason = 'stock_count'
     AND sm.created_at >= p_from AND sm.created_at < p_to;

  -- Giá vốn thực tế ước tính = Lý thuyết + Hao hụt + Chênh lệch thiếu kiểm kê (trừ thừa)
  v_actual_cogs := GREATEST(0, v_theoretical_cogs + v_waste_total - v_count_var_net);

  -- 5. Top 15 nguyên liệu thất thoát (hao hụt + lệch thiếu kiểm kê)
  SELECT COALESCE(jsonb_agg(row_to_json(t)), '[]'::jsonb)
    INTO v_top_variance
    FROM (
      SELECT sm.product_id,
             COALESCE(p.name, '(Đã xoá)') AS product_name,
             COALESCE(p.unit, '') AS unit,
             COALESCE(p.conversion_rate, 0) AS conversion_rate,
             COALESCE(p.conversion_unit, '') AS conversion_unit,
             round(SUM(CASE WHEN sm.reason IN ('waste','expired','damaged','spill','loss') THEN ABS(sm.delta) ELSE 0 END), 4) AS waste_qty,
             round(SUM(CASE WHEN sm.reason IN ('waste','expired','damaged','spill','loss') THEN ABS(sm.delta) * COALESCE(
               NULLIF(sm.unit_cost_snapshot, 0),
               public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
             ) ELSE 0 END), 2) AS waste_value,
             round(SUM(CASE WHEN sm.reason = 'stock_count' THEN sm.delta ELSE 0 END), 4) AS count_diff_qty,
             round(SUM(CASE WHEN sm.reason = 'stock_count' THEN sm.delta * COALESCE(
               NULLIF(sm.unit_cost_snapshot, 0),
               public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
             ) ELSE 0 END), 2) AS count_diff_value,
             round(
               SUM(CASE WHEN sm.reason IN ('waste','expired','damaged','spill','loss') THEN ABS(sm.delta) * COALESCE(
                 NULLIF(sm.unit_cost_snapshot, 0),
                 public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
               ) ELSE 0 END)
               + GREATEST(0, -SUM(CASE WHEN sm.reason = 'stock_count' THEN sm.delta * COALESCE(
                 NULLIF(sm.unit_cost_snapshot, 0),
                 public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
               ) ELSE 0 END))
             , 2) AS total_loss_value
        FROM public.stock_movements sm
        LEFT JOIN public.products p ON p.id = sm.product_id AND p.store_id = v_store
       WHERE sm.store_id = v_store
         AND sm.reason IN ('waste','expired','damaged','spill','loss','stock_count')
         AND sm.created_at >= p_from AND sm.created_at < p_to
       GROUP BY sm.product_id, p.name, p.unit, p.conversion_rate, p.conversion_unit
      HAVING SUM(CASE WHEN sm.reason IN ('waste','expired','damaged','spill','loss') THEN ABS(sm.delta) ELSE 0 END) > 0
          OR ABS(SUM(CASE WHEN sm.reason = 'stock_count' THEN sm.delta ELSE 0 END)) > 0
       ORDER BY total_loss_value DESC, ABS(SUM(CASE WHEN sm.reason = 'stock_count' THEN sm.delta ELSE 0 END)) DESC
       LIMIT 15
    ) t;

  -- 6. Chuỗi theo ngày Việt Nam
  SELECT COALESCE(jsonb_agg(row_to_json(d) ORDER BY d.day DESC), '[]'::jsonb)
    INTO v_daily
    FROM (
      WITH rev AS (
        SELECT to_char(created_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD') AS day,
               SUM(COALESCE(total_amount, total, 0)) AS revenue
          FROM public.orders
         WHERE store_id = v_store AND status = 'completed'
           AND created_at >= p_from AND created_at < p_to
         GROUP BY 1
      ),
      mov AS (
        SELECT to_char(sm.created_at AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYYY-MM-DD') AS day,
               SUM(CASE WHEN sm.reason IN ('recipe_usage','sale') AND sm.delta < 0
                        THEN ABS(sm.delta) * COALESCE(NULLIF(sm.unit_cost_snapshot, 0),
                          public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest))
                        ELSE 0 END) AS theo_cogs,
               SUM(CASE WHEN sm.reason IN ('waste','expired','damaged','spill','loss') AND sm.delta < 0
                        THEN ABS(sm.delta) * COALESCE(NULLIF(sm.unit_cost_snapshot, 0),
                          public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest))
                        ELSE 0 END) AS waste_val
          FROM public.stock_movements sm
          LEFT JOIN public.products p ON p.id = sm.product_id AND p.store_id = v_store
         WHERE sm.store_id = v_store
           AND sm.reason IN ('recipe_usage','sale','waste','expired','damaged','spill','loss')
           AND sm.created_at >= p_from AND sm.created_at < p_to
         GROUP BY 1
      )
      SELECT COALESCE(rev.day, mov.day) AS day,
             round(COALESCE(rev.revenue, 0), 2) AS revenue,
             round(COALESCE(mov.theo_cogs, 0), 2) AS theoretical_cogs,
             round(COALESCE(mov.waste_val, 0), 2) AS waste_value
        FROM rev FULL OUTER JOIN mov ON rev.day = mov.day
    ) d;

  RETURN jsonb_build_object(
    'success', true,
    'revenue', round(v_revenue, 2),
    'theoretical_cogs', round(v_theoretical_cogs, 2),
    'theoretical_food_cost_pct', CASE WHEN v_revenue > 0 THEN round((v_theoretical_cogs / v_revenue) * 100.0, 2) ELSE 0 END,
    'waste_total', round(v_waste_total, 2),
    'count_variance_net', round(v_count_var_net, 2),
    'count_shortage_value', round(v_count_shortage, 2),
    'count_surplus_value', round(v_count_surplus, 2),
    'actual_cogs_est', round(v_actual_cogs, 2),
    'actual_food_cost_pct', CASE WHEN v_revenue > 0 THEN round((v_actual_cogs / v_revenue) * 100.0, 2) ELSE 0 END,
    'waste_by_reason', v_waste_by_reason,
    'top_variance_items', v_top_variance,
    'daily_series', v_daily
  );
END;
$$;

REVOKE ALL ON FUNCTION public.kho_pro_variance_report_v1(timestamptz, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.kho_pro_variance_report_v1(timestamptz, timestamptz) TO anon, authenticated, service_role;

-- ── 10. BÁO CÁO MENU ENGINEERING (MA TRẬN 4 NHÓM F&B) ────────────────────────
CREATE OR REPLACE FUNCTION public.kho_pro_menu_engineering_v1(
  p_from timestamptz,
  p_to timestamptz
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_items jsonb := '[]'::jsonb;
  v_avg_qty numeric := 0;
  v_avg_margin numeric := 0;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED');
  END IF;

  WITH recipe_costs AS (
    SELECT r.pos_product_id::uuid AS product_id,
           SUM(
             public.convert_recipe_ingredient_qty_v1(
               (ri.quantity / CASE WHEN ri.yield_factor IS NULL OR ri.yield_factor <= 0 THEN 1.0 ELSE ri.yield_factor END)
                 / GREATEST(COALESCE(r.serving_size, 1), 1.0),
               ri.unit, p.unit, COALESCE(p.conversion_rate, 0), COALESCE(p.conversion_unit, '')
             ) * public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
           ) AS recipe_unit_cost
      FROM public.recipes r
      JOIN public.recipe_ingredients ri ON ri.recipe_id = r.id
      JOIN public.products p ON p.id::text = ri.ingredient_id::text AND p.store_id = v_store
     WHERE r.store_id = v_store
       AND r.is_deleted = false
       AND r.pos_product_id IS NOT NULL
       AND r.pos_product_id ~* '^[0-9a-f-]{36}$'
     GROUP BY r.pos_product_id::uuid
  ),
  sold AS (
    SELECT oi.product_id,
           COALESCE(p.name, MAX(COALESCE(oi.product_name, oi.name))) AS product_name,
           COALESCE(p.category, 'Khác') AS category,
           SUM(COALESCE(oi.quantity, oi.qty, 0)) AS qty_sold,
           SUM(COALESCE(oi.subtotal, 0)) AS revenue,
           CASE
             WHEN SUM(COALESCE(oi.quantity, oi.qty, 0)) > 0
             THEN SUM(COALESCE(oi.subtotal, 0)) / SUM(COALESCE(oi.quantity, oi.qty, 0))
             ELSE COALESCE(p.sell_price, 0)
           END AS avg_unit_price,
           COALESCE(
             rc.recipe_unit_cost,
             NULLIF(AVG(NULLIF(oi.cost_price, 0)), 0),
             public.effective_product_cost_v1(v_store, p.cost_price, p.cost_price_latest)
           ) AS unit_cost,
           (rc.product_id IS NOT NULL) AS has_recipe
      FROM public.order_items oi
      JOIN public.orders o ON o.id = oi.order_id AND o.store_id = v_store
      LEFT JOIN public.products p ON p.id = oi.product_id AND p.store_id = v_store
      LEFT JOIN recipe_costs rc ON rc.product_id = oi.product_id
     WHERE oi.store_id = v_store
       AND o.status = 'completed'
       AND o.created_at >= p_from AND o.created_at < p_to
       AND COALESCE(oi.quantity, oi.qty, 0) > 0
     GROUP BY oi.product_id, p.name, p.category, p.sell_price, p.cost_price, p.cost_price_latest, rc.product_id, rc.recipe_unit_cost
  ),
  bench AS (
    SELECT COALESCE(AVG(qty_sold), 0) * 0.7 AS pop_threshold,
           COALESCE(
             AVG(avg_unit_price - unit_cost) FILTER (WHERE unit_cost > 0),
             AVG(avg_unit_price - unit_cost),
             0
           ) AS margin_threshold
      FROM sold
  )
  SELECT b.pop_threshold,
         b.margin_threshold,
         COALESCE(jsonb_agg(jsonb_build_object(
           'product_id', s.product_id,
           'product_name', s.product_name,
           'category', s.category,
           'has_recipe', s.has_recipe,
           'qty_sold', round(s.qty_sold, 2),
           'revenue', round(s.revenue, 2),
           'unit_price', round(s.avg_unit_price, 2),
           'unit_cost', round(s.unit_cost, 2),
           'unit_margin', round(s.avg_unit_price - s.unit_cost, 2),
           'total_profit', round((s.avg_unit_price - s.unit_cost) * s.qty_sold, 2),
           'food_cost_pct', CASE WHEN s.avg_unit_price > 0 THEN round((s.unit_cost / s.avg_unit_price) * 100.0, 1) ELSE 0 END,
           'group', CASE
             WHEN s.qty_sold >= b.pop_threshold AND (s.avg_unit_price - s.unit_cost) >= b.margin_threshold THEN 'star'
             WHEN s.qty_sold >= b.pop_threshold AND (s.avg_unit_price - s.unit_cost) <  b.margin_threshold THEN 'plowhorse'
             WHEN s.qty_sold <  b.pop_threshold AND (s.avg_unit_price - s.unit_cost) >= b.margin_threshold THEN 'puzzle'
             ELSE 'dog'
           END
         ) ORDER BY (s.avg_unit_price - s.unit_cost) * s.qty_sold DESC), '[]'::jsonb)
    INTO v_avg_qty, v_avg_margin, v_items
    FROM sold s CROSS JOIN bench b
   GROUP BY b.pop_threshold, b.margin_threshold;

  RETURN jsonb_build_object(
    'success', true,
    'popularity_threshold', round(COALESCE(v_avg_qty, 0), 2),
    'margin_threshold', round(COALESCE(v_avg_margin, 0), 2),
    'items', COALESCE(v_items, '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.kho_pro_menu_engineering_v1(timestamptz, timestamptz) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.kho_pro_menu_engineering_v1(timestamptz, timestamptz) TO anon, authenticated, service_role;

-- ── 11. CẢNH BÁO HẠN SỬ DỤNG SẮP HẾT HẠN / QUÁ HẠN (HSD / FEFO) ─────────────
CREATE OR REPLACE FUNCTION public.kho_pro_expiring_batches_v1(
  p_days_ahead integer DEFAULT 7
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_store uuid := public.current_store_id();
  v_days int := GREATEST(1, LEAST(COALESCE(p_days_ahead, 7), 90));
  v_rows jsonb := '[]'::jsonb;
BEGIN
  IF v_store IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED');
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(x) ORDER BY x.expiry_date ASC), '[]'::jsonb)
    INTO v_rows
    FROM (
      -- Lô nhập hàng có ghi expiry_date
      SELECT 'purchase'::text AS source,
             pi.id::text AS batch_id,
             pi.product_id,
             COALESCE(p.name, pi.product_name) AS product_name,
             COALESCE(p.unit, '') AS unit,
             COALESCE(p.stock_qty, 0) AS current_stock,
             pi.quantity AS batch_qty,
             pi.expiry_date,
             (pi.expiry_date - (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date)::int AS days_left,
             COALESCE(po.po_number, '') AS reference_label
        FROM public.purchase_items pi
        JOIN public.purchase_orders po ON po.id = pi.po_id AND po.store_id = v_store
        JOIN public.products p ON p.id = pi.product_id AND p.store_id = v_store
       WHERE po.status = 'received'
         AND pi.expiry_date IS NOT NULL
         AND p.is_deleted = false
         AND COALESCE(p.stock_qty, 0) > 0
         AND pi.expiry_date <= ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date + v_days)
         AND pi.expiry_date >= ((now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - 30)

      UNION ALL

      -- Mẻ sản xuất bán thành phẩm có expires_at
      SELECT 'production'::text AS source,
             po.id::text AS batch_id,
             p.id AS product_id,
             COALESCE(p.name, po.recipe_name) AS product_name,
             COALESCE(p.unit, '') AS unit,
             COALESCE(p.stock_qty, 0) AS current_stock,
             COALESCE(po.actual_output_qty, po.quantity) AS batch_qty,
             (po.expires_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date AS expiry_date,
             ((po.expires_at AT TIME ZONE 'Asia/Ho_Chi_Minh')::date - (now() AT TIME ZONE 'Asia/Ho_Chi_Minh')::date)::int AS days_left,
             'Lệnh SX ' || to_char(po.scheduled_date, 'DD/MM') AS reference_label
        FROM public.production_orders po
        JOIN public.recipes r ON r.id::text = po.recipe_id::text AND r.store_id = v_store
        JOIN public.products p ON p.id::text = r.pos_product_id::text AND p.store_id = v_store
       WHERE po.store_id = v_store
         AND po.status = 'done'
         AND po.expires_at IS NOT NULL
         AND p.is_deleted = false
         AND COALESCE(p.stock_qty, 0) > 0
         AND po.expires_at <= (now() + make_interval(days => v_days))
         AND po.expires_at >= (now() - interval '14 days')
    ) x;

  RETURN jsonb_build_object('success', true, 'items', v_rows);
END;
$$;

REVOKE ALL ON FUNCTION public.kho_pro_expiring_batches_v1(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.kho_pro_expiring_batches_v1(integer) TO anon, authenticated, service_role;

-- ── 12. CHUYỂN KHO NỘI BỘ GIỮA CHI NHÁNH CÙNG CHỦ QUÁN (MULTI-STORE) ────────
CREATE OR REPLACE FUNCTION public.kho_pro_transfer_stock_v1(
  p_to_store_id uuid,
  p_items jsonb,
  p_note text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog, pg_temp
AS $$
DECLARE
  v_from_store uuid := public.current_store_id();
  v_user uuid := public.qn_caller_id();
  v_transfer_id uuid := gen_random_uuid();
  v_transfer_num text;
  v_to_store_name text;
  v_from_store_name text;
  v_actor_name text;
  v_line jsonb;
  v_from_prod record;
  v_to_prod record;
  v_qty numeric;
  v_unit_cost numeric;
  v_total_val numeric := 0;
  v_new_to_id uuid;
  v_old_to_qty numeric;
  v_old_to_cost numeric;
  v_new_to_cost numeric;
  v_count int := 0;
BEGIN
  IF v_from_store IS NULL OR v_user IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'UNAUTHORIZED', 'message', 'Chưa xác thực cửa hàng');
  END IF;
  IF p_to_store_id IS NULL OR p_to_store_id = v_from_store THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'INVALID_TARGET', 'message', 'Cửa hàng nhận không hợp lệ');
  END IF;
  IF NOT (public.qn_is_store_owner(v_from_store) AND public.qn_is_store_owner(p_to_store_id)) THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'OWNER_ONLY', 'message', 'Chỉ Chủ quán sở hữu cả hai chi nhánh mới được chuyển kho');
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error_code', 'EMPTY_ITEMS', 'message', 'Chưa chọn mặt hàng nào để chuyển kho');
  END IF;

  SELECT name INTO v_from_store_name FROM public.stores WHERE id = v_from_store;
  SELECT name INTO v_to_store_name   FROM public.stores WHERE id = p_to_store_id;
  SELECT COALESCE(display_name, 'Chủ quán') INTO v_actor_name FROM public.user_accounts WHERE id = v_user;

  v_transfer_num := 'CK-' || to_char(now() AT TIME ZONE 'Asia/Ho_Chi_Minh', 'YYMMDD') || '-' || upper(left(v_transfer_id::text, 4));

  INSERT INTO public.stock_transfers (id, from_store_id, to_store_id, transfer_number, status, total_value, note, created_by, created_at)
  VALUES (v_transfer_id, v_from_store, p_to_store_id, v_transfer_num, 'completed', 0, NULLIF(trim(COALESCE(p_note, '')), ''), v_actor_name, now());

  FOR v_line IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_qty := (v_line->>'quantity')::numeric;
    IF COALESCE(v_qty, 0) <= 0 THEN CONTINUE; END IF;

    SELECT * INTO v_from_prod
      FROM public.products
     WHERE id = (v_line->>'product_id')::uuid AND store_id = v_from_store AND is_deleted = false
       FOR UPDATE;
    IF NOT FOUND THEN CONTINUE; END IF;

    v_unit_cost := public.effective_product_cost_v1(v_from_store, v_from_prod.cost_price, v_from_prod.cost_price_latest);
    v_total_val := v_total_val + (v_qty * v_unit_cost);

    -- 1. Trừ tồn kho chi nhánh gửi
    UPDATE public.products
       SET stock_qty = COALESCE(stock_qty, 0) - v_qty,
           updated_at = extract(epoch from now()) * 1000
     WHERE id = v_from_prod.id;

    INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at)
    VALUES (gen_random_uuid(), v_from_store, v_from_prod.id, -round(v_qty, 4), 'transfer', v_transfer_id,
            'Chuyển kho ' || v_transfer_num || ' → ' || COALESCE(v_to_store_name, 'Chi nhánh nhận'),
            round(v_unit_cost, 4), now());

    -- 2. Tìm hoặc tự tạo mặt hàng tương ứng ở chi nhánh nhận
    SELECT * INTO v_to_prod
      FROM public.products
     WHERE store_id = p_to_store_id
       AND is_deleted = false
       AND lower(trim(name)) = lower(trim(v_from_prod.name))
       AND lower(trim(COALESCE(unit, ''))) = lower(trim(COALESCE(v_from_prod.unit, '')))
     ORDER BY created_at ASC
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
      v_new_to_id := v_to_prod.id;
      v_old_to_qty := COALESCE(v_to_prod.stock_qty, 0);
      v_old_to_cost := public.effective_product_cost_v1(p_to_store_id, v_to_prod.cost_price, v_to_prod.cost_price_latest);
      v_new_to_cost := CASE
        WHEN v_old_to_qty > 0 AND v_old_to_cost > 0 AND v_unit_cost > 0
        THEN (v_old_to_qty * v_old_to_cost + v_qty * v_unit_cost) / (v_old_to_qty + v_qty)
        WHEN v_unit_cost > 0 THEN v_unit_cost
        ELSE v_old_to_cost
      END;
      UPDATE public.products
         SET stock_qty = COALESCE(stock_qty, 0) + v_qty,
             cost_price = round(COALESCE(v_new_to_cost, cost_price), 4),
             cost_price_latest = CASE WHEN v_unit_cost > 0 THEN round(v_unit_cost, 4) ELSE cost_price_latest END,
             updated_at = extract(epoch from now()) * 1000
       WHERE id = v_new_to_id;
    ELSE
      v_new_to_id := gen_random_uuid();
      INSERT INTO public.products (
        id, store_id, name, category, unit, product_type, sell_price, cost_price, cost_price_latest,
        stock_qty, min_stock, par_stock, conversion_rate, conversion_unit, shelf_life_hours,
        is_available, is_active, is_deleted, updated_at, created_at
      ) VALUES (
        v_new_to_id, p_to_store_id, v_from_prod.name, v_from_prod.category, v_from_prod.unit,
        COALESCE(v_from_prod.product_type, 'ingredient'), COALESCE(v_from_prod.sell_price, 0),
        round(v_unit_cost, 4), round(v_unit_cost, 4), v_qty,
        COALESCE(v_from_prod.min_stock, 0), COALESCE(v_from_prod.par_stock, 0),
        COALESCE(v_from_prod.conversion_rate, 0), COALESCE(v_from_prod.conversion_unit, ''),
        v_from_prod.shelf_life_hours, true, true, false,
        extract(epoch from now()) * 1000, now()
      );
    END IF;

    INSERT INTO public.stock_movements (id, store_id, product_id, delta, reason, reference_id, note, unit_cost_snapshot, created_at)
    VALUES (gen_random_uuid(), p_to_store_id, v_new_to_id, round(v_qty, 4), 'transfer', v_transfer_id,
            'Nhận kho ' || v_transfer_num || ' ← ' || COALESCE(v_from_store_name, 'Chi nhánh gửi'),
            round(v_unit_cost, 4), now());

    INSERT INTO public.stock_transfer_items (
      id, transfer_id, from_product_id, to_product_id, product_name, quantity, unit, unit_cost, subtotal
    ) VALUES (
      gen_random_uuid(), v_transfer_id, v_from_prod.id, v_new_to_id, v_from_prod.name,
      round(v_qty, 4), v_from_prod.unit, round(v_unit_cost, 4), round(v_qty * v_unit_cost, 2)
    );
    v_count := v_count + 1;
  END LOOP;

  IF v_count = 0 THEN
    DELETE FROM public.stock_transfers WHERE id = v_transfer_id;
    RETURN jsonb_build_object('success', false, 'error_code', 'NO_VALID_ITEMS', 'message', 'Không có mặt hàng hợp lệ để chuyển kho');
  END IF;

  UPDATE public.stock_transfers SET total_value = round(v_total_val, 2) WHERE id = v_transfer_id;

  RETURN jsonb_build_object(
    'success', true,
    'transfer_id', v_transfer_id,
    'transfer_number', v_transfer_num,
    'item_count', v_count,
    'total_value', round(v_total_val, 2)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.kho_pro_transfer_stock_v1(uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.kho_pro_transfer_stock_v1(uuid, jsonb, text) TO anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';
