-- =============================================================================
-- ROLLBACK — 20261213_kho_chuyen_nghiep_nang_cap_v1
-- Chỉ gỡ các RPC mới (giữ nguyên dữ liệu lịch sử & cột additive để không mất dữ liệu)
-- =============================================================================
SET search_path = public, extensions, pg_catalog, pg_temp;

DROP FUNCTION IF EXISTS public.kho_pro_transfer_stock_v1(uuid, jsonb, text);
DROP FUNCTION IF EXISTS public.kho_pro_expiring_batches_v1(integer);
DROP FUNCTION IF EXISTS public.kho_pro_menu_engineering_v1(timestamptz, timestamptz);
DROP FUNCTION IF EXISTS public.kho_pro_variance_report_v1(timestamptz, timestamptz);
DROP FUNCTION IF EXISTS public.reverse_production_order_v1(uuid, text);
DROP FUNCTION IF EXISTS public.confirm_stock_count_v2(uuid, text);
DROP FUNCTION IF EXISTS public.complete_production_order_v2(uuid, numeric);

NOTIFY pgrst, 'reload schema';
