-- ============================================================================
-- HOÀN TÁC: 20261211_admin_nang_cap_v1.sql
-- Gỡ toàn bộ hàm và bảng mới của đợt nâng cấp /admin; giữ nguyên 100% các hàm cũ.
-- ============================================================================
BEGIN;
SET LOCAL lock_timeout = '5s';

DROP FUNCTION IF EXISTS public.admin_store_list_v3(text, text, text, text, boolean, int, int, text, text, uuid);
DROP FUNCTION IF EXISTS public.admin_store_detail_v2(uuid);
DROP FUNCTION IF EXISTS public.admin_stores_bulk_test_v1(uuid[], boolean);
DROP FUNCTION IF EXISTS public.admin_stores_bulk_extend_trial_v1(uuid[], int, text);
DROP FUNCTION IF EXISTS public.admin_error_drilldown_v1(text, boolean, int);
DROP FUNCTION IF EXISTS public.admin_owners_list_v1(text, boolean, boolean, int, int);
DROP FUNCTION IF EXISTS public.admin_app_versions_list_v1();
DROP FUNCTION IF EXISTS public.admin_app_version_upsert_v1(uuid, text, text, int, text, text, boolean);
DROP FUNCTION IF EXISTS public.admin_app_version_delete_v1(uuid);
DROP FUNCTION IF EXISTS public.admin_announcements_list_v1();
DROP FUNCTION IF EXISTS public.admin_announcement_upsert_v1(uuid, text, text, text, text[], boolean, timestamptz, timestamptz);
DROP FUNCTION IF EXISTS public.admin_announcement_toggle_v1(uuid, boolean);
DROP FUNCTION IF EXISTS public.admin_boom_cache_upsert_v1(uuid, text, text[], text, text, text, text[]);
DROP FUNCTION IF EXISTS public.admin_boom_changelog_add_v1(text, text, text, text);
DROP FUNCTION IF EXISTS public.admin_boom_quotas_v1(int);
DROP FUNCTION IF EXISTS public.admin_system_overview_v1();
DROP FUNCTION IF EXISTS public.admin_audit_feed_v1(text, int, int);
DROP FUNCTION IF EXISTS public.admin_change_my_password_v1(text, text);

DROP TABLE IF EXISTS public.platform_announcements;
DROP TABLE IF EXISTS public.platform_admin_audit;

COMMIT;
NOTIFY pgrst, 'reload schema';
