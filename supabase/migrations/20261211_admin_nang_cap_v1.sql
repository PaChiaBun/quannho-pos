-- ============================================================================
-- /admin NÂNG CẤP TOÀN DIỆN (11/12/2026 — không đụng cổng thu phí SePay)
-- Giữ nguyên toàn bộ hàm cũ (admin_store_list_v1/v2, admin_store_detail_v1…) để hoàn tác an toàn.
-- Bảng mới (RLS bật, khoá hẳn, chỉ hàm qn_admin / service_role):
--   • platform_announcements — thông báo nền tảng (bảo trì, cập nhật, nhắc mốc)
--   • platform_admin_audit   — sổ kiểm toán thao tác quản trị cấp nền tảng
-- Hàm mới (chỉ qn_admin):
--   • admin_store_list_v3            — đếm chip, lọc gói/nguồn/lỗi, tìm cả SĐT, trả doanh số/xu hướng/nhịp app/hẹn gọi
--   • admin_store_detail_v2          — bổ sung nhịp app (OS/version), QR chống spam, hạn mức + bộ nhớ Boom, lịch sử đơn
--   • admin_stores_bulk_test_v1      — đánh dấu / bỏ quán thử hàng loạt (tối đa 100 quán/lần)
--   • admin_stores_bulk_extend_trial_v1 — gia hạn dùng thử hàng loạt (bỏ qua quán Pro, ghi đủ audit)
--   • admin_error_drilldown_v1       — soi danh sách quán & thiết bị theo từng loại lỗi app
--   • admin_owners_list_v1           — danh mục theo Chủ quán / Khách hàng nhiều chi nhánh
--   • admin_app_versions_list_v1 / admin_app_version_upsert_v1 / admin_app_version_delete_v1
--   • admin_announcements_list_v1 / admin_announcement_upsert_v1 / admin_announcement_toggle_v1
--   • admin_boom_cache_upsert_v1 / admin_boom_changelog_add_v1 / admin_boom_quotas_v1
--   • admin_system_overview_v1 / admin_audit_feed_v1 / admin_change_my_password_v1
-- Hoàn tác: 20261211_admin_nang_cap_v1_ROLLBACK.sql
-- ============================================================================
BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF to_regprocedure('public.qn_admin_caller()') IS NULL
     OR to_regprocedure('public.qn_vn_day(timestamptz)') IS NULL
     OR to_regprocedure('public.qn_store_plan_notice(text,text,timestamptz,timestamptz)') IS NULL
     OR to_regclass('public.platform_admin_accounts') IS NULL
     OR to_regclass('public.admin_test_stores') IS NULL
     OR to_regclass('public.admin_store_actions') IS NULL
     OR to_regclass('public.admin_store_notes') IS NULL
     OR to_regclass('public.app_device_days') IS NULL
     OR to_regclass('public.app_versions') IS NULL
     OR to_regclass('public.boom_qa_log') IS NULL
     OR to_regclass('public.boom_answer_cache') IS NULL
     OR to_regclass('public.boom_changelog') IS NULL
     OR to_regclass('public.boom_help_packs') IS NULL
     OR to_regclass('public.support_actions') IS NULL
     OR to_regclass('public.billing_orders') IS NULL THEN
    RAISE EXCEPTION 'Cần áp đầy đủ các đợt trang quản trị trước (v1, v2, đợt 1, thu phí A, hỗ trợ, nhịp app)';
  END IF;
END $$;

-- ── 1) Bảng mới ──────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.platform_announcements (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title            text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 2 AND 120),
  body             text NOT NULL CHECK (char_length(btrim(body)) BETWEEN 2 AND 1000),
  severity         text NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warn', 'critical')),
  target_platforms text[] NOT NULL DEFAULT ARRAY['web','android','ios','windows','macos'],
  is_active        boolean NOT NULL DEFAULT true,
  starts_at        timestamptz,
  ends_at          timestamptz,
  created_by       uuid REFERENCES public.platform_admin_accounts(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_platform_announcements_active
  ON public.platform_announcements (is_active, updated_at DESC);
ALTER TABLE public.platform_announcements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.platform_announcements FROM PUBLIC, anon, authenticated, qn_admin;
GRANT ALL ON public.platform_announcements TO service_role;

CREATE TABLE IF NOT EXISTS public.platform_admin_audit (
  id          bigserial PRIMARY KEY,
  admin_id    uuid REFERENCES public.platform_admin_accounts(id) ON DELETE SET NULL,
  action      text NOT NULL CHECK (char_length(btrim(action)) BETWEEN 2 AND 60),
  target_type text,
  target_id   text,
  detail      jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_platform_admin_audit_created
  ON public.platform_admin_audit (created_at DESC);
CREATE INDEX IF NOT EXISTS idx_platform_admin_audit_admin
  ON public.platform_admin_audit (admin_id, created_at DESC);
ALTER TABLE public.platform_admin_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.platform_admin_audit FROM PUBLIC, anon, authenticated, qn_admin;
REVOKE ALL ON SEQUENCE public.platform_admin_audit_id_seq FROM PUBLIC, anon, authenticated, qn_admin;
GRANT ALL ON public.platform_admin_audit TO service_role;
GRANT USAGE ON SEQUENCE public.platform_admin_audit_id_seq TO service_role;

-- ── 2) Danh sách quán v3 (đếm chip, lọc đa chiều, SĐT, doanh số, xu hướng, nhịp app, lỗi) ──
CREATE OR REPLACE FUNCTION public.admin_store_list_v3(
  p_filter        text DEFAULT 'all',
  p_plan_filter   text DEFAULT 'all',
  p_source_filter text DEFAULT 'all',
  p_search        text DEFAULT NULL,
  p_include_test  boolean DEFAULT false,
  p_limit         int DEFAULT 30,
  p_offset        int DEFAULT 0,
  p_sort          text DEFAULT 'default',
  p_dir           text DEFAULT 'desc',
  p_owner         uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_lim   int := LEAST(GREATEST(COALESCE(p_limit, 30), 1), 200);
  v_off   bigint := GREATEST(COALESCE(p_offset, 0), 0);
  v_q     text := NULLIF(btrim(COALESCE(p_search, '')), '');
  v_qdig  text := regexp_replace(COALESCE(v_q, ''), '[^0-9]', '', 'g');
  v_f     text := COALESCE(p_filter, 'all');
  v_pf    text := COALESCE(p_plan_filter, 'all');
  v_sf    text := COALESCE(p_source_filter, 'all');
  v_sort  text := COALESCE(p_sort, 'default');
  v_dir   text := COALESCE(p_dir, 'desc');
  v_sign  int;
  v_today date := public.qn_vn_day(now());
  r       jsonb;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN');
  END IF;
  IF v_f NOT IN ('all', 'active', 'sleeping', 'never', 'new7', 'test') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_FILTER');
  END IF;
  IF v_pf NOT IN ('all', 'pro', 'trial_ok', 'trial_ending', 'trial_expired', 'pro_due', 'locked', 'has_errors', 'follow_up') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_PLAN_FILTER');
  END IF;
  IF v_sf NOT IN ('all', 'friend', 'facebook', 'google', 'sales', 'other', 'unknown') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_SOURCE_FILTER');
  END IF;
  IF v_sort NOT IN ('default', 'orders_7d', 'orders_30d', 'revenue_7d', 'revenue_30d', 'errors_7d', 'last_order_at', 'created_at', 'menu_items', 'name')
     OR v_dir NOT IN ('asc', 'desc') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_SORT');
  END IF;
  v_sign := CASE WHEN v_dir = 'asc' THEN 1 ELSE -1 END;

  WITH own AS (
    SELECT st.id,
           COALESCE(st.owner_user_id, (SELECT m.user_id FROM public.store_members m
                                        WHERE m.store_id = st.id AND m.is_owner ORDER BY m.created_at LIMIT 1)) AS owner_id,
           EXISTS (SELECT 1 FROM public.admin_test_stores t WHERE t.store_id = st.id) AS is_test
      FROM public.stores st
  ), scoped AS (
    SELECT st.id, st.name, st.store_code, st.plan, st.status, st.trial_ends_at, st.plan_ends_at,
           st.last_active_at, st.created_at, st.signup_source,
           public.qn_store_plan_notice(st.plan, st.status, st.trial_ends_at, st.plan_ends_at) AS notice,
           ow.owner_id AS owner_user_id, ow.is_test,
           u.display_name AS owner_name,
           u.phone AS owner_phone,
           (SELECT count(*) FROM own o2 WHERE o2.owner_id = ow.owner_id AND (p_include_test OR NOT o2.is_test)) AS owner_store_count,
           COALESCE(ord.o7, 0) AS orders_7d,
           COALESCE(ord.oprev7, 0) AS orders_prev7,
           COALESCE(ord.o30, 0) AS orders_30d,
           COALESCE(ord.r7, 0) AS revenue_7d,
           COALESCE(ord.r30, 0) AS revenue_30d,
           ord.last_order_at,
           (SELECT count(DISTINCT l.device_id) FROM public.app_logs l WHERE l.store_id = st.id
               AND l.created_at > now() - interval '30 days' AND l.device_id IS NOT NULL AND l.device_id <> 'Unknown') AS devices,
           (SELECT max(l.created_at) FROM public.app_logs l WHERE l.store_id = st.id
               AND l.created_at > now() - interval '30 days') AS device_last_seen,
           (SELECT count(*) FROM public.app_logs l WHERE l.store_id = st.id AND l.level = 'ERROR'
               AND l.created_at > now() - interval '7 days') AS errors_7d,
           hb.platform AS app_platform,
           hb.app_version,
           hb.build AS app_build,
           hb.last_seen AS last_heartbeat_at,
           (SELECT count(DISTINCT x.u) FROM (
               SELECT m.user_id AS u FROM public.store_members m WHERE m.store_id = st.id AND m.is_owner
               UNION SELECT st.owner_user_id WHERE st.owner_user_id IS NOT NULL) x) AS staff_owner,
           (SELECT count(*) FROM public.store_members m WHERE m.store_id = st.id AND NOT COALESCE(m.is_owner, false)
               AND m.user_id IS DISTINCT FROM st.owner_user_id
               AND lower(COALESCE(m.role, '')) IN ('manager', 'quản lý', 'quan ly')) AS staff_manager,
           (SELECT count(*) FROM public.store_members m WHERE m.store_id = st.id AND NOT COALESCE(m.is_owner, false)
               AND m.user_id IS DISTINCT FROM st.owner_user_id
               AND lower(COALESCE(m.role, '')) NOT IN ('manager', 'quản lý', 'quan ly', 'owner', 'unassigned')) AS staff_other,
           (SELECT count(*) FROM public.products p WHERE p.store_id = st.id AND p.product_type = 'finished'
               AND NOT COALESCE(p.is_deleted, false) AND COALESCE(p.is_active, true)
               AND NOT COALESCE(p.is_raw_material, false)) AS menu_items,
           (SELECT min(n.follow_up_on) FROM public.admin_store_notes n
               WHERE n.store_id = st.id AND n.done_at IS NULL AND n.follow_up_on IS NOT NULL) AS next_follow_up,
           (SELECT left(n.body, 120) FROM public.admin_store_notes n
               WHERE n.store_id = st.id ORDER BY n.created_at DESC LIMIT 1) AS last_note
      FROM public.stores st
      JOIN own ow ON ow.id = st.id
      LEFT JOIN public.user_accounts u ON u.id = ow.owner_id
      LEFT JOIN LATERAL (
        SELECT count(*) FILTER (WHERE o.created_at > now() - interval '7 days') AS o7,
               count(*) FILTER (WHERE o.created_at <= now() - interval '7 days' AND o.created_at > now() - interval '14 days') AS oprev7,
               count(*) FILTER (WHERE o.created_at > now() - interval '30 days') AS o30,
               round(COALESCE(sum(COALESCE(o.total_amount, o.total, 0)) FILTER (WHERE o.created_at > now() - interval '7 days'), 0)) AS r7,
               round(COALESCE(sum(COALESCE(o.total_amount, o.total, 0)) FILTER (WHERE o.created_at > now() - interval '30 days'), 0)) AS r30,
               max(o.created_at) AS last_order_at
          FROM public.orders o
         WHERE o.store_id = st.id AND o.status = 'completed'
      ) ord ON true
      LEFT JOIN LATERAL (
        SELECT d.platform, d.app_version, d.build, d.last_seen
          FROM public.app_device_days d
         WHERE d.store_id = st.id AND d.day > v_today - 30
         ORDER BY d.day DESC, d.last_seen DESC LIMIT 1
      ) hb ON true
     WHERE (p_owner IS NULL OR ow.owner_id = p_owner)
  ), cnt AS (
    SELECT
      count(*) FILTER (WHERE p_include_test OR NOT is_test) AS all_n,
      count(*) FILTER (WHERE (p_include_test OR NOT is_test) AND orders_7d > 0) AS active_n,
      count(*) FILTER (WHERE (p_include_test OR NOT is_test) AND created_at > now() - interval '7 days') AS new7_n,
      count(*) FILTER (WHERE (p_include_test OR NOT is_test) AND last_order_at IS NOT NULL AND orders_30d = 0) AS sleeping_n,
      count(*) FILTER (WHERE (p_include_test OR NOT is_test) AND last_order_at IS NULL) AS never_n,
      count(*) FILTER (WHERE is_test) AS test_n
      FROM scoped
  ), f AS (
    SELECT * FROM scoped
     WHERE (
       v_q IS NULL
       OR name ILIKE '%' || v_q || '%'
       OR store_code ILIKE '%' || v_q || '%'
       OR owner_name ILIKE '%' || v_q || '%'
       OR owner_phone ILIKE '%' || v_q || '%'
       OR (length(v_qdig) >= 4 AND regexp_replace(COALESCE(owner_phone, ''), '[^0-9]', '', 'g') LIKE '%' || right(v_qdig, 9) || '%')
     )
       AND CASE v_f
             WHEN 'test' THEN is_test
             ELSE (p_include_test OR NOT is_test) AND CASE v_f
               WHEN 'active' THEN orders_7d > 0
               WHEN 'sleeping' THEN last_order_at IS NOT NULL AND orders_30d = 0
               WHEN 'never' THEN last_order_at IS NULL
               WHEN 'new7' THEN created_at > now() - interval '7 days'
               ELSE true END
           END
       AND CASE v_pf
             WHEN 'pro' THEN plan = 'pro'
             WHEN 'trial_ok' THEN plan <> 'pro' AND status <> 'locked' AND notice IS NULL
             WHEN 'trial_ending' THEN notice = 'trial_ending'
             WHEN 'trial_expired' THEN notice = 'trial_expired'
             WHEN 'pro_due' THEN notice IN ('pro_ending', 'pro_expired')
             WHEN 'locked' THEN status = 'locked'
             WHEN 'has_errors' THEN errors_7d > 0
             WHEN 'follow_up' THEN next_follow_up IS NOT NULL AND next_follow_up <= v_today
             ELSE true END
       AND CASE v_sf
             WHEN 'unknown' THEN signup_source IS NULL
             WHEN 'all' THEN true
             ELSE signup_source = v_sf END
  ), page AS (
    SELECT f.*, row_number() OVER (ORDER BY
             v_sign * CASE v_sort
               WHEN 'orders_7d'     THEN orders_7d
               WHEN 'orders_30d'    THEN orders_30d
               WHEN 'revenue_7d'    THEN revenue_7d
               WHEN 'revenue_30d'   THEN revenue_30d
               WHEN 'errors_7d'     THEN errors_7d
               WHEN 'menu_items'    THEN menu_items
               WHEN 'last_order_at' THEN extract(epoch FROM last_order_at)
               WHEN 'created_at'    THEN extract(epoch FROM created_at)
             END ASC NULLS LAST,
             CASE WHEN v_sort = 'name' AND v_sign = 1 THEN lower(name) END ASC,
             CASE WHEN v_sort = 'name' AND v_sign = -1 THEN lower(name) END DESC,
             orders_7d DESC, created_at DESC, id
           ) AS rn
      FROM f
  )
  SELECT jsonb_build_object(
    'ok', true,
    'counts', (SELECT jsonb_build_object(
        'all', all_n, 'active', active_n, 'new7', new7_n,
        'sleeping', sleeping_n, 'never', never_n, 'test', test_n) FROM cnt),
    'total', (SELECT count(*) FROM f),
    'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x) - 'rn' ORDER BY x.rn)
                        FROM (SELECT * FROM page WHERE rn > v_off AND rn <= v_off + v_lim) x), '[]'::jsonb)
  ) INTO r;
  RETURN r;
END
$fn$;

-- ── 3) Hồ sơ quán v2 (bổ sung nhịp app OS/version, QR chống spam, hạn mức + bộ nhớ Boom, lịch sử đơn) ──
CREATE OR REPLACE FUNCTION public.admin_store_detail_v2(p_store uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_base    jsonb;
  v_today   date := public.qn_vn_day(now());
  v_day_ts  timestamptz := date_trunc('day', now() AT TIME ZONE 'Asia/Ho_Chi_Minh') AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_mon_ts  timestamptz := date_trunc('month', now() AT TIME ZONE 'Asia/Ho_Chi_Minh') AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_src     text;
  v_prev7   jsonb;
  v_hb      jsonb := '[]'::jsonb;
  v_qr      jsonb := '[]'::jsonb;
  v_boom_q  jsonb := '{}'::jsonb;
  v_mem     jsonb := NULL;
  v_bills   jsonb := '[]'::jsonb;
  v_has_qrl boolean;
BEGIN
  v_base := public.admin_store_detail_v1(p_store);
  IF NOT COALESCE((v_base->>'ok')::boolean, false) THEN
    RETURN v_base;
  END IF;

  SELECT signup_source INTO v_src FROM public.stores WHERE id = p_store;

  SELECT jsonb_build_object(
    'orders_prev7', count(*),
    'revenue_prev7', round(COALESCE(sum(COALESCE(total_amount, total, 0)), 0))
  ) INTO v_prev7
    FROM public.orders
   WHERE store_id = p_store AND status = 'completed'
     AND created_at <= now() - interval '7 days'
     AND created_at > now() - interval '14 days';

  SELECT COALESCE(jsonb_agg(x ORDER BY x->>'last_seen' DESC), '[]'::jsonb) INTO v_hb
    FROM (
      SELECT DISTINCT ON (d.device_id)
             jsonb_build_object(
               'device_id', d.device_id, 'platform', d.platform,
               'app_version', d.app_version, 'build', d.build, 'last_seen', d.last_seen) AS x
        FROM public.app_device_days d
       WHERE d.store_id = p_store AND d.day > v_today - 30
       ORDER BY d.device_id, d.day DESC, d.last_seen DESC
    ) sub;

  IF to_regclass('public.qr_channels') IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'qr_channels' AND column_name = 'locked_at'
    ) INTO v_has_qrl;
    IF v_has_qrl THEN
      EXECUTE $q$
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
          'type', type, 'name', name, 'is_active', is_active,
          'locked_at', locked_at, 'locked_reason', locked_reason) ORDER BY type), '[]'::jsonb)
        FROM public.qr_channels WHERE store_id = $1
      $q$ INTO v_qr USING p_store;
    ELSE
      EXECUTE $q$
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
          'type', type, 'name', name, 'is_active', is_active,
          'locked_at', NULL, 'locked_reason', NULL) ORDER BY type), '[]'::jsonb)
        FROM public.qr_channels WHERE store_id = $1
      $q$ INTO v_qr USING p_store;
    END IF;
  END IF;

  SELECT jsonb_build_object(
    'turns_today', count(*) FILTER (WHERE created_at >= v_day_ts),
    'cost_today_usd', COALESCE(round(sum(cost_usd) FILTER (WHERE created_at >= v_day_ts), 4), 0),
    'turns_month', count(*) FILTER (WHERE created_at >= v_mon_ts),
    'cost_month_usd', COALESCE(round(sum(cost_usd) FILTER (WHERE created_at >= v_mon_ts), 4), 0)
  ) INTO v_boom_q
    FROM public.boom_qa_log
   WHERE store_id = p_store AND created_at >= LEAST(v_day_ts, v_mon_ts);

  IF to_regclass('public.boom_quan_ho_so') IS NOT NULL AND to_regclass('public.boom_quan_ghi_nho') IS NOT NULL THEN
    EXECUTE $q$
      SELECT jsonb_build_object(
        'profile', (SELECT jsonb_build_object(
            'loai_quan', loai_quan, 'khach_chinh', khach_chinh, 'gan_gi', gan_gi,
            'gio_mo', gio_mo, 'muc_tieu', muc_tieu, 'tat', tat, 'cap_nhat', cap_nhat)
          FROM public.boom_quan_ho_so WHERE store_id = $1),
        'notes_active', (SELECT count(*) FROM public.boom_quan_ghi_nho
          WHERE store_id = $1 AND trang_thai <> 'het_hieu_luc'),
        'notes', COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'noi_dung', noi_dung, 'loai', loai, 'nguon', nguon, 'trang_thai', trang_thai)
            ORDER BY cap_nhat DESC)
          FROM (SELECT noi_dung, loai, nguon, trang_thai, COALESCE(tu_ngay::timestamptz, now()) AS cap_nhat
                  FROM public.boom_quan_ghi_nho
                 WHERE store_id = $1 AND trang_thai <> 'het_hieu_luc' LIMIT 10) t), '[]'::jsonb)
      )
    $q$ INTO v_mem USING p_store;
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'code', bo.code, 'plan_name', bo.plan_name, 'months', bo.months,
    'amount_vnd', bo.amount_vnd, 'status', bo.status,
    'created_at', bo.created_at, 'paid_at', bo.paid_at, 'paid_amount_vnd', bo.paid_amount_vnd
  ) ORDER BY bo.created_at DESC), '[]'::jsonb) INTO v_bills
    FROM (SELECT * FROM public.billing_orders WHERE store_id = p_store ORDER BY created_at DESC LIMIT 10) bo;

  v_base := jsonb_set(v_base, '{store}', (v_base->'store') || jsonb_build_object('signup_source', v_src));
  v_base := jsonb_set(v_base, '{sales}', (v_base->'sales') || v_prev7);
  v_base := jsonb_set(v_base, '{boom}', (v_base->'boom') || v_boom_q);
  v_base := v_base || jsonb_build_object(
    'heartbeats', v_hb,
    'qr_channels', v_qr,
    'boom_memory', v_mem,
    'billing_orders', v_bills
  );
  RETURN v_base;
END
$fn$;

-- ── 4) Thao tác hàng loạt trên tab Quán ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_stores_bulk_test_v1(p_stores uuid[], p_is_test boolean)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a   uuid := public.qn_admin_caller();
  ids uuid[];
  cnt int := 0;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  SELECT array_agg(DISTINCT x) INTO ids FROM unnest(COALESCE(p_stores, '{}')) x WHERE x IS NOT NULL;
  IF ids IS NULL OR cardinality(ids) = 0 THEN RETURN jsonb_build_object('ok', false, 'error', 'EMPTY_SELECTION'); END IF;
  IF cardinality(ids) > 100 THEN RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_ITEMS'); END IF;

  IF p_is_test THEN
    INSERT INTO public.admin_test_stores (store_id, marked_by)
    SELECT s.id, a FROM public.stores s WHERE s.id = ANY(ids)
    ON CONFLICT (store_id) DO NOTHING;
    GET DIAGNOSTICS cnt = ROW_COUNT;
  ELSE
    DELETE FROM public.admin_test_stores WHERE store_id = ANY(ids);
    GET DIAGNOSTICS cnt = ROW_COUNT;
  END IF;

  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'bulk_test_store', 'stores', cardinality(ids)::text,
          jsonb_build_object('is_test', p_is_test, 'requested', cardinality(ids), 'changed', cnt));
  RETURN jsonb_build_object('ok', true, 'requested', cardinality(ids), 'changed', cnt);
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_stores_bulk_extend_trial_v1(p_stores uuid[], p_days int, p_note text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a       uuid := public.qn_admin_caller();
  ids     uuid[];
  s       public.stores%ROWTYPE;
  v_bef   jsonb;
  v_upd   int := 0;
  v_skip  int := 0;
  v_note  text := NULLIF(btrim(COALESCE(p_note, '')), '');
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF p_days IS NULL OR p_days < 1 OR p_days > 365 THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_DAYS'); END IF;
  IF char_length(COALESCE(v_note, '')) > 500 THEN RETURN jsonb_build_object('ok', false, 'error', 'NOTE_TOO_LONG'); END IF;
  SELECT array_agg(DISTINCT x) INTO ids FROM unnest(COALESCE(p_stores, '{}')) x WHERE x IS NOT NULL;
  IF ids IS NULL OR cardinality(ids) = 0 THEN RETURN jsonb_build_object('ok', false, 'error', 'EMPTY_SELECTION'); END IF;
  IF cardinality(ids) > 100 THEN RETURN jsonb_build_object('ok', false, 'error', 'TOO_MANY_ITEMS'); END IF;

  FOR s IN SELECT * FROM public.stores WHERE id = ANY(ids) ORDER BY id FOR UPDATE LOOP
    IF s.plan = 'pro' THEN
      v_skip := v_skip + 1;
      CONTINUE;
    END IF;
    v_bef := public.qn_store_plan_snapshot(s);
    UPDATE public.stores
       SET trial_ends_at = GREATEST(COALESCE(trial_ends_at, now()), now()) + make_interval(days => p_days),
           status = CASE WHEN status = 'locked' THEN status ELSE 'trial' END
     WHERE id = s.id RETURNING * INTO s;
    INSERT INTO public.admin_store_actions (store_id, admin_id, action, before, after, note)
    VALUES (s.id, a, 'extend_trial', v_bef, public.qn_store_plan_snapshot(s), COALESCE(v_note, 'Gia hạn hàng loạt'));
    v_upd := v_upd + 1;
  END LOOP;

  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'bulk_extend_trial', 'stores', cardinality(ids)::text,
          jsonb_build_object('days', p_days, 'updated', v_upd, 'skipped_pro', v_skip, 'note', v_note));
  RETURN jsonb_build_object('ok', true, 'updated', v_upd, 'skipped_pro', v_skip);
END
$fn$;

-- ── 5) Drill-down lỗi app theo loại lỗi ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_error_drilldown_v1(p_tag text, p_include_test boolean DEFAULT false, p_days int DEFAULT 7)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_days int := LEAST(GREATEST(COALESCE(p_days, 7), 1), 30);
  v_tag  text := COALESCE(p_tag, '');
  r      jsonb;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  WITH base AS (
    SELECT st.id, st.name, st.store_code
      FROM public.stores st
     WHERE p_include_test OR NOT EXISTS (SELECT 1 FROM public.admin_test_stores t WHERE t.store_id = st.id)
  ), errs AS (
    SELECT l.store_id, b.name AS store_name, b.store_code, l.device_id, l.staff_name, l.message, l.created_at
      FROM public.app_logs l JOIN base b ON b.id = l.store_id
     WHERE l.level = 'ERROR'
       AND l.created_at > now() - make_interval(days => v_days)
       AND COALESCE(l.tag, '(không nhãn)') = v_tag
  )
  SELECT jsonb_build_object(
    'ok', true,
    'tag', v_tag,
    'days', v_days,
    'total_errors', (SELECT count(*) FROM errs),
    'stores', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.error_count DESC, t.last_at DESC)
        FROM (
          SELECT store_id, store_name, store_code,
                 count(*) AS error_count,
                 count(DISTINCT device_id) FILTER (WHERE device_id IS NOT NULL AND device_id <> 'Unknown') AS devices,
                 max(created_at) AS last_at,
                 regexp_replace(left((array_agg(message ORDER BY created_at DESC))[1], 240), '[0-9]{9,}', '***', 'g') AS sample
            FROM errs
           GROUP BY store_id, store_name, store_code
           ORDER BY count(*) DESC, max(created_at) DESC
           LIMIT 50
        ) t
    ), '[]'::jsonb),
    'recent', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
        FROM (
          SELECT store_id, store_name, store_code, staff_name, device_id, created_at,
                 regexp_replace(left(message, 280), '[0-9]{9,}', '***', 'g') AS message
            FROM errs ORDER BY created_at DESC LIMIT 25
        ) t
    ), '[]'::jsonb)
  ) INTO r;
  RETURN r;
END
$fn$;

-- ── 6) Danh mục theo Chủ quán / Khách hàng nhiều chi nhánh ───────────────────
CREATE OR REPLACE FUNCTION public.admin_owners_list_v1(
  p_search       text DEFAULT NULL,
  p_include_test boolean DEFAULT false,
  p_only_multi   boolean DEFAULT false,
  p_limit        int DEFAULT 50,
  p_offset       int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_lim  int := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
  v_off  bigint := GREATEST(COALESCE(p_offset, 0), 0);
  v_q    text := NULLIF(btrim(COALESCE(p_search, '')), '');
  v_qdig text := regexp_replace(COALESCE(v_q, ''), '[^0-9]', '', 'g');
  r      jsonb;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  WITH base AS (
    SELECT st.id, st.name, st.store_code, st.plan, st.status, st.created_at,
           COALESCE(st.owner_user_id, (SELECT m.user_id FROM public.store_members m
                                        WHERE m.store_id = st.id AND m.is_owner ORDER BY m.created_at LIMIT 1)) AS owner_id
      FROM public.stores st
     WHERE p_include_test OR NOT EXISTS (SELECT 1 FROM public.admin_test_stores t WHERE t.store_id = st.id)
  ), s_ord AS (
    SELECT b.*,
           COALESCE(o.o7, 0) AS orders_7d,
           COALESCE(o.o30, 0) AS orders_30d,
           COALESCE(o.r30, 0) AS revenue_30d,
           o.last_order_at
      FROM base b
      LEFT JOIN LATERAL (
        SELECT count(*) FILTER (WHERE od.created_at > now() - interval '7 days') AS o7,
               count(*) FILTER (WHERE od.created_at > now() - interval '30 days') AS o30,
               round(COALESCE(sum(COALESCE(od.total_amount, od.total, 0)) FILTER (WHERE od.created_at > now() - interval '30 days'), 0)) AS r30,
               max(od.created_at) AS last_order_at
          FROM public.orders od WHERE od.store_id = b.id AND od.status = 'completed'
      ) o ON true
     WHERE b.owner_id IS NOT NULL
  ), grouped AS (
    SELECT s.owner_id,
           u.display_name AS name,
           u.phone,
           u.created_at,
           count(*) AS store_count,
           count(*) FILTER (WHERE s.orders_7d > 0) AS active_stores,
           count(*) FILTER (WHERE s.plan = 'pro') AS pro_stores,
           count(*) FILTER (WHERE s.status = 'locked') AS locked_stores,
           sum(s.orders_7d) AS orders_7d,
           sum(s.orders_30d) AS orders_30d,
           sum(s.revenue_30d) AS revenue_30d,
           max(s.last_order_at) AS last_order_at,
           jsonb_agg(jsonb_build_object(
             'id', s.id, 'name', s.name, 'code', s.store_code,
             'plan', s.plan, 'status', s.status, 'orders_7d', s.orders_7d)
             ORDER BY s.orders_7d DESC, s.created_at DESC) AS stores
      FROM s_ord s
      JOIN public.user_accounts u ON u.id = s.owner_id
     GROUP BY s.owner_id, u.display_name, u.phone, u.created_at
  ), f AS (
    SELECT * FROM grouped
     WHERE (NOT p_only_multi OR store_count >= 2)
       AND (
         v_q IS NULL
         OR name ILIKE '%' || v_q || '%'
         OR phone ILIKE '%' || v_q || '%'
         OR (length(v_qdig) >= 4 AND regexp_replace(COALESCE(phone, ''), '[^0-9]', '', 'g') LIKE '%' || right(v_qdig, 9) || '%')
       )
  ), page AS (
    SELECT f.*, row_number() OVER (ORDER BY revenue_30d DESC, store_count DESC, orders_7d DESC, owner_id) AS rn
      FROM f
  )
  SELECT jsonb_build_object(
    'ok', true,
    'total', (SELECT count(*) FROM f),
    'multi_total', (SELECT count(*) FROM grouped WHERE store_count >= 2),
    'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x) - 'rn' ORDER BY x.rn)
                        FROM (SELECT * FROM page WHERE rn > v_off AND rn <= v_off + v_lim) x), '[]'::jsonb)
  ) INTO r;
  RETURN r;
END
$fn$;

-- ── 7) Quản lý phiên bản ứng dụng (app_versions) ─────────────────────────────
CREATE OR REPLACE FUNCTION public.admin_app_versions_list_v1()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  RETURN jsonb_build_object(
    'ok', true,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', id, 'platform', platform, 'version_name', version_name,
        'build_number', build_number, 'download_url', download_url,
        'changelog', changelog, 'is_force_update', COALESCE(is_force_update, false),
        'created_at', created_at
      ) ORDER BY platform, build_number DESC, created_at DESC)
      FROM public.app_versions
    ), '[]'::jsonb)
  );
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_app_version_upsert_v1(
  p_id              uuid DEFAULT NULL,
  p_platform        text DEFAULT NULL,
  p_version_name    text DEFAULT NULL,
  p_build_number    int DEFAULT NULL,
  p_download_url    text DEFAULT NULL,
  p_changelog       text DEFAULT NULL,
  p_is_force_update boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a    uuid := public.qn_admin_caller();
  v_pl text := lower(btrim(COALESCE(p_platform, '')));
  v_vn text := btrim(COALESCE(p_version_name, ''));
  v_url text := NULLIF(btrim(COALESCE(p_download_url, '')), '');
  v_cl  text := NULLIF(btrim(COALESCE(p_changelog, '')), '');
  v_rec public.app_versions%ROWTYPE;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF v_pl NOT IN ('android', 'ios', 'macos', 'windows') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_PLATFORM');
  END IF;
  IF v_vn !~ '^[0-9]+\.[0-9]+\.[0-9]+([+-][0-9A-Za-z.-]+)?$' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_VERSION');
  END IF;
  IF p_build_number IS NULL OR p_build_number < 1 OR p_build_number > 100000000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_BUILD');
  END IF;
  IF v_url IS NOT NULL AND v_url !~ '^(https://|/)' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_URL');
  END IF;
  IF char_length(COALESCE(v_cl, '')) > 2000 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'NOTE_TOO_LONG');
  END IF;

  IF p_id IS NOT NULL THEN
    UPDATE public.app_versions
       SET platform = v_pl, version_name = v_vn, build_number = p_build_number,
           download_url = v_url, changelog = v_cl, is_force_update = COALESCE(p_is_force_update, false)
     WHERE id = p_id RETURNING * INTO v_rec;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'NOT_FOUND'); END IF;
  ELSE
    INSERT INTO public.app_versions (platform, version_name, build_number, download_url, changelog, is_force_update)
    VALUES (v_pl, v_vn, p_build_number, v_url, v_cl, COALESCE(p_is_force_update, false))
    ON CONFLICT (platform, build_number) DO UPDATE
      SET version_name = EXCLUDED.version_name, download_url = EXCLUDED.download_url,
          changelog = EXCLUDED.changelog, is_force_update = EXCLUDED.is_force_update
    RETURNING * INTO v_rec;
  END IF;

  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'app_version_upsert', 'app_versions', v_rec.id::text,
          jsonb_build_object('platform', v_rec.platform, 'version', v_rec.version_name,
                             'build', v_rec.build_number, 'force', v_rec.is_force_update));
  RETURN jsonb_build_object('ok', true, 'id', v_rec.id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_app_version_delete_v1(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a     uuid := public.qn_admin_caller();
  v_rec public.app_versions%ROWTYPE;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  DELETE FROM public.app_versions WHERE id = p_id RETURNING * INTO v_rec;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'NOT_FOUND'); END IF;
  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'app_version_delete', 'app_versions', p_id::text,
          jsonb_build_object('platform', v_rec.platform, 'version', v_rec.version_name, 'build', v_rec.build_number));
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- ── 8) Thông báo nền tảng (platform_announcements) ───────────────────────────
CREATE OR REPLACE FUNCTION public.admin_announcements_list_v1()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  RETURN jsonb_build_object(
    'ok', true,
    'rows', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', an.id, 'title', an.title, 'body', an.body, 'severity', an.severity,
        'target_platforms', an.target_platforms, 'is_active', an.is_active,
        'starts_at', an.starts_at, 'ends_at', an.ends_at,
        'created_at', an.created_at, 'updated_at', an.updated_at,
        'author', pa.display_name
      ) ORDER BY an.is_active DESC, an.updated_at DESC)
      FROM public.platform_announcements an
      LEFT JOIN public.platform_admin_accounts pa ON pa.id = an.created_by
    ), '[]'::jsonb)
  );
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_announcement_upsert_v1(
  p_id               uuid DEFAULT NULL,
  p_title            text DEFAULT NULL,
  p_body             text DEFAULT NULL,
  p_severity         text DEFAULT 'info',
  p_target_platforms text[] DEFAULT ARRAY['web','android','ios','windows','macos'],
  p_is_active        boolean DEFAULT true,
  p_starts_at        timestamptz DEFAULT NULL,
  p_ends_at          timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a     uuid := public.qn_admin_caller();
  v_t   text := btrim(COALESCE(p_title, ''));
  v_b   text := btrim(COALESCE(p_body, ''));
  v_sev text := COALESCE(p_severity, 'info');
  v_pl  text[];
  v_id  uuid;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF char_length(v_t) < 2 OR char_length(v_t) > 120 THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_TITLE'); END IF;
  IF char_length(v_b) < 2 OR char_length(v_b) > 1000 THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_BODY'); END IF;
  IF v_sev NOT IN ('info', 'warn', 'critical') THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_SEVERITY'); END IF;
  SELECT COALESCE(array_agg(DISTINCT x), ARRAY['web','android','ios','windows','macos'])
    INTO v_pl FROM unnest(COALESCE(p_target_platforms, '{}')) x
   WHERE x IN ('web', 'android', 'ios', 'windows', 'macos');

  IF p_id IS NOT NULL THEN
    UPDATE public.platform_announcements
       SET title = v_t, body = v_b, severity = v_sev, target_platforms = v_pl,
           is_active = COALESCE(p_is_active, true), starts_at = p_starts_at, ends_at = p_ends_at,
           updated_at = now()
     WHERE id = p_id RETURNING id INTO v_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'NOT_FOUND'); END IF;
  ELSE
    INSERT INTO public.platform_announcements (title, body, severity, target_platforms, is_active, starts_at, ends_at, created_by)
    VALUES (v_t, v_b, v_sev, v_pl, COALESCE(p_is_active, true), p_starts_at, p_ends_at, a)
    RETURNING id INTO v_id;
  END IF;

  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'announcement_upsert', 'platform_announcements', v_id::text,
          jsonb_build_object('title', v_t, 'severity', v_sev, 'is_active', COALESCE(p_is_active, true)));
  RETURN jsonb_build_object('ok', true, 'id', v_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_announcement_toggle_v1(p_id uuid, p_is_active boolean)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE a uuid := public.qn_admin_caller(); v_t text;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  UPDATE public.platform_announcements SET is_active = COALESCE(p_is_active, false), updated_at = now()
   WHERE id = p_id RETURNING title INTO v_t;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'NOT_FOUND'); END IF;
  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'announcement_toggle', 'platform_announcements', p_id::text,
          jsonb_build_object('title', v_t, 'is_active', COALESCE(p_is_active, false)));
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- ── 9) Quản trị AI Boom (bộ nhớ câu mẫu, nhật ký dạy, hạn mức chi phí) ───────
CREATE OR REPLACE FUNCTION public.admin_boom_cache_upsert_v1(
  p_id        uuid DEFAULT NULL,
  p_kind      text DEFAULT 'advice',
  p_questions text[] DEFAULT '{}',
  p_answer    text DEFAULT NULL,
  p_status    text DEFAULT 'approved',
  p_note      text DEFAULT NULL,
  p_chunk_ids text[] DEFAULT '{}'
)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $fn$
DECLARE
  a         uuid := public.qn_admin_caller();
  v_author  text;
  v_kind    text := COALESCE(p_kind, 'advice');
  v_status  text := COALESCE(p_status, 'approved');
  v_ans     text := btrim(COALESCE(p_answer, ''));
  v_note    text := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_qs      text[];
  v_cids    text[];
  v_hash    text := NULL;
  v_pack    jsonb;
  v_matched int;
  v_bytes   bytea;
  v_id      uuid;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF v_kind NOT IN ('guide', 'advice') THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_KIND'); END IF;
  IF v_status NOT IN ('approved', 'retired') THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_STATUS'); END IF;
  IF char_length(v_ans) < 1 OR char_length(v_ans) > 2000 THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_ANSWER'); END IF;
  IF char_length(COALESCE(v_note, '')) > 500 THEN RETURN jsonb_build_object('ok', false, 'error', 'NOTE_TOO_LONG'); END IF;

  SELECT array_agg(q) INTO v_qs
    FROM (SELECT DISTINCT btrim(x) AS q FROM unnest(COALESCE(p_questions, '{}')) x WHERE btrim(x) <> '') s;
  IF v_qs IS NULL OR cardinality(v_qs) < 1 OR cardinality(v_qs) > 30 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_QUESTIONS');
  END IF;

  IF v_kind = 'guide' THEN
    SELECT array_agg(x ORDER BY ord) INTO v_cids
      FROM (SELECT btrim(val) AS x, min(ord) AS ord
              FROM unnest(COALESCE(p_chunk_ids, '{}')) WITH ORDINALITY AS t(val, ord)
             WHERE btrim(val) <> ''
             GROUP BY btrim(val)) s;
    IF v_cids IS NULL OR cardinality(v_cids) = 0 THEN
      RETURN jsonb_build_object('ok', false, 'error', 'CHUNKS_REQUIRED');
    END IF;
    SELECT content INTO v_pack FROM public.boom_help_packs ORDER BY version DESC LIMIT 1;
    SELECT count(*),
           string_agg(convert_to((c->>'id') || E'\n' || COALESCE(c->>'text', ''), 'UTF8'), decode('0a000a', 'hex') ORDER BY u.ord)
      INTO v_matched, v_bytes
      FROM unnest(v_cids) WITH ORDINALITY AS u(cid, ord)
      JOIN jsonb_array_elements(COALESCE(v_pack->'chunks', '[]'::jsonb)) c ON c->>'id' = u.cid;
    IF v_matched <> cardinality(v_cids) OR v_bytes IS NULL THEN
      RETURN jsonb_build_object('ok', false, 'error', 'CHUNK_NOT_FOUND');
    END IF;
    v_hash := encode(digest(v_bytes, 'sha256'), 'hex');
  ELSE
    v_cids := '{}';
    v_hash := NULL;
  END IF;

  SELECT left(COALESCE(display_name, 'Quản trị'), 60) INTO v_author
    FROM public.platform_admin_accounts WHERE id = a;

  IF p_id IS NOT NULL THEN
    UPDATE public.boom_answer_cache
       SET kind = v_kind, questions = v_qs, chunk_ids = v_cids, chunk_hash = v_hash,
           answer = v_ans, status = v_status, note = v_note, updated_at = now()
     WHERE id = p_id RETURNING id INTO v_id;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'error', 'NOT_FOUND'); END IF;
  ELSE
    INSERT INTO public.boom_answer_cache (kind, questions, chunk_ids, chunk_hash, answer, status, approved_by, note)
    VALUES (v_kind, v_qs, v_cids, v_hash, v_ans, v_status, v_author, v_note)
    RETURNING id INTO v_id;
  END IF;

  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'boom_cache_upsert', 'boom_answer_cache', v_id::text,
          jsonb_build_object('kind', v_kind, 'status', v_status, 'q_count', cardinality(v_qs)));
  RETURN jsonb_build_object('ok', true, 'id', v_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_boom_changelog_add_v1(
  p_version text DEFAULT NULL,
  p_title   text DEFAULT NULL,
  p_detail  text DEFAULT NULL,
  p_checks  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  a     uuid := public.qn_admin_caller();
  v_t   text := btrim(COALESCE(p_title, ''));
  v_ver text := NULLIF(btrim(COALESCE(p_version, '')), '');
  v_det text := NULLIF(btrim(COALESCE(p_detail, '')), '');
  v_chk text := NULLIF(btrim(COALESCE(p_checks, '')), '');
  v_id  bigint;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF char_length(v_t) < 2 OR char_length(v_t) > 200 THEN RETURN jsonb_build_object('ok', false, 'error', 'BAD_TITLE'); END IF;
  INSERT INTO public.boom_changelog (applied_at, version, title, detail, checks)
  VALUES (now(), left(v_ver, 60), v_t, left(v_det, 1000), left(v_chk, 200))
  RETURNING id INTO v_id;
  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'boom_changelog_add', 'boom_changelog', v_id::text,
          jsonb_build_object('version', v_ver, 'title', v_t));
  RETURN jsonb_build_object('ok', true, 'id', v_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_boom_quotas_v1(p_days int DEFAULT 30)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_days   int := LEAST(GREATEST(COALESCE(p_days, 30), 1), 90);
  v_day_ts timestamptz := date_trunc('day', now() AT TIME ZONE 'Asia/Ho_Chi_Minh') AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_mon_ts timestamptz := date_trunc('month', now() AT TIME ZONE 'Asia/Ho_Chi_Minh') AT TIME ZONE 'Asia/Ho_Chi_Minh';
  v_mem_st int := 0;
  r        jsonb;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF to_regclass('public.boom_quan_ho_so') IS NOT NULL THEN
    EXECUTE 'SELECT count(*) FROM public.boom_quan_ho_so WHERE NOT COALESCE(tat, false)' INTO v_mem_st;
  END IF;
  WITH agg AS (
    SELECT l.store_id,
           count(*) FILTER (WHERE l.created_at >= v_day_ts) AS turns_today,
           COALESCE(round(sum(l.cost_usd) FILTER (WHERE l.created_at >= v_day_ts), 4), 0) AS cost_today_usd,
           count(*) FILTER (WHERE l.created_at >= v_mon_ts) AS turns_month,
           COALESCE(round(sum(l.cost_usd) FILTER (WHERE l.created_at >= v_mon_ts), 4), 0) AS cost_month_usd,
           count(*) FILTER (WHERE l.created_at > now() - make_interval(days => v_days)) AS turns_range,
           COALESCE(round(sum(l.cost_usd) FILTER (WHERE l.created_at > now() - make_interval(days => v_days)), 4), 0) AS cost_range_usd,
           count(*) FILTER (WHERE l.status = 'budget' AND l.created_at > now() - make_interval(days => v_days)) AS budget_hits
      FROM public.boom_qa_log l
     WHERE l.created_at >= LEAST(v_mon_ts, now() - make_interval(days => v_days))
     GROUP BY l.store_id
  )
  SELECT jsonb_build_object(
    'ok', true,
    'days', v_days,
    'global_today_usd', COALESCE((SELECT round(sum(cost_usd), 4) FROM public.boom_qa_log WHERE created_at >= v_day_ts), 0),
    'global_month_usd', COALESCE((SELECT round(sum(cost_usd), 4) FROM public.boom_qa_log WHERE created_at >= v_mon_ts), 0),
    'global_month_turns', (SELECT count(*) FROM public.boom_qa_log WHERE created_at >= v_mon_ts),
    'memory_stores', v_mem_st,
    'stores', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.cost_month_usd DESC, t.turns_month DESC)
        FROM (
          SELECT a.store_id, st.name AS store_name, st.store_code,
                 a.turns_today, a.cost_today_usd, a.turns_month, a.cost_month_usd,
                 a.turns_range, a.cost_range_usd, a.budget_hits
            FROM agg a JOIN public.stores st ON st.id = a.store_id
           ORDER BY a.cost_month_usd DESC, a.turns_month DESC
           LIMIT 25
        ) t
    ), '[]'::jsonb)
  ) INTO r;
  RETURN r;
END
$fn$;

-- ── 10) Hệ thống, Đội ngũ quản trị, Audit tổng hợp & Đổi mật khẩu cá nhân ───
CREATE OR REPLACE FUNCTION public.admin_system_overview_v1()
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_qr_locked jsonb := '[]'::jsonb;
  v_has_qrl   boolean;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;

  IF to_regclass('public.qr_channels') IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = 'qr_channels' AND column_name = 'locked_at'
    ) INTO v_has_qrl;
    IF v_has_qrl THEN
      EXECUTE $q$
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
          'store_id', q.store_id, 'store_name', st.name, 'store_code', st.store_code,
          'type', q.type, 'locked_at', q.locked_at, 'locked_reason', q.locked_reason
        ) ORDER BY q.locked_at DESC), '[]'::jsonb)
        FROM public.qr_channels q JOIN public.stores st ON st.id = q.store_id
        WHERE q.locked_at IS NOT NULL
      $q$ INTO v_qr_locked;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'ok', true,
    'admins', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', id, 'username', username, 'display_name', display_name,
        'disabled', disabled, 'last_login_at', last_login_at,
        'created_at', created_at, 'updated_at', updated_at
      ) ORDER BY disabled, created_at)
      FROM public.platform_admin_accounts
    ), '[]'::jsonb),
    'qr_locked', v_qr_locked
  );
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_audit_feed_v1(
  p_kind   text DEFAULT 'all',
  p_limit  int DEFAULT 50,
  p_offset int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_kind text := COALESCE(p_kind, 'all');
  v_lim  int := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
  v_off  bigint := GREATEST(COALESCE(p_offset, 0), 0);
  r      jsonb;
BEGIN
  IF public.qn_admin_caller() IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF v_kind NOT IN ('all', 'store', 'support', 'platform') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'BAD_KIND');
  END IF;

  WITH feed AS (
    SELECT 'store'::text AS kind, c.created_at,
           CASE WHEN c.action = 'self_extend' THEN COALESCE(ua.display_name, 'Chủ quán') ELSE COALESCE(pa.display_name, 'Hệ thống') END AS actor,
           c.action,
           st.name AS target_name, st.id::text AS target_id,
           COALESCE(c.note, '') AS note,
           jsonb_build_object('before', c.before, 'after', c.after, 'amount_vnd', c.amount_vnd) AS meta
      FROM public.admin_store_actions c
      LEFT JOIN public.stores st ON st.id = c.store_id
      LEFT JOIN public.platform_admin_accounts pa ON pa.id = c.admin_id
      LEFT JOIN public.user_accounts ua ON ua.id = c.admin_id AND c.action = 'self_extend'
     WHERE v_kind IN ('all', 'store')

    UNION ALL

    SELECT 'support'::text AS kind, sa.created_at,
           CASE WHEN sa.admin_id IS NOT NULL THEN COALESCE(pa.display_name, 'Quản trị')
                ELSE COALESCE(u_act.display_name || ' (chủ quán)', 'Hệ thống') END AS actor,
           sa.action,
           COALESCE(u_tgt.display_name, u_tgt.phone, 'Tài khoản') AS target_name, sa.target_user::text AS target_id,
           COALESCE(sa.reason, '') AS note,
           jsonb_build_object('by_admin', sa.admin_id IS NOT NULL) AS meta
      FROM public.support_actions sa
      LEFT JOIN public.platform_admin_accounts pa ON pa.id = sa.admin_id
      LEFT JOIN public.user_accounts u_act ON u_act.id = sa.actor_user
      LEFT JOIN public.user_accounts u_tgt ON u_tgt.id = sa.target_user
     WHERE v_kind IN ('all', 'support')

    UNION ALL

    SELECT 'platform'::text AS kind, paud.created_at,
           COALESCE(pa.display_name, 'Quản trị') AS actor,
           paud.action,
           COALESCE(paud.target_type, 'platform') AS target_name, COALESCE(paud.target_id, '') AS target_id,
           ''::text AS note,
           paud.detail AS meta
      FROM public.platform_admin_audit paud
      LEFT JOIN public.platform_admin_accounts pa ON pa.id = paud.admin_id
     WHERE v_kind IN ('all', 'platform')
  ), page AS (
    SELECT f.*, row_number() OVER (ORDER BY f.created_at DESC, f.action, f.target_id) AS rn FROM feed f
  )
  SELECT jsonb_build_object(
    'ok', true,
    'total', (SELECT count(*) FROM feed),
    'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x) - 'rn' ORDER BY x.rn)
                        FROM (SELECT * FROM page WHERE rn > v_off AND rn <= v_off + v_lim) x), '[]'::jsonb)
  ) INTO r;
  RETURN r;
END
$fn$;

CREATE OR REPLACE FUNCTION public.admin_change_my_password_v1(p_old_password text, p_new_password text)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $fn$
DECLARE
  a   uuid := public.qn_admin_caller();
  rec public.platform_admin_accounts%ROWTYPE;
BEGIN
  IF a IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN'); END IF;
  IF length(COALESCE(p_new_password, '')) < 10 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'PASSWORD_TOO_SHORT');
  END IF;
  IF COALESCE(p_new_password, '') = COALESCE(p_old_password, '') THEN
    RETURN jsonb_build_object('ok', false, 'error', 'PASSWORD_UNCHANGED');
  END IF;
  SELECT * INTO rec FROM public.platform_admin_accounts WHERE id = a FOR UPDATE;
  IF NOT FOUND OR rec.disabled OR rec.password_hash IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'error', 'FORBIDDEN');
  END IF;
  IF crypt(COALESCE(p_old_password, ''), rec.password_hash) <> rec.password_hash THEN
    RETURN jsonb_build_object('ok', false, 'error', 'WRONG_PASSWORD');
  END IF;
  -- updated_at đổi → toàn bộ vé JWT cũ tự động hết hiệu lực theo qn_admin_caller()
  UPDATE public.platform_admin_accounts
     SET password_hash = crypt(p_new_password, gen_salt('bf', 12)),
         updated_at = now()
   WHERE id = a;
  INSERT INTO public.platform_admin_audit (admin_id, action, target_type, target_id, detail)
  VALUES (a, 'admin_password_change', 'platform_admin_accounts', a::text, '{}'::jsonb);
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- ── 11) Cấp quyền CHỈ cho qn_admin & tự kiểm tra bảo mật ─────────────────────
REVOKE ALL ON FUNCTION
  public.admin_store_list_v3(text, text, text, text, boolean, int, int, text, text, uuid),
  public.admin_store_detail_v2(uuid),
  public.admin_stores_bulk_test_v1(uuid[], boolean),
  public.admin_stores_bulk_extend_trial_v1(uuid[], int, text),
  public.admin_error_drilldown_v1(text, boolean, int),
  public.admin_owners_list_v1(text, boolean, boolean, int, int),
  public.admin_app_versions_list_v1(),
  public.admin_app_version_upsert_v1(uuid, text, text, int, text, text, boolean),
  public.admin_app_version_delete_v1(uuid),
  public.admin_announcements_list_v1(),
  public.admin_announcement_upsert_v1(uuid, text, text, text, text[], boolean, timestamptz, timestamptz),
  public.admin_announcement_toggle_v1(uuid, boolean),
  public.admin_boom_cache_upsert_v1(uuid, text, text[], text, text, text, text[]),
  public.admin_boom_changelog_add_v1(text, text, text, text),
  public.admin_boom_quotas_v1(int),
  public.admin_system_overview_v1(),
  public.admin_audit_feed_v1(text, int, int),
  public.admin_change_my_password_v1(text, text)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
  public.admin_store_list_v3(text, text, text, text, boolean, int, int, text, text, uuid),
  public.admin_store_detail_v2(uuid),
  public.admin_stores_bulk_test_v1(uuid[], boolean),
  public.admin_stores_bulk_extend_trial_v1(uuid[], int, text),
  public.admin_error_drilldown_v1(text, boolean, int),
  public.admin_owners_list_v1(text, boolean, boolean, int, int),
  public.admin_app_versions_list_v1(),
  public.admin_app_version_upsert_v1(uuid, text, text, int, text, text, boolean),
  public.admin_app_version_delete_v1(uuid),
  public.admin_announcements_list_v1(),
  public.admin_announcement_upsert_v1(uuid, text, text, text, text[], boolean, timestamptz, timestamptz),
  public.admin_announcement_toggle_v1(uuid, boolean),
  public.admin_boom_cache_upsert_v1(uuid, text, text[], text, text, text, text[]),
  public.admin_boom_changelog_add_v1(text, text, text, text),
  public.admin_boom_quotas_v1(int),
  public.admin_system_overview_v1(),
  public.admin_audit_feed_v1(text, int, int),
  public.admin_change_my_password_v1(text, text)
TO qn_admin;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.admin_store_list_v3(text,text,text,text,boolean,int,int,text,text,uuid)',
    'public.admin_store_detail_v2(uuid)',
    'public.admin_stores_bulk_test_v1(uuid[],boolean)',
    'public.admin_stores_bulk_extend_trial_v1(uuid[],int,text)',
    'public.admin_error_drilldown_v1(text,boolean,int)',
    'public.admin_owners_list_v1(text,boolean,boolean,int,int)',
    'public.admin_app_versions_list_v1()',
    'public.admin_app_version_upsert_v1(uuid,text,text,int,text,text,boolean)',
    'public.admin_app_version_delete_v1(uuid)',
    'public.admin_announcements_list_v1()',
    'public.admin_announcement_upsert_v1(uuid,text,text,text,text[],boolean,timestamptz,timestamptz)',
    'public.admin_announcement_toggle_v1(uuid,boolean)',
    'public.admin_boom_cache_upsert_v1(uuid,text,text[],text,text,text,text[])',
    'public.admin_boom_changelog_add_v1(text,text,text,text)',
    'public.admin_boom_quotas_v1(int)',
    'public.admin_system_overview_v1()',
    'public.admin_audit_feed_v1(text,int,int)',
    'public.admin_change_my_password_v1(text,text)'
  ] LOOP
    IF has_function_privilege('anon', f, 'execute')
       OR has_function_privilege('authenticated', f, 'execute')
       OR NOT has_function_privilege('qn_admin', f, 'execute') THEN
      RAISE EXCEPTION 'ADMIN NANG CAP: quyền % không đúng thiết kế', f;
    END IF;
  END LOOP;
  IF has_table_privilege('anon', 'public.platform_announcements', 'select')
     OR has_table_privilege('authenticated', 'public.platform_announcements', 'select')
     OR has_table_privilege('qn_admin', 'public.platform_announcements', 'select')
     OR has_table_privilege('anon', 'public.platform_admin_audit', 'select')
     OR has_table_privilege('authenticated', 'public.platform_admin_audit', 'select')
     OR has_table_privilege('qn_admin', 'public.platform_admin_audit', 'select') THEN
    RAISE EXCEPTION 'ADMIN NANG CAP: quyền bảng mới không đúng thiết kế';
  END IF;
END $$;

COMMIT;
NOTIFY pgrst, 'reload schema';
