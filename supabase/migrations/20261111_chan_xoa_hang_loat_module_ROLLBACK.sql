-- Hoàn tác 20261111_chan_xoa_hang_loat_module.sql: trả hàm chặn về bản 22/10 (chỉ Chủ quán).

CREATE OR REPLACE FUNCTION public.qn_guard_module_config()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_role     text := COALESCE(current_setting('role', true), '');
  v_store    uuid;
  v_uid      uuid;
  v_is_owner boolean := false;
BEGIN
  -- Vai quản trị (migration, service_role, công cụ nội bộ): không chặn.
  IF v_role NOT IN ('anon', 'authenticated') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  v_store := CASE WHEN TG_OP = 'DELETE' THEN OLD.store_id ELSE NEW.store_id END;
  v_uid   := public.qn_caller_id();

  IF v_uid IS NOT NULL THEN
    v_is_owner :=
      EXISTS (SELECT 1 FROM public.store_members
              WHERE store_id = v_store AND user_id = v_uid AND is_owner)
      OR EXISTS (SELECT 1 FROM public.stores WHERE id = v_store AND owner_user_id = v_uid);
  END IF;

  IF v_is_owner THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  -- Quán chưa có dòng này (tạo quán mới gieo mặc định): cho tạo. Upsert lên dòng đã có sẽ rơi xuống nhánh chặn.
  IF TG_OP = 'INSERT' AND v_uid IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM public.app_settings WHERE store_id = v_store AND key = 'module_config_v2') THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'MODULE_CONFIG_OWNER_ONLY: chi Chu quan duoc thay doi cau hinh module'
    USING ERRCODE = '42501';
END
$function$;

REVOKE ALL ON FUNCTION public.qn_guard_module_config() FROM PUBLIC;
