-- Chặn xoá hàng loạt module (app_settings.key = 'module_config_v2') từ app — kể cả tài khoản Chủ quán.
--
-- Lý do (KAY 11/11 08:42): iPhone Chủ quán (iOS 1.0.6+23) đọc cấu hình ra RỖNG vì RLS lọc theo
-- header của từng lệnh, rồi tự ghi 4 module mặc định đè 15 module thật. Khoá "chỉ Chủ quán" (22/10)
-- không chặn vì người ghi đúng là Chủ quán. Bản app cũ còn nằm trên máy nên phải chặn ở máy chủ.
--
-- Quy tắc thêm (chỉ với anon/authenticated; vai quản trị vẫn được mọi thứ):
--  • Một lần UPDATE không được bỏ quá 1 module. App chỉ tắt từng module một (deactivate);
--    "Sửa → Xong" chỉ sắp xếp. Bớt ≥ 2 cùng lúc = ghi đè nhầm → từ chối.
--  • Giá trị mới phải là mảng JSON chuỗi.
--  • Không xoá dòng này từ app (không có luồng nào cần).
-- Phần còn lại giữ nguyên 20261022_khoa_module_config_chi_chu_quan.sql.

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
  v_old      jsonb;
  v_new      jsonb;
  v_removed  int := 0;
BEGIN
  -- Vai quản trị (migration, service_role, công cụ nội bộ): không chặn.
  IF v_role NOT IN ('anon', 'authenticated') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'MODULE_CONFIG_NO_DELETE: khong xoa cau hinh module tu app'
      USING ERRCODE = '42501';
  END IF;

  BEGIN
    v_new := NEW.value::jsonb;
  EXCEPTION WHEN OTHERS THEN v_new := NULL;
  END;
  IF v_new IS NULL OR jsonb_typeof(v_new) <> 'array'
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_new) e WHERE jsonb_typeof(e) <> 'string') THEN
    RAISE EXCEPTION 'MODULE_CONFIG_BAD_VALUE: cau hinh module phai la mang ma module'
      USING ERRCODE = '22023';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    BEGIN
      v_old := OLD.value::jsonb;
    EXCEPTION WHEN OTHERS THEN v_old := NULL;   -- dòng cũ hỏng: cho sửa lại
    END;
    IF v_old IS NOT NULL AND jsonb_typeof(v_old) = 'array' THEN
      SELECT count(DISTINCT o.id) INTO v_removed
        FROM jsonb_array_elements_text(v_old) AS o(id)
       WHERE NOT (v_new ? o.id);
      IF v_removed >= 2 THEN
        RAISE EXCEPTION 'MODULE_CONFIG_MASS_REMOVE: mot lan chi duoc tat 1 module (dang bo %)', v_removed
          USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  v_store := NEW.store_id;
  v_uid   := public.qn_caller_id();

  IF v_uid IS NOT NULL THEN
    v_is_owner :=
      EXISTS (SELECT 1 FROM public.store_members
              WHERE store_id = v_store AND user_id = v_uid AND is_owner)
      OR EXISTS (SELECT 1 FROM public.stores WHERE id = v_store AND owner_user_id = v_uid);
  END IF;

  IF v_is_owner THEN
    RETURN NEW;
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
