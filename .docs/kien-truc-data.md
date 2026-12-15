# Quán Nhỏ POS — Kiến Trúc Data

## Kho Chuyên Nghiệp v2 — F&B COGS, Đối soát, Kiểm kê, HSD & Chuyển kho chuỗi (migration `20261213_kho_chuyen_nghiep_nang_cap_v1.sql`, ĐÃ ÁP production 13/12/2026 13:36)

- **Additive columns**: `products(par_stock, preferred_supplier_id, shelf_life_hours)`, `recipes(sop_steps jsonb, shelf_life_hours)`, `product_modifiers(recipe_multiplier, extra_ingredient_id, extra_ingredient_qty, extra_ingredient_unit)`, `stock_movements(unit_cost_snapshot, expiry_date)`, `purchase_items(expiry_date)`, `production_orders(actual_output_qty, reversed_at, reversed_by, reverse_reason, expires_at)`, `stock_counts(is_blind, total_variance_value, confirmed_by)`, `stock_count_items(unit_cost_snapshot, variance_value)`.
- **Bảng mới (bật RLS cô lập theo `store_id`)**: `stock_transfers`, `stock_transfer_items` — phiếu chuyển kho nội bộ giữa các chi nhánh cùng Chủ quán.
- **RPC máy chủ (10 hàm mới / vá surgical)**:
  - `effective_product_cost_v1(store_id, product_id)` — đọc `app_settings.kho_cost_method` (`'latest'` mặc định | `'wac'`) để chọn giá vốn nhất quán toàn hệ thống.
  - `deduct_recipe_lines_v1` & `deduct_order_item_recipe_v1` — chia đúng `serving_size`, đệ quy `sub_recipe_id` (tối đa 5 tầng, chống vòng lặp), nhân `recipe_multiplier` & trừ `extra_ingredient_*` của modifier Size/Extra, chụp `unit_cost_snapshot` vào `stock_movements` và trả tổng COGS để ghi vào `order_items.cost_price`.
  - Vá surgical giữ nguyên bảo vệ cọc v6 + topping L7/L10/Q6 cho `complete_pos_sale_v1` và `settle_ban_session_v5`.
  - `complete_production_order_v2` (nhập sản lượng thực thu `actual_output_qty`, tính giá vốn đơn vị bán thành phẩm theo thực thu, tính `expires_at` từ `shelf_life_hours`, `v1` ủy quyền sang `v2`) và `reverse_production_order_v1` (chỉ Chủ quán / Quản lý, idempotent, khôi phục tồn & ghi `production_reverse`).
  - `confirm_stock_count_v2` (chụp `unit_cost_snapshot`, `variance_value`, `total_variance_value`, `is_blind`, `confirmed_by`; `v1` ủy quyền sang `v2`) và cập nhật `record_stock_waste_v1` (chụp `unit_cost_snapshot`).
  - `kho_pro_variance_report_v1` (Actual vs Theoretical COGS, Food Cost %, phân tích hao hụt theo lý do, top nguyên liệu thất thoát, chuỗi theo ngày), `kho_pro_menu_engineering_v1` (ma trận BCG 4 nhóm Star/Plowhorse/Puzzle/Dog), `kho_pro_expiring_batches_v1` (cảnh báo HSD/FEFO từ lô nhập + mẻ SX), `kho_pro_transfer_stock_v1` (chỉ Chủ quán `OWNER_ONLY`, cộng/trừ nguyên tử hai chi nhánh, tự tạo nguyên liệu đích nếu chưa có).
- **Phân quyền chi tiết (`lib/core/services/staff_service.dart`)**: bổ sung 4 action `kho_pro.view_cost`, `kho_pro.manage_recipe`, `kho_pro.production_waste`, `kho_pro.approve_count`; mặc định ẩn giá vốn & bắt kiểm mù với vai trò thường (Bếp/Bar/Kho).
- **Test & Rollback**: `supabase/tests/kho_chuyen_nghiep_nang_cap_v1_test.sql` (10/10 PASS) + regression `topping_ban_tru_kho_v1_test.sql` (PASS), `test/modules/kho_chuyen_nghiep/kho_chuyen_nghiep_v2_test.dart`; áp `db-fix/kho_chuyen_nghiep_nang_cap_ap_dung.sh`, hoàn tác `supabase/migrations/20261213_kho_chuyen_nghiep_nang_cap_v1_ROLLBACK.sql`.

## Chỉ mục cho truy vấn POS gọi liên tục (ĐÃ áp production 28/10/2026)

- Migration `20261107_chi_muc_mon_ban_thu_chi.sql` (CONCURRENTLY, rollback ở cuối file): `ban_session_items(session_id)`, `finance_records(store_id, recorded_at DESC)`, `product_modifiers(store_id)`. Món của bàn 10,7ms → 0,1ms.
- App: ghi chú nhanh tải 1 lần cho cả quán (`storeModifiersProvider`, `productModifiersProvider` chỉ cắt theo món); `kitchenReadyStreamProvider` dùng `expand` để rời màn Bàn là dừng vòng tải phiếu bếp; realtime `kitchen_ticket_items` lọc theo `store_id`. Test `test/screens/ban_polling_leak_test.dart`.

## Bàn tính giờ (migration `20261123_ban_tinh_gio_v1.sql`, ĐÃ ÁP production 23/11/2026 14:34; phần app đã viết, chưa phát hành)

Kế hoạch và nhật ký: `.docs/ke-hoach-ban-tinh-gio.md`. Bi da, karaoke, sân: tiền giờ là MỘT dòng món của phiên bàn, gắn một món thật trong Menu (`sell_price` = giá một giờ). `settle_ban_session_v5` và các hàm báo cáo không đổi.

- Cột mới (để trống được): `ban_dining_tables.gia_gio_product_id` (trống = bàn thường), `ban_sessions.gio_bat_dau` (mốc đoạn đang tính, máy chủ đặt), `ban_session_items.gio_tu` / `gio_den` (khác NULL = dòng tiền giờ).
- App gọi: `ban_chot_gio_v1(phiên, quán)` ghi / ghi đè dòng tiền giờ của đoạn đang chạy; `ban_chuyen_ban_tinh_gio_v1(phiên, quán, bàn đích)` chuyển hoặc gộp bàn có tính giờ. Cả hai kiểm quyền bằng `verify_staff_qr_membership_v4(…, p_require_checkout => true)`.
- Trigger `qn_tinh_gio_ban_v1` / `qn_tinh_gio_phien_v1` / `qn_tinh_gio_mon_v1`: app không ghi được dòng tiền giờ, không sửa mốc, không tự đổi bàn của phiên tính giờ; phiên tính giờ chưa chốt (hoặc chốt quá 15 phút) không đóng được với MỌI vai, kể cả hàm thanh toán; huỷ bàn tính giờ mở quá 5 phút phải chốt trước; chỉ Chủ quán / Quản lý gắn giá giờ.
- Tính: theo phút làm tròn lên, tiền làm tròn lên 1.000đ. Test `supabase/tests/ban_tinh_gio_v1_test.sql`; áp / hoàn tác `db-fix/ban_tinh_gio_ap_dung.sh`.

## Giá theo khung giờ + làm tròn block (migration `20261128_gia_gio_khung_block.sql`, ĐÃ ÁP production 28/11; kế hoạch `.docs/ke-hoach-gia-gio-khung-block.md`)

Đợt 1 của `.docs/lo-trinh-tinh-gio.md`. Cài riêng từng bàn: `ban_gia_gio_cau_hinh` (bàn → `block_phut` 1/5/10/15/20/30/60, `toi_thieu_phut`, `an_han_phut`) và `ban_gia_gio_khung` (bàn, thứ 1 = T2 … 7 = CN theo ngày khung bắt đầu, từ – đến giờ VN, đến < từ = qua đêm, từ = đến = cả ngày, giá một giờ, `thu_tu` khung trên thắng). App chỉ đọc (đúng quán); ghi qua `ban_gia_gio_luu_v1(quán, mảng bàn, block, tối thiểu, ân hạn, khung jsonb)` — Chủ quán / Quản lý (`p_require_manage`), bàn đang chạy giờ thì từ chối, mặc định = xoá cài đặt. Tiền tính MỘT chỗ: `qn_tinh_gio_tinh_tien_v2` (làm tròn số phút rồi tách từng phút theo khung, tiền = ceil(Σ phút × giá / 60 / 1000) × 1000); `qn_tinh_gio_ghi_dong_v1` gọi nó, tên dòng ghi chi tiết khi nhiều giá / làm tròn. Bàn không cài gì: đúng công thức cũ (test hồi quy 2.000 lượt). Test `supabase/tests/gia_gio_khung_block_test.sql`; áp / hoàn tác `db-fix/gia_gio_khung_block_ap_dung.sh`.

## Ngày lễ trong bảng giá giờ (migration `20261128_gia_gio_ngay_le.sql`, ĐÃ ÁP production 28/11; kế hoạch `.docs/ke-hoach-ngay-le-gia-gio.md`)

Đợt 6. `ban_ngay_le` (quán, `ngay` date, `ten`): ngày lễ CỦA QUÁN, dùng chung mọi bàn; app đọc (đúng quán), ghi qua `ban_ngay_le_luu_v1(quán, thêm jsonb [{ngay, ten}], xoá date[])` — Chủ quán / Quản lý, ngày từ tuần trước tới 3 năm tới, tối đa 500 ngày. `ban_gia_gio_khung.thu` nhận thêm 8 = Ngày lễ. `qn_tinh_gio_tinh_tien_v2`: mỗi phút, nếu ngày đó (hoặc hôm trước, cho phần qua đêm) là ngày lễ thì xét khung Lễ TRƯỚC (khung Lễ luôn thắng), không khung Lễ nào chứa thì xét theo thứ như đợt 1. Không ngày lễ / không khung Lễ = đúng đợt 1. Test `supabase/tests/gia_gio_ngay_le_test.sql`; áp / hoàn tác `db-fix/gia_gio_ngay_le_ap_dung.sh`.

## Gói giờ (migration `20261128_goi_gio.sql`, ĐÃ ÁP production 28/11; kế hoạch `.docs/ke-hoach-goi-gio.md`)

Đợt 7. `ban_goi_gio` (bàn, `so_phut` 15–720, `gia`, `thu_tu`; tối đa 6 / bàn, không trùng số phút): ghi qua `ban_goi_gio_luu_v1(quán, mảng bàn, gói jsonb)` — Chủ quán / Quản lý. `ban_sessions.goi_phut`, `goi_gia`: gói của ĐOẠN đang tính, chép giá lúc chọn; trigger `qn_tinh_gio_goi_khoa` giữ nguyên khi app (anon / authenticated) ghi thẳng. `ban_chon_goi_gio_v1(quán, phiên, mã gói | null)`: chọn lần đầu cần quyền thu tiền, đổi / bỏ cần Chủ quán / Quản lý. Tiền: `qn_tinh_gio_tinh_tien_v3(…, gói phút, gói giá)` — số phút tính = max(làm tròn, gói); tiền = giá gói + ceil(Σ giá từng phút sau gói / 60 / 1000) × 1000; `v2` thành vỏ gọi v3 không gói. `qn_tinh_gio_ghi_dong_v1` đọc gói của phiên, tên dòng "chơi … · gói 2 giờ 100.000 đ + …". `ban_chuyen_ban_tinh_gio_v1`: chuyển bàn → bàn mới `goi_phut` = phần còn, `goi_gia` = 0; gộp bàn → bỏ gói ở phiên nguồn (đã chốt). Test `supabase/tests/goi_gio_test.sql`; áp / hoàn tác `db-fix/goi_gio_ap_dung.sh`.

## Tiền cọc = ví khách (migration `20261128_tien_coc_vi_khach.sql`, ĐÃ ÁP production 28/11; kế hoạch `.docs/ke-hoach-tien-coc.md`)

Đợt 4 của `.docs/lo-trinh-tinh-gio.md`. `ban_dat_truoc.customer_id`, `coc_trang_thai` (`da_thu` đang trong ví chờ trừ | `da_tru` | `trong_vi` | `quan_giu` | `da_hoan`), `coc_quy`, `coc_finance_id`, `coc_settlement_id`, `coc_khoa`; `payment_settlements.vi_da_tru`. Nhận cọc `ban_dat_truoc_nhan_coc_v1` = cộng `customers.real_balance` (không bonus) + `balance_transactions` `topup_real` + `finance_records` income đúng quỹ; xử lý cọc `ban_dat_truoc_xu_ly_coc_v1` (hoàn = phiếu chi, cần Quản lý). Thanh toán bàn `settle_ban_session_v6` gọi nguyên v5 rồi trừ ví (`spend_real`), giảm phiếu thu lúc thanh toán đúng phần ví và ghi phần ví quỹ `wallet` (Thu Chi không tính) → cọc không đếm hai lần; v5 gọi thẳng khi phiên có cọc → `COC_CAN_CAP_NHAT_APP`. App: `BanRepository.settleBanSession` gọi v6, máy chủ chưa có v6 thì về v5 (chưa ghi gì); màn Thu tiền đọc cọc bằng `DatTruocRepository.docCocCuaPhien` (chép `qn_coc_cua_phien_v1`), số trả bằng ví `tienTraBangVi` (chép v6). Test `supabase/tests/tien_coc_vi_khach_test.sql`, `test/modules/tinh_gio/tien_coc_test.dart`; áp / hoàn tác `db-fix/tien_coc_vi_khach_ap_dung.sh`.

## Lịch cố định (migration `20261128_dat_truoc_lich_co_dinh.sql`, ĐÃ ÁP production 28/11; kế hoạch `.docs/ke-hoach-lich-co-dinh.md`)

Đợt 3 của `.docs/lo-trinh-tinh-gio.md`. Cột `ban_dat_truoc.chuoi_id` (null = lượt lẻ). `ban_dat_truoc_lap_v1(quán, bàn, tên, sđt, giờ buổi đầu, số phút, thứ[], đến ngày, ghi chú, cọc, bỏ qua trùng)`: sinh buổi theo giờ đồng hồ VN, bỏ buổi đã qua, khoá theo bàn, kiểm trùng mọi buổi; trùng mà chưa cho bỏ qua thì không ghi gì và trả danh sách; tối đa 120 buổi / 366 ngày, buổi 15 phút – 24 giờ. `ban_dat_truoc_huy_chuoi_v1(quán, chuỗi, từ lúc)` huỷ buổi `da_dat` của chuỗi từ mốc. Quyền như hàm đặt cũ (`p_require_checkout`). Test `supabase/tests/dat_truoc_lich_co_dinh_test.sql`; áp / hoàn tác `db-fix/dat_truoc_lich_co_dinh_ap_dung.sh`.

## Sửa sau QC tính giờ 28/11 (4 migration, ĐÃ ÁP production 28/11; nhật ký `.docs/lo-trinh-tinh-gio.md`)

- `20261128_dat_truoc_lap_where_true.sql` (18:44): `ban_dat_truoc_lap_v1` xoá bảng tạm `_qn_buoi` bằng `DELETE … WHERE true` (PostgREST bật safeupdate chặn DELETE không WHERE). Không có tệp hoàn tác riêng: hoàn tác = chạy lại bản trong `20261128_dat_truoc_lich_co_dinh.sql` (có lỗi). Test SQL phải `LOAD 'safeupdate';`.
- `20261128_tinh_gio_qc_sua.sql` (19:10): `ban_dat_truoc_xu_ly_coc_v1` xử lý được cọc của lượt `da_nhan` khi phiên đã đóng không trừ (gộp / huỷ bàn); `settle_ban_session_v6` bỏ qua khách lượt đặt đã xoá; `ban_chon_goi_gio_v1` đổi gói sau khi đã chốt thì chốt lại dòng tiền giờ qua `qn_tinh_gio_ghi_lai_neu_da_chot_v1`.
- `20261128_gop_ban_mang_coc.sql` (19:33): `ban_chuyen_ban_tinh_gio_v1` nhánh gộp gắn lượt đặt đã nhận còn cọc sang phiên đích (trả `coc_mang`); bàn đích có cọc của khách khác thì không mang.
- `20261128_goi_con_lai_bo_toi_thieu.sql` (19:45): `qn_tinh_gio_tinh_tien_v3` phần gói còn lại sau chuyển bàn (`goi_gia = 0`) không áp "chơi tối thiểu"; app chép trong `gia_gio.dart`.
- Gắn khách cho lượt đặt: `ban_dat_truoc_gan_khach_v1(quán, lượt, khách)` (trong `20261128_tien_coc_vi_khach.sql`) gắn cả các buổi còn chờ của lịch cố định; lượt đang giữ cọc (`da_thu`) thì không đổi khách. Hộp đặt (`dat_truoc_ui.dart`) đọc 40 lượt mới nhất (`DatTruocRepository.docGanDay`) để gợi ý khách quen (`khachQuenTu`), chỉ đọc.

## Đặt trước (migration `20261124_ban_dat_truoc_v1.sql`, ĐÃ ÁP production 24/11/2026 12:48; phần app đã viết, chưa phát hành)

Giai đoạn 3 của `.docs/ke-hoach-ban-tinh-gio.md`. Bảng `ban_dat_truoc` (quán, bàn, tên khách, số điện thoại, giờ từ – đến, trạng thái `da_dat` / `da_nhan` / `huy` / `khong_den`, phiên bàn đã gắn, đã nhắc lúc nào / ai nhắc). App chỉ đọc (vai `authenticated`); ghi qua `ban_dat_truoc_luu_v1`, `ban_dat_truoc_doi_trang_thai_v1`, `ban_dat_truoc_nhan_v1`, `ban_dat_truoc_da_nhac_v1`. Không cho hai lượt còn hiệu lực trùng giờ trên một bàn (khoá theo bàn trong hàm lưu). Lượt đã nhận: chốt giờ tính tới hết khung đã đặt (`qn_tinh_gio_ghi_dong_v1` có thêm tham số `p_du_khung`). Đặt trước không tạo doanh thu; tiền vào báo cáo khi phiên bàn thanh toán như thường. Test `supabase/tests/ban_dat_truoc_v1_test.sql`; áp / hoàn tác `db-fix/ban_dat_truoc_ap_dung.sh`.

## Vòng đời phiên bàn — chặn client tự đóng (ĐÃ áp production 22/10/2026 20:27)

- `ban_sessions.status`: `open` → `closed` (thanh toán qua `settle_ban_session_v5`, bán quầy qua `complete_pos_sale_v1`, hoặc phiên nguồn rỗng khi gộp bàn) | `cancelled` (huỷ bàn có lý do + duyệt + `void_audit_logs`).
- Migration `20261022_chan_dong_phien_ban_v1.sql`: trigger `guard_ban_session_status_v1` (BEFORE UPDATE OF status / DELETE) chỉ áp vai trò `anon`/`authenticated` — client không được đặt `closed` khi còn món chưa huỷ (đếm qua `ban_session_active_item_count_v1`, SECURITY DEFINER), không mở lại/đổi phiên đã kết thúc, không đặt trạng thái lạ, không xoá phiên còn món. RPC SECURITY DEFINER không bị ảnh hưởng. `cancelled` từ client tạm vẫn cho phép (app < 1.0.5+16 đặt trước khi ghi audit).
- App: `BanRepository.closeSession` đã xoá; đóng phiên ở client chỉ còn `mergeSession` (sau khi chuyển hết món) và `runCancelSteps` (huỷ bàn).

## Checkout V5 — source đang kiểm thử, chưa deploy

Cập nhật rà soát 02/09: `finance_records.checkout_reference_id` được trigger suy ra chỉ khi reference là order/settlement cùng store; unique trên `(store_id, checkout_reference_id)` không chặn nạp ví lặp dùng customer ID. `guard_ban_item_financial_change_v5` serialize thay đổi món với khóa phiên, cấm sửa tiền/hủy sau thanh toán nhưng vẫn cho KDS cập nhật tiến độ. POS truyền `p_kitchen_session_ids`; RPC khóa các phiên, ghi liên kết order và đóng phiên cùng transaction. `reconcile_pos_sale_v1` đọc kết quả theo khóa cho pending phiên bản cũ. PostgreSQL 17.11 local đã qua gate hai database fixture; chưa đối chiếu đầy đủ schema/RLS production.

- `20260902_atomic_settlement_v5.sql` bổ sung settlement/idempotency POS và khóa giao dịch theo cửa hàng.
- `complete_pos_sale_v1` ghi order/items/finance/stock/loyalty và trừ ví trong cùng transaction. Customer được khóa `FOR UPDATE`; replay trả snapshot ví đã dùng, không trừ lại.
- `pos_idempotency_operations.wallet_real_used/wallet_bonus_used` lưu giá trị canonical; `finance_records.fund_type='wallet'` tách khỏi cash/bank. Không coi tiền ví là tiền mặt mới thu.
- `p_expected_total` đối chiếu số tiền nhân viên xác nhận trước ghi dữ liệu. Giá/điểm/voucher cuối cùng do server xác định.
- SharedPreferences có thêm khóa checkout pending (metadata phục hồi, không phải database offline). POS chưa rõ kết quả phải giữ key và không cho đổi intent.
- Cần chạy PostgreSQL runtime/concurrency gate và kiểm tra schema production trước phát hành. Xem `.docs/duplicate-bill-settlement-v5.md` và nhật ký ngày 2026-09-02.

## QR Order — quan hệ dữ liệu mục tiêu

```text
stores
  └─ qr_channels (TABLE_SHARED hoặc COUNTER, unique theo store/type)
       └─ qr_requests
            ├─ qr_request_items + edit audit
            ├─ qr_handoff_tokens (hash, one-time, expiry)
            └─ orders (đúng một order cho mỗi request)
                 ├─ TABLE → ban_sessions → ban_session_items → kitchen_tickets
                 └─ COUNTER → payment paid → kitchen_tickets
```

- TABLE request chưa biết bàn khi khách submit; `table_id`/`session_id` chỉ được ghi bởi RPC gán bàn sau atomic claim.
- TABLE checkout thanh toán toàn bộ order hợp lệ chưa thanh toán của `ban_session` nhưng không hợp nhất/xóa audit từng request/order.
- COUNTER không có `table_id`/`session_id` và phải `paid` trước kitchen dispatch.
- `store_id`, unique source key và idempotency key phải được cưỡng chế trong migration/RPC; không tin dữ liệu client.
- Bộ migration QR V3 hiện có chưa apply và còn schema per-table/device-pairing; không coi đó là schema mục tiêu.

> 📌 Đọc file này trước khi tạo module mới để hiểu luồng data toàn hệ thống.
> Cập nhật: 2026-05-02

---

## 1. TRIẾT LÝ DATA

### Nguồn sự thật duy nhất: Supabase
- **Tất cả business data** lưu trên Supabase (PostgreSQL)
- **Không dùng SQLite/Drift** cho business logic (đã xóa dần từ v13)
- **SharedPreferences** chỉ dùng cho: auth session + app settings cache
- **Offline**: Hiển thị data đã cache trong RAM (Riverpod state). Khi có mạng lại → tự sync

### Phân quyền theo Role (Per-Role Architecture)
```
Chủ quán định nghĩa ROLE (vd: "Thu ngân", "Bếp trưởng", "Phục vụ")
    → Gán danh sách MODULE được phép cho mỗi role
    → Nhân viên đăng nhập → app load modules theo role của họ
```
Không phân quyền theo thiết bị. Cùng 1 thiết bị, 2 người khác role → thấy UI khác nhau.

---

## 2. CẤU TRÚC SUPABASE — TOÀN BỘ BẢNG

### TẦNG 1: Multi-tenant Core

```sql
-- Quán (mỗi quán 1 row)
stores (
  id              uuid PK,
  store_code      text UNIQUE,      -- "QN-XXXX"
  name            text,
  plan            text,             -- free / pro
  status          text,             -- trial / active / suspended
  owner_user_id   uuid → user_accounts.id,
  trial_ends_at   timestamptz,
  created_at      timestamptz
)
```

### TẦNG 2: Auth & Phân Quyền

```sql
-- Tài khoản người dùng
user_accounts (
  id            uuid PK,
  phone         text UNIQUE,        -- +84xxxxxxxxx
  password_hash text,               -- SHA-256(phone:password:[ĐÃ XÓA — salt, xem mã nguồn])
  display_name  text,
  created_at    timestamptz
)

-- Nhân viên thuộc quán + vai trò + danh sách module & action được phép trực tiếp
staff_members (
  id         uuid PK,
  store_id   uuid → stores.id,
  name       text,
  role       text,                  -- tên vai trò gợi nhớ (vd: "Thu ngân", "Bếp")
  phone      text,
  is_active  boolean,
  modules    jsonb,                 -- ["pos","table","kitchen","log_viewer"] — Gán trực tiếp cho NV
  actions    jsonb,                 -- ["pos.cancel_bill","pos.apply_discount"] — Quyền hành động nhạy cảm
  updated_at timestamptz
)

store_members (
  id         uuid PK,
  user_id    uuid → user_accounts.id,
  store_id   uuid → stores.id,
  role       text,                  -- owner/manager/cashier/...
  is_owner   boolean,
  modules    jsonb,                 -- Mirror từ staff_members.modules
  actions    jsonb,                 -- Mirror từ staff_members.actions
  created_at timestamptz,
  UNIQUE(user_id, store_id)
)

-- ⚠️ Cập nhật kiến trúc 2026-07-28: Không còn phụ thuộc vào bảng store_roles để cấp quyền nữa.
-- Danh sách modules & actions được lưu trực tiếp vào từng Nhân viên (staff_members.modules).

-- 🔒 Khóa ghi phân quyền (22/10/2026, ĐÃ ÁP production): migration 20261022_khoa_ghi_phan_quyen_v1.sql
--   Trigger BEFORE (SECURITY INVOKER) chỉ áp khi current_user = anon/authenticated:
--   • store_roles  : chỉ Chủ quán/Quản lý (qn_is_manager) được ghi.
--   • staff_members: Chủ toàn quyền; Quản lý không gán/nâng owner·manager, không sửa/xóa Chủ·Quản lý khác;
--                    người thường chỉ ghi dòng CỦA MÌNH, máy chủ ép role = store_members.role và giữ nguyên
--                    modules/hourly_rate/pin_hash/is_active, không được xóa.
--   RPC SECURITY DEFINER, service_role, admin không bị ảnh hưởng. Test: supabase/tests/khoa_ghi_phan_quyen_v1_test.sql (24 kiểm tra).
--   Hoàn tác: 20261022_khoa_ghi_phan_quyen_v1_ROLLBACK.sql. Nguồn sự thật quyền thật vẫn là store_members (RLS qn_is_manager).
```

### TẦNG 3: Sản Phẩm & Khách Hàng (Core Data)

```sql
-- Sản phẩm / Nguyên liệu dùng chung toàn app
products (
  id           uuid PK,
  store_id     uuid → stores.id,
  name         text,
  sku          text,
  category     text,               -- nhóm hiển thị trên POS
  unit         text,               -- "ly", "cái", "kg"
  product_type text,               -- "finished" | "ingredient"
  stock_qty    numeric,
  min_stock    numeric,
  sell_price   numeric,
  cost_price   numeric,
  image_url    text,               -- URL Supabase Storage
  station_code text,               -- "nong" | "nuoc" — khu bếp mặc định
  is_available boolean,
  is_active    boolean,
  is_deleted   boolean,
  created_at   timestamptz,
  updated_at   timestamptz
)

-- Tùy chọn sản phẩm (Modifier)
product_modifiers (
  id           uuid PK,
  store_id     uuid → stores.id,
  product_id   uuid → products.id,
  group_name   text,               -- "Thêm nguyên liệu" | "Mức độ"
  name         text,               -- "Thêm trứng", "Ít rau"
  price_adjust numeric,            -- 0 = miễn phí, 5000 = +5.000đ
  sort_order   int,
  is_active    boolean,
  created_at   timestamptz
)

-- Công thức nguyên liệu (Kho chuyên nghiệp)
recipes (
  id          uuid PK,
  store_id    uuid → stores.id,
  product_id  uuid → products.id, -- món thành phẩm
  is_active   boolean,
  note        text
)

recipe_items (
  id            uuid PK,
  recipe_id     uuid → recipes.id,
  ingredient_id uuid → products.id,
  quantity      numeric,
  unit          text
)

-- Khách hàng thân thiết
customers (
  id          uuid PK,
  store_id    uuid → stores.id,
  name        text,
  phone       text,
  email       text,
  birthday    date,
  loyalty_pts numeric,
  total_spent numeric,
  visit_count int,
  note        text,
  is_deleted  boolean,
  created_at  timestamptz,
  updated_at  timestamptz
)
```

### TẦNG 4: Bán Hàng (POS)

```sql
-- Đơn hàng
orders (
  id             uuid PK,
  store_id       uuid → stores.id,
  order_number   text UNIQUE,       -- "QN-20260419-001"
  customer_id    uuid → customers.id,
  customer_name  text,              -- SNAPSHOT
  subtotal       numeric,
  discount       numeric,
  tax            numeric,
  total_amount   numeric,
  payment_method text,              -- cash/transfer/momo/vnpay/card
  loyalty_pts_earned numeric,
  loyalty_pts_used   numeric,
  status         text,              -- completed/cancelled/refunded
  source_type    text,              -- "ban" | "qr" | null (direct POS)
  source_id      uuid,              -- UUID của ban_session nếu có
  staff_id       uuid → store_members.id,
  note           text,
  receipt_printed boolean,
  created_at     timestamptz
)

-- Chi tiết món trong đơn
order_items (
  id           uuid PK,
  store_id     uuid → stores.id,
  order_id     uuid → orders.id,
  product_id   uuid → products.id,
  product_name text,               -- SNAPSHOT tên lúc bán
  quantity     numeric,
  unit_price   numeric,            -- SNAPSHOT giá lúc bán
  cost_price   numeric,            -- SNAPSHOT giá vốn
  subtotal     numeric
)
```

### TẦNG 5: Quản Lý Bàn

```sql
-- Khu vực trong quán
ban_zones (
  id           uuid PK,
  store_id     uuid → stores.id,
  name         text,               -- "Trong nhà", "Ngoài trời", "Tầng 2"
  color        text,
  icon_code    int,                -- codePoint của IconData Flutter
  sort_order   int,
  is_active    boolean,
  canvas_x     numeric,            -- vị trí khung khu vực trên sơ đồ
  canvas_y     numeric,
  canvas_width numeric,
  canvas_height numeric,
  created_at   timestamptz
)

-- Bàn ăn
ban_dining_tables (
  id           uuid PK,
  store_id     uuid → stores.id,
  zone_id      uuid → ban_zones.id,
  name         text,               -- "Bàn 1", "Bàn VIP"
  capacity     int,
  pos_x        numeric,            -- vị trí tự do trên canvas
  pos_y        numeric,
  shape        text,               -- "rect" | "round" | "square"
  table_width  numeric,
  table_height numeric,
  qr_token     text,               -- self-order (tương lai)
  sort_order   int,
  is_active    boolean,
  created_at   timestamptz
)

-- Phiên bàn (từ lúc khách ngồi → tính tiền xong)
ban_sessions (
  id           uuid PK,
  store_id     uuid → stores.id,
  table_id     uuid → ban_dining_tables.id,
  status       text,               -- "open" | "paid" | "cancelled"
  guest_count  int,
  staff_id     uuid → store_members.id,
  pos_order_id uuid → orders.id,  -- liên kết khi checkout
  note         text,
  opened_at    timestamptz,
  closed_at    timestamptz
)

-- Món đã gọi trong phiên
ban_session_items (
  id             uuid PK,
  store_id       uuid → stores.id,
  session_id     uuid → ban_sessions.id,
  product_id     uuid → products.id,
  product_name   text,             -- SNAPSHOT
  unit_price     numeric,          -- SNAPSHOT
  quantity       numeric,
  subtotal       numeric,
  note           text,
  added_by       text,             -- tên nhân viên gọi món
  kitchen_status text,             -- "chua_gui"|"da_gui"|"dang_lam"|"xong"|"huy"
  added_at       timestamptz
)
-- ⚠️ Bật Realtime: ALTER PUBLICATION supabase_realtime ADD TABLE ban_session_items;
```

### TẦNG 6: Bếp (Kitchen)

```sql
-- Khu bếp (Bếp nóng / Bar nước / Bếp lạnh)
kitchen_stations (
  id         uuid PK,
  store_id   uuid → stores.id,
  name       text,
  color      text,
  sort_order int,
  is_active  boolean,
  created_at timestamptz
)

-- Phiếu bếp (mỗi lần bấm "Gửi bếp" = 1 phiếu)
kitchen_tickets (
  id          uuid PK,
  store_id    uuid → stores.id,
  session_id  uuid → ban_sessions.id,
  table_label text,               -- SNAPSHOT "Bàn 1"
  zone_label  text,               -- SNAPSHOT "Trong nhà"
  round       int,                -- đợt 1, 2, 3... (gọi thêm)
  station_id  uuid → kitchen_stations.id,
  status      text,               -- "cho"|"dang_lam"|"xong"|"huy"
  sent_at     timestamptz,
  started_at  timestamptz,
  done_at     timestamptz
)
-- ⚠️ Bật Realtime: ALTER PUBLICATION supabase_realtime ADD TABLE kitchen_tickets;

-- Chi tiết từng món trong phiếu bếp
kitchen_ticket_items (
  id              uuid PK,
  store_id        uuid → stores.id,
  ticket_id       uuid → kitchen_tickets.id,
  session_item_id uuid → ban_session_items.id,
  product_name    text,           -- SNAPSHOT
  quantity        numeric,
  modifiers_json  text,           -- JSON ["Thêm trứng","Ít rau"]
  free_note       text,           -- ghi chú từ nhân viên
  kitchen_note    text,           -- ghi chú nội bộ bếp
  edit_history_json text,         -- JSON [{at, reason, type}]
  status          text,           -- "cho"|"dang_lam"|"xong"|"huy"
  station_code    text,           -- "nong"|"nuoc"
  started_at      timestamptz,
  done_at         timestamptz
)
```

### TẦNG 7: Nhân Viên & Chấm Công

```sql
-- Ca làm việc
staff_shifts (
  id                      uuid PK,
  store_id                uuid → stores.id,
  user_id                 uuid → user_accounts.id,
  staff_name              text,              -- SNAPSHOT
  clock_in                timestamptz,
  clock_out               timestamptz,
  original_clock_in       timestamptz,       -- giữ mốc chấm gốc trước khi QL sửa (20261213)
  original_clock_out      timestamptz,       -- giữ mốc ra ca gốc trước khi QL sửa (20261213)
  time_adjustment_minutes integer DEFAULT 0, -- số phút QL cộng (+) hoặc trừ (-) (20261213)
  late_waived             boolean DEFAULT false, -- QL miễn phạt đi muộn (20261213)
  last_adjusted_at        timestamptz,
  last_adjusted_by_name   text,
  last_adjustment_reason  text,
  is_late                 boolean DEFAULT false,
  late_minutes            integer DEFAULT 0,
  is_ot_approved          boolean DEFAULT false,
  ot_reason               text,
  ot_approved_by          text,
  is_forgot_clockout      boolean DEFAULT false,
  auto_closed_at          timestamptz,       -- tự cắt ca quá hạn (20261211)
  is_manager_overridden   boolean DEFAULT false,
  override_reason         text,
  override_by             text,
  photo_url               text,              -- selfie URL (Google Drive hoặc Supabase Storage)
  drive_file_id           text,
  latitude                numeric,
  longitude               numeric,
  address                 text,
  note                    text
)
-- ⚠️ Bật Realtime: ALTER PUBLICATION supabase_realtime ADD TABLE staff_shifts;
-- ⚠️ Replica Identity: ALTER TABLE staff_shifts REPLICA IDENTITY FULL;

-- Lịch sử điều chỉnh ca minh bạch cho cả Nhân viên & Quản lý (20261213_chinh_sua_ca_va_log_cham_cong_v1)
staff_shift_adjustments (
  id                uuid PK,
  store_id          uuid NOT NULL,
  shift_id          uuid NOT NULL → staff_shifts.id ON DELETE CASCADE,
  user_id           uuid NOT NULL,
  action_type       text NOT NULL, -- add_remove_minutes | edit_clock_time | close_shift_manual | override_forgot | approve_ot | waive_late | create_manual_shift | reassign_shift
  delta_minutes     integer DEFAULT 0,
  old_clock_in      timestamptz,
  old_clock_out     timestamptz,
  new_clock_in      timestamptz,
  new_clock_out     timestamptz,
  reason            text NOT NULL, -- bắt buộc, hiển thị minh bạch cho nhân viên
  adjusted_by       uuid,
  adjusted_by_name  text NOT NULL,
  created_at        timestamptz DEFAULT now()
)
-- Ghi qua RPC SECURITY DEFINER: adjust_staff_shift_v1, approve_shift_ot_v1, create_manual_shift_v1.
-- Trigger trg_guard_staff_shifts_manager_v1 chặn nhân viên thường tự sửa cột quản lý và khoá cứng ca thuộc kỳ lương approved/paid.
```

### TẦNG 8: Tài Chính

```sql
-- Danh mục thu chi
finance_categories (
  id        uuid PK,
  store_id  uuid → stores.id,
  name      text,                 -- "Bán hàng","Nhập hàng","Lương"
  type      text,                 -- "income" | "expense"
  icon      text,
  color     text,
  is_system boolean               -- true = hệ thống tạo, không xóa được
)

-- Bản ghi thu chi
finance_records (
  id            uuid PK,
  store_id      uuid → stores.id,
  type          text,             -- "income" | "expense"
  amount        numeric,
  category_id   uuid → finance_categories.id,
  description   text,
  reference_id  uuid,             -- order_id / purchase_id / payroll_periods.id nếu auto
  is_auto       boolean,          -- true = tự động từ POS/Kho/Lương
  recorded_at   timestamptz
)
-- Chi lương (20261106_chi_luong_vao_thu_chi_v1): kỳ lương chuyển 'paid' → trigger payroll_paid_to_finance_v1
-- (máy chủ) ghi phiếu chi tách quỹ: payment_method 'cash' → cash, 'transfer'/'bank' → bank; danh mục "Lương nhân viên".
-- App KHÔNG tự ghi phiếu is_auto (guard_finance_auto_insert_v1 chặn).
```

### TẦNG 9: Kho Hàng

```sql
-- Nhà cung cấp
suppliers (
  id         uuid PK,
  store_id   uuid → stores.id,
  name       text,
  phone      text,
  address    text,
  note       text,
  is_deleted boolean
)

-- Đơn nhập hàng
purchase_orders (
  id          uuid PK,
  store_id    uuid → stores.id,
  supplier_id uuid → suppliers.id,
  total_cost  numeric,
  status      text,               -- "received" | "pending" | "cancelled"
  note        text,
  created_at  timestamptz
)

-- Chi tiết đơn nhập
purchase_items (
  id            uuid PK,
  purchase_id   uuid → purchase_orders.id,
  product_id    uuid → products.id,
  product_name  text,             -- SNAPSHOT
  quantity      numeric,
  unit_cost     numeric
)

-- Lịch sử xuất/nhập kho — APPEND ONLY, không UPDATE/DELETE
stock_movements (
  id           uuid PK,
  store_id     uuid → stores.id,
  product_id   uuid → products.id,
  delta        numeric,           -- + nhập, - xuất
  reason       text,              -- "sale"|"purchase"|"return"|"adjust"|"damage"|"recipe"
  reference_id uuid,              -- order_id / purchase_id
  note         text,
  created_at   timestamptz        -- KHÔNG bao giờ sửa/xóa
)
```

### TẦNG 10: Loyalty

```sql
-- Lịch sử điểm thưởng
loyalty_transactions (
  id          uuid PK,
  store_id    uuid → stores.id,
  customer_id uuid → customers.id,
  order_id    uuid → orders.id,
  pts_earned  numeric,
  pts_used    numeric,
  note        text,
  created_at  timestamptz
)

-- Phần thưởng đổi điểm
loyalty_rewards (
  id              uuid PK,
  store_id        uuid → stores.id,
  name            text,           -- "Giảm 10k khi đủ 100 điểm"
  pts_required    numeric,
  discount_amount numeric,
  is_active       boolean
)
```

### TẦNG 11: Settings

```sql
-- Cài đặt quán (key-value)
app_settings (
  id        uuid PK,
  store_id  uuid → stores.id,
  key       text,                 -- "shop_name","tax_rate","loyalty_rate"...
  value     text,
  UNIQUE(store_id, key)
)
```

---

## 3. SHARED PREFERENCES — CHỈ DÙNG CHO SESSION & CACHE

| Key | Kiểu | Mô tả | Xóa khi |
|-----|------|-------|---------|
| `auth_user_id` | String | UUID user | Đăng xuất |
| `auth_user_phone` | String | SĐT (+84...) | Đăng xuất |
| `auth_user_name` | String | Tên hiển thị | Đăng xuất |
| `auth_store_id` | String? | UUID quán đang chọn | Đăng xuất |
| `auth_store_name` | String? | Tên quán | Đăng xuất |
| `auth_store_code` | String? | Mã quán QN-XXXX | Đăng xuất |
| `auth_role` | String | owner/manager/cashier/... | Đăng xuất |
| `auth_is_owner` | bool | Có phải chủ quán | Đăng xuất |
| `cached_shop_name` | String? | Cache tên quán offline | Khi fetch thành công |
| `cached_tax_rate` | String? | Cache tax offline | Khi fetch thành công |

> ⚠️ SharedPreferences KHÔNG phải nguồn sự thật — chỉ là cache để hiển thị khi chưa load xong hoặc mất mạng.

---

## 4. RIVERPOD STATE — DATA TRONG RAM

| Provider | File | Mô tả | Invalidate khi |
|----------|------|-------|----------------|
| `sessionProvider` | `core/providers/session_provider.dart` | SessionData toàn app | Đăng xuất / đổi quán |
| `permsVersionProvider` | `dashboard_screen.dart` | Counter trigger refetch quyền | Realtime store_roles event |
| `_staffPermsProvider` | `dashboard_screen.dart` | Danh sách module được phép của user | permsVersion thay đổi |

---

## 5. LUỒNG DATA — TỪNG MODULE

### 🛒 POS (Bán hàng trực tiếp)
```
User chọn món → thêm vào CartState (RAM)
    → Checkout → tạo orders + order_items trên Supabase
    → Nếu có bàn: liên kết orders.source_id = ban_session.id
    → Tự động tạo finance_records (income, is_auto=true)
    → Tự động trừ stock_movements (delta âm, reason='sale')
    → Tự động cộng loyalty_transactions nếu khách có loyalty
```

### 🪑 Bàn (Table Management)
```
Chủ quán setup ban_zones + ban_dining_tables (lưu Supabase)
    → Sync realtime qua Supabase Broadcast + DB dual-layer
    → Nhân viên mở bàn → tạo ban_sessions (status='open')
    → Gọi món → thêm ban_session_items
    → Gửi bếp → tạo kitchen_tickets + kitchen_ticket_items
    → Tính tiền → tạo orders → cập nhật ban_sessions.status='paid'
```

### 👨‍🍳 Bếp (Kitchen)
```
ban_session_items.kitchen_status thay đổi thành 'da_gui'
    → Tạo kitchen_tickets (nhóm theo đợt + station)
    → Bếp nhận phiếu qua Realtime
    → Cập nhật kitchen_ticket_items.status: cho→dang_lam→xong
    → Mirror lại ban_session_items.kitchen_status
```

### 📦 Kho (Inventory)
```
Nhập hàng → tạo purchase_orders + purchase_items
    → Tự động thêm stock_movements (delta dương, reason='purchase')
    → Tự động cập nhật products.stock_qty
    → Tự động tạo finance_records (expense, is_auto=true)

Bán hàng (từ POS) → stock_movements (delta âm, reason='sale')
    → Tự động trừ products.stock_qty
```

### 💰 Thu Chi (Finance)
```
Auto records: tạo khi hoàn thành order (POS) hoặc nhập hàng (Kho)
    → is_auto = true, reference_id = order_id / purchase_id

Manual records: nhân viên nhập tay
    → is_auto = false
```

### 👥 Nhân Viên (Staff)
```
Chủ quán/Quản lý thêm hoặc sửa nhân viên:
    → Tích chọn các Module được phép (["pos","table","kitchen","log_viewer"])
    → Tích chọn các Hành động được phép (["pos.cancel_bill"])
    → Lưu trực tiếp vào staff_members.modules + staff_members.actions
    → Nhân viên đăng nhập → App đọc trực tiếp mảng modules → Hiển thị đúng 100% giao diện
    → Realtime: StaffSyncService phát tín hiệu → permsVersionProvider bump → UI làm tươi ngay
```

### 🖐️ Chấm Công
```
Nhân viên bấm VÀO CA → tạo staff_shifts (clock_in = now)
    → Upload selfie → lưu photo_url
    → Ghi GPS → latitude/longitude/address
    → Bấm RA CA → cập nhật staff_shifts.clock_out
    → Manager thấy realtime qua Supabase Realtime staff_shifts
```

### 🏆 Loyalty
```
Checkout POS → tính pts_earned = total_amount / loyalty_rate
    → Tạo loyalty_transactions
    → Cập nhật customers.loyalty_pts + total_spent + visit_count
    → Đổi quà → tạo loyalty_transactions (pts_used)
    → Trừ customers.loyalty_pts
```

---

## 6. QUY TẮC VÀNG KHI LÀM VIỆC VỚI DATA

### Snapshot — Không link live vào giá/tên
```dart
// ✅ ĐÚNG — lưu giá tại thời điểm gọi món
product_name: product.name,   // SNAPSHOT
unit_price:   product.sellPrice, // SNAPSHOT

// ❌ SAI — link live, nếu sản phẩm bị sửa giá → bill cũ sai
unit_price: products.where(id == item.productId).first.sellPrice
```

### store_id trên mọi bảng business
```dart
// ✅ Luôn filter theo store_id
final products = await supabase
    .from('products')
    .select()
    .eq('store_id', session.storeId);

// ❌ Không filter → lấy data của quán khác
final products = await supabase.from('products').select();
```

### stock_movements — Append Only
```dart
// ✅ ĐÚNG — chỉ INSERT, không UPDATE/DELETE
await supabase.from('stock_movements').insert({...});

// ❌ SAI — không bao giờ xóa/sửa lịch sử kho
await supabase.from('stock_movements').delete().eq('id', id);
```

### Realtime — Đặt subscription ở DashboardScreen
```dart
// ✅ ĐÚNG — DashboardScreen luôn mount
// Đặt _subscribeStoreRolesRealtime() trong DashboardScreen

// ❌ SAI — màn hình có điều kiện quyền → không mount → subscription không chạy
// Đặt subscription trong KitchenScreen (chỉ staff có quyền mới thấy)
```

---

## 7. PERMISSIONS & SECURITY

### Hiện tại (Development)
- RLS: **TẮT** trên tất cả bảng
- GRANT: `SELECT, INSERT, UPDATE, DELETE` TO `anon, authenticated`

### Trước khi Production
```sql
-- Bật RLS cho tất cả bảng business
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
-- ... (tất cả bảng)

-- Policy mẫu: chỉ đọc data của quán mình
CREATE POLICY "store_isolation" ON products
    USING (store_id = (SELECT auth_store_id FROM current_session));
```

---

### Hóa đơn điện tử (nền tảng v1 — migration `20261016_einvoice_foundation_v1.sql`, CHƯA áp lên production)

- `einvoice_store_config(store_id PK, enabled default false, updated_by, updated_at)`: công tắc theo quán. Chỉ ghi qua RPC `set_einvoice_enabled_v1` (Chủ quán, có advisory lock, ghi audit cùng giao dịch).
- `einvoice_audit_logs`: nhật ký đổi công tắc (cũ → mới, người đổi).
- `einvoice_documents`: hóa đơn theo bill, `UNIQUE(store_id, provider, ref_id)` làm khóa chống trùng; `status` ∈ queued/issued/pending_code/rejected/failed/cancelled; lưu `inv_no`, `tax_authority_code`, `provider_transaction_id`, lỗi, số lần thử. Worker meInvoice (chưa có) ghi bằng `service_role`.
- RLS: authenticated chỉ SELECT theo `current_store_id()`; anon không có quyền. RPC báo cáo `einvoice_report_v1(from, to)` SECURITY INVOKER.
- Bất biến: tắt/bật công tắc không đổi việc ghi bill/doanh thu; chưa đụng settlement v5. Chi tiết và lộ trình ở `tich-hop-misa.md`.

## 8. CHECKLIST KHI THÊM MODULE MỚI

| # | Việc cần làm | Nơi thực hiện |
|---|---|---|
| 1 | Tạo bảng mới trên Supabase (SQL) | Supabase Dashboard |
| 2 | GRANT permissions | Supabase SQL Editor |
| 3 | Bật Realtime nếu cần sync | `ALTER PUBLICATION supabase_realtime ADD TABLE ten_bang;` |
| 4 | Thêm `store_id` vào mọi bảng business | Schema design |
| 5 | Seed module vào `store_roles.modules` | `app_database.dart` beforeOpen |
| 6 | Thêm screen vào IndexedStack | `main.dart` |
| 7 | Khai báo `_kTabMeta` | `main.dart` |
| 8 | Khai báo `kModuleConfigs` | `shared/widgets/module_tile.dart` |
| 9 | Thêm vào `permMap` | `dashboard_screen.dart` |
| 10 | Thêm vào `_navigateTo tabMap` | `dashboard_screen.dart` |
| 11 | Thêm vào `_kModuleNames` | `role_manager_screen.dart` |
| 12 | Bọc màn hình bằng `ResponsiveLayout` | Màn hình mới |
| 13 | Nút tối thiểu 52px height | Màn hình mới |

---

## 9. SUPABASE STORAGE

| Bucket | Dùng cho | Quyền |
|--------|---------|-------|
| `product-images` | Ảnh sản phẩm | Public read, anon write |
| `staff-photos` | Ảnh selfie chấm công | Private (store members only) |

---

## 10. SQL — MIGRATION CHECKLIST (chạy 1 lần khi setup)

```sql
-- 1. Tạo tất cả bảng (xem từng tầng ở trên)

-- 2. Tắt RLS (dev mode)
ALTER TABLE products DISABLE ROW LEVEL SECURITY;
-- ... (tất cả bảng)

-- 3. Grant quyền
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO anon, authenticated;

-- 4. Bật Realtime
ALTER PUBLICATION supabase_realtime ADD TABLE store_roles;
ALTER PUBLICATION supabase_realtime ADD TABLE ban_session_items;
ALTER PUBLICATION supabase_realtime ADD TABLE kitchen_tickets;
ALTER PUBLICATION supabase_realtime ADD TABLE kitchen_ticket_items;
ALTER PUBLICATION supabase_realtime ADD TABLE staff_shifts;

-- 5. Replica Identity cho filter
ALTER TABLE staff_shifts REPLICA IDENTITY FULL;
```

---

## 11. THÔNG TIN KẾT NỐI SUPABASE

| Thông tin | Giá trị |
|-----------|---------|
| **Dashboard** | https://supabase.com/dashboard |
| **Đăng nhập** | GitHub — pachiabun1@gmail.com |
| **Project** | Quan-nho (Free / Nano) |
| **Region** | Singapore (ap-southeast-1) |
| **Project URL** | `https://cibaxqrvfotglpobxxlw.supabase.co` |
| **Project ID** | `cibaxqrvfotglpobxxlw` |
| **Anon Key** | `eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImNpYmF4cXJ2Zm90Z2xwb2J4eGx3Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NzY5MzA0MDIsImV4cCI6MjA5MjUwNjQwMn0.gPcBvRJ8JUJ2aWftkS1RzlR2uag7LwHdTFL4Arn4ELw` |

```dart
// lib/core/services/supabase_service.dart
static const _supabaseUrl     = 'https://cibaxqrvfotglpobxxlw.supabase.co';
static const _supabaseAnonKey = 'eyJhbGci...'; // key ở trên
```

---

## Chuỗi cửa hàng (migration `20261017_chuoi_cua_hang_v1.sql`, CHƯA áp production)

| Bảng | Vai trò |
|---|---|
| `store_chains` | Chuỗi do Chủ quán tạo (`owner_user_id`) |
| `store_chain_stores` | Cửa hàng ↔ chuỗi, có `joined_at/left_at`; unique một phần: mỗi cửa hàng tối đa 1 chuỗi đang hoạt động |
| `store_chain_audit_logs` | Audit tạo chuỗi/thêm/gỡ cửa hàng |

- RPC (chỉ `authenticated`, anon bị chặn): `create_store_chain_v1`, `add_store_to_chain_v1`, `remove_store_from_chain_v1`, `list_my_chains_v1`, `get_chain_report_v1`. Hàm hỗ trợ `qn_is_store_owner(store)` (Chủ, không tính Quản lý).
- Chỉ Chủ quán lập chuỗi và thêm cửa hàng mình sở hữu. Báo cáo chuỗi chỉ đọc `orders` (completed) của cửa hàng còn trong chuỗi mà người gọi VẪN là chủ; cửa hàng mất quyền nằm ở `excluded_stores`.
- Chuỗi chỉ là lớp đọc tổng hợp: menu/kho/nhân viên/bàn/doanh thu vẫn tách theo `store_id`. Chưa chung Ví/điểm/khách (xem nợ kỹ thuật ở `trien-khai-sap-toi.md`).
- Client: `ChainRepository` (`lib/core/repositories/chain_repository.dart`), `ChainReportScreen`, module Lego `chain` (ô trong lưới Modules, chỉ Chủ quán; id nằm trong `_kAllModules`/`kModuleConfigs`, KHÔNG nằm trong `kAllModules` của `staff_service.dart` nên không cấp qua vai trò), `ChainModuleOffer` tự bật module một lần.
- **Báo cáo v1.1 (migration `20261018_chuoi_bao_cao_them_truong_v1.sql`, CHƯA áp production):** `get_chain_report_v1` thêm vào mỗi cửa hàng và tổng: `gross_revenue` (= doanh thu + giảm giá; vì `orders.total_amount = subtotal − discount`, KHÔNG dùng `discount_amount` luôn rỗng), `void_count/void_amount` (từ `void_audit_logs` theo `created_at`; chỉ tổng hợp, không có người hủy/lý do), `first_order_at`, `wallet_revenue`; thêm chỉ mục `idx_void_audit_store_created`. Chỉ THÊM khóa JSON: client cũ chạy bình thường, client mới coi trường vắng là "không rõ".
- Test: `supabase/tests/chuoi_cua_hang_v1_test.sql` (38 kiểm tra), `chuoi_bao_cao_truong_moi_test.sql` (19 kiểm tra), dry-run `db-fix/chuoi_stage_dryrun.sh`; Flutter `test/screens/chain_report_screen_test.dart`.

---

*Cập nhật file này sau mỗi khi thêm module hoặc thay đổi kiến trúc data.*

## Trang quản trị: theo dõi tăng trưởng (migration `20261105_admin_tang_truong_v1.sql`)

Không có bảng mới. Hai hàm chỉ đọc, chỉ vé `qn_admin`, đọc `stores`, `orders`, `products`, `store_members`, `admin_store_actions`, `billing_orders`, `admin_test_stores`:

- `admin_growth_v1(p_include_test)` → `money` (MRR, quán trả phí, tặng, không thời hạn, thực thu 30 ngày, trả lần đầu / trả tiếp, Pro hết hạn, sắp hết dùng thử, số lần tự gia hạn), `usage` (dùng thật, khách, chủ nhiều quán), `cohorts` (12 tháng; mỗi bước tính trên quán đủ tuổi, chưa đủ thì NULL), `thresholds`.
- `admin_store_list_v2(p_filter, p_search, p_include_test, p_limit, p_offset, p_sort, p_dir, p_owner)` → như `admin_store_list_v1`, thêm `owner_user_id`, `owner_store_count`.

Một quán một chủ: `stores.owner_user_id`, thiếu thì thành viên `is_owner` sớm nhất.

## Trang quản trị: nhịp app và nguồn khách (migration `20261107_admin_nhip_app_v1.sql`, ĐÃ ÁP 05/11)

`app_device_days (day, store_id, device_id, platform, app_version, build, last_seen)`: mỗi máy mỗi ngày mỗi quán 1 dòng, khoá RLS, không ai đọc thẳng; ghi qua `app_heartbeat_v1`, đọc qua `admin_app_health_v1` (chỉ `qn_admin`). `stores.signup_source`: friend / facebook / google / sales / other, chủ quán ghi 1 lần qua `store_signup_source_set_v1`.

## Trang quản trị: nâng cấp trực quan, hệ thống & kiểm toán (migration `20261211_admin_nang_cap_v1.sql`, ĐÃ ÁP production 11/12/2026 — TS `20261211_150236`)

Hai bảng mới khoá RLS (không policy, chỉ hàm `qn_admin` / `service_role`):
- `platform_announcements`: thông báo nền tảng theo mức độ (`info|warn|critical`) và nền tảng mục tiêu.
- `platform_admin_audit`: sổ kiểm toán thao tác quản trị cấp nền tảng (bulk, phiên bản, thông báo, bộ nhớ Boom, đổi mật khẩu admin).

18 hàm RPC mới CHỈ cấp `qn_admin` (giữ nguyên toàn bộ hàm cũ để hoàn tác an toàn):
- `admin_store_list_v3`: đếm chip 6 trạng thái, lọc đa chiều (`p_plan_filter`, `p_source_filter`), tìm bằng SĐT chủ quán, trả doanh số 7N/30N, `orders_prev7`, lỗi 7N, nhịp app (OS/version/build), lịch hẹn gọi.
- `admin_store_detail_v2`: mở rộng `v1` thêm `signup_source`, `prev7`, nhịp thiết bị (`app_device_days`), kênh QR chống spam (`qr_channels`), hạn mức & bộ nhớ Boom (`boom_quan_ho_so`, `boom_quan_ghi_nho`), lịch sử `billing_orders`.
- `admin_stores_bulk_test_v1`, `admin_stores_bulk_extend_trial_v1` (tối đa 100 quán/lần, bỏ qua Pro, ghi đủ `admin_store_actions`).
- `admin_error_drilldown_v1`: soi danh sách quán & log mẫu đã che SĐT theo loại lỗi app.
- `admin_owners_list_v1`: danh mục gom theo Chủ quán / Khách hàng nhiều chi nhánh.
- `admin_app_versions_list_v1`, `admin_app_version_upsert_v1`, `admin_app_version_delete_v1`: quản lý `app_versions`.
- `admin_announcements_list_v1`, `admin_announcement_upsert_v1`, `admin_announcement_toggle_v1`.
- `admin_boom_cache_upsert_v1` (tự tính SHA-256 `chunk_hash` khớp `boom-chat`), `admin_boom_changelog_add_v1`, `admin_boom_quotas_v1`.
- `admin_system_overview_v1` (danh sách admin không lộ `password_hash` + cảnh báo kênh QR khoá spam), `admin_audit_feed_v1` (nhật ký kiểm toán hợp nhất), `admin_change_my_password_v1` (tự đổi mật khẩu & vô hiệu vé JWT cũ).
Test: `supabase/tests/admin_nang_cap_v1_test.sql` (26/26 PASS trên Postgres cục bộ & production, tự ROLLBACK). Hoàn tác: `ROLLBACK=1 bash db-fix/admin_nang_cap_ap_dung.sh 20261211_150236` (`20261211_admin_nang_cap_v1_ROLLBACK.sql`).

## Cấu hình module của quán (`app_settings.key = 'module_config_v2'`)

Mỗi quán một dòng, giá trị là mảng JSON mã module đang bật theo thứ tự hiển thị. Ba chốt ở máy chủ:

- **Gieo khi tạo quán** (`20261121_gieo_module_khi_tao_quan.sql`, ĐÃ ÁP 21/11): trigger `qn_stores_seed_module_config` sau mỗi INSERT vào `stores` thêm dòng mặc định `["pos","report","finance","kho"]` (đã có thì bỏ qua; lỗi gieo không làm hỏng việc tạo quán). App vẫn gieo lại cùng giá trị cùng danh mục Thu Chi và vai trò (`StoreAuthService.seedDefaults`); máy chủ CHỈ gieo module vì hai thứ kia app gieo bằng INSERT, gieo thêm sẽ trùng.
- **Chỉ Chủ quán được sửa** (`20261022_khoa_module_config_chi_chu_quan.sql`).
- **Không bỏ từ 2 module trong một lần ghi, không xoá dòng** (`20261111_chan_xoa_hang_loat_module.sql`).

App không bao giờ ghi khi đọc không thấy dòng (`ModuleRepository.load/activate/deactivate/updatePositions`), nên quán thiếu dòng này sẽ không bật/tắt được module. Test: `supabase/tests/gieo_module_khi_tao_quan_test.sql`; áp / hoàn tác: `db-fix/gieo_module_ap_dung.sh`.
