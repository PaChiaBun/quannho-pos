# Quán Nhỏ POS — Features & Modules

## Bản sửa checkout V5 đang kiểm thử (chưa production)

- Đã chạy PostgreSQL thật cô lập: hai nhánh có/không coupons, race 50 callers, POS/Bàn cùng phiên, ví đồng thời và rollback khi ghi thu chi lỗi. Chưa kiểm thử máy Windows/máy in thực tế.
- POS có nút phục hồi giao dịch bị gián đoạn kể cả sau restart/giỏ trống; kết quả được giữ đến khi người dùng xác nhận. Không tự in lại khi reconcile.
- Món hủy không tính tiền/trừ kho; canonical orders và tổng điểm được phân bổ khớp một settlement. Thu nhập nạp ví không bị cộng vào dashboard bán hàng.
- Giảm giá thủ công POS kiểm tra quyền server và audit; đóng phiên POS gửi bếp cùng transaction thu tiền.

- Chống click thanh toán lặp, giữ khóa retry POS sau timeout/restart và chặn đổi phương thức khi giao dịch trước chưa rõ kết quả.
- Thanh toán ví POS có trừ số dư/lịch sử ví cùng transaction; bonus hết hạn không được dùng, thiếu ví từ chối trước ghi đơn.
- Điểm thưởng quy đổi theo cấu hình quán; bill dùng tổng server; báo cáo voucher mở đúng order UUID.
- Chưa tuyên bố hoàn tất trước PostgreSQL runtime gate, Windows/print E2E và đối soát dữ liệu trùng lịch sử được chủ quán phê duyệt.

## QR Gọi Món — mục tiêu đang chờ triển khai

- Một QR gọi món tại bàn dùng chung và một QR mang đi tại quầy cho mỗi cửa hàng.
- Sau khi khách xác nhận, web hiển thị QR động của đơn; nhân viên quét, chọn bàn cho TABLE, đọc lại và chỉnh món trước khi gửi Bếp.
- TABLE xuất hiện trong module Bàn sau bước gán bàn và thanh toán toàn bộ bàn sau; COUNTER thanh toán trước Bếp và không vào module Bàn.
- Nhân viên dùng tài khoản/mã quán/phân quyền hiện hành, không ghép POS device riêng.
- Đây là phạm vi mục tiêu, chưa phải tính năng production. Xem `.docs/qr-order-kien-truc-muc-tieu.md`.

## Màn Hình Chính

### 🏠 Dashboard (index 0)
- `screens/dashboard_screen.dart` (59KB)
- Tổng quan doanh thu, đơn hàng, nhanh chóng

### 🛒 Bán Hàng / POS (index 1)
- `screens/pos_screen.dart` (63KB)
- `modules/pos/` (3 files)
- Tạo đơn, chọn món, thanh toán

### 📦 Kho (index 2)
- `screens/inventory_screen.dart` (63KB)
- `modules/inventory/` + `modules/kho/` (3 files)
- Quản lý tồn kho, nhập xuất hàng

### 💰 Thu Chi (index 3)
- `screens/finance_screen.dart` (24KB)
- `modules/finance/` (3 files)
- Ghi thu, ghi chi, báo cáo tài chính
- Tạo danh mục thu/chi riêng: nút "+ Thêm" trong màn ghi thu/chi (trùng tên thì chọn danh mục có sẵn)
- Chốt kỳ lương "Đã trả" → máy chủ tự ghi phiếu chi lương theo quỹ tiền mặt / chuyển khoản

### 🏆 Điểm / Loyalty (index 4)
- `screens/loyalty_screen.dart` (61KB)
- `modules/loyalty/` (1 file)
- Tích điểm khách hàng, đổi quà

### 📊 Báo Cáo (index 5)
- `screens/report_screen.dart` (40KB)
- `modules/report/`
- Doanh thu theo ngày/tuần/tháng

### ⚙️ Cài Đặt (index 6)
- `screens/settings_screen.dart` (41KB)
- `features/settings/`
- Cấu hình quán, PIN, in ấn, v.v.

### 🪑 Bàn (index 7)
- `screens/ban_screen.dart` (187KB — lớn nhất)
- Sơ đồ bàn, gán đơn vào bàn, chuyển bàn

### 👨‍🍳 Bếp / Kitchen (index 8)
- `screens/kitchen_screen.dart` (60KB)
- Màn hình Kanban cho bếp
- Nhận phiếu gọi món, cập nhật trạng thái

### 👥 Nhân Viên (index 9)
- `screens/nhan_vien_screen.dart` (78KB)
- Quản lý hồ sơ nhân viên, thêm/xóa, đổi role
- Phân quyền: xem, chỉnh sửa danh sách vai trò + module
- `screens/role_manager_screen.dart` — Màn hình quản lý vai trò & quyền chi tiết

### 🖐️ Chấm Công (index 10)
- `screens/chamcong_screen.dart`
- **Staff view**: Bấm VÀO CA / RA CA, chụp selfie, ghi GPS tự động
- **Manager view**: Báo cáo tổng hợp tất cả ca làm
- Ảnh selfie upload lên Google Drive (fallback: Supabase Storage)
- Mặc định TẮT — chủ quán bật thủ công trong Cài đặt module

### 🍽️ Kho Chuyên Nghiệp (index 11)
- `modules/kho_chuyen_nghiep/` (10 screens + 1 model file + 1 repo + 1 provider)
- **Phân quyền chi tiết** (`kho_pro.view_cost`, `kho_pro.manage_recipe`, `kho_pro.production_waste`, `kho_pro.approve_count`): mặc định ẩn giá vốn/biên lãi và khoá kiểm mù đối với Bếp/Bar/Kho
- **Công thức v2**: chọn NL/món POS có tìm kiếm, tạo nhanh Bán thành phẩm (`semi_finished`), công thức lồng nhau (`sub_recipe_id`), định lượng Modifier (hệ số Size & NL phụ Extra), quy trình SOP từng bước, hạn dùng mẻ (`shelf_life_hours`), nhân bản, lọc món POS chưa có công thức, chế độ Bếp/SOP (ẩn giá vốn, nhân mẻ ×1..×10, tích từng bước)
- **Sản xuất v2**: ghi nhận sản lượng thực thu (`actual_output_qty`), danh sách chuẩn bị tổng hợp (Prep List) gộp NL của các lệnh chờ, hoàn tác lệnh SX có lý do (chỉ Quản lý/Chủ quán), theo dõi HSD mẻ sơ chế
- **Kiểm kê v2**: nhập 2 đơn vị (hộp/lon + ml/g), chế độ Kiểm mù (Blind Count), lưu & khôi phục bản nháp, xác nhận kèm tiền lệch, lịch sử kiểm kê & chi tiết dòng
- **Báo cáo F&B**: Đối soát Thực tế vs Lý thuyết (Variance + Hao hụt theo lý do + % Food Cost), Menu Engineering (ma trận BCG 4 nhóm), Tiêu thụ & Sản lượng; chọn phương pháp tính giá vốn (`Latest` vs `WAC`)
- **Đặt hàng & HSD**: Cảnh báo lô nhập & mẻ SX sắp hết hạn/quá hạn, gợi ý đặt hàng theo Par Level + Days-of-Supply với 1 chạm tạo Phiếu nhập hàng (kèm HSD từng dòng & cảnh báo tăng giá ≥ 10%), chuyển kho nội bộ giữa các chi nhánh cùng Chủ quán, cảnh báo 86'd mềm (`Thiếu NL` / `~N`) trên POS/Bàn (không khoá bán), panel Tablet/PC tương tác
- Mặc định TẮT — dành cho nhà hàng/quán cần quản lý COGS chuyên sâu

### 💰 Lương (index 12)
- `modules/tinhluong/` — trung tâm chính sách, kỳ lương, phiếu lương và báo cáo vận hành
- 5 chế độ: M1 theo giờ / M2 cố định / M3 cố định + OT / M4 theo ngày / M5 tùy chỉnh
- Thiết lập chính sách theo **vị trí** trước, cho phép ghi đè riêng theo **nhân viên**
- Chính sách tách rõ: cách tính lương, thưởng & phụ cấp, OT và khấu trừ
- Tạo kỳ từ dữ liệu chấm công; bắt buộc rà soát cấu hình và ca bất thường trước khi gửi duyệt
- Luồng duyệt: Nháp → Chờ duyệt → Duyệt → Trả lương; trả lương tự ghi expense vào Finance
- Báo cáo dạng bảng theo nhân viên, có tìm kiếm, lọc, sắp xếp và khu vực “Cần rà soát”
- **Migration:** `supabase/payroll_salary_config_migration.sql`

---

### ⏱️ Các hoạt động tính giờ (module `tinh_gio`, index 15 — chưa phát hành)
- Bi da, karaoke, sân cầu lông / bóng / tennis…: bàn gắn giá giờ, máy chủ chốt tiền giờ thành một dòng hoá đơn (theo phút, làm tròn 1.000 đ). Bật / tắt ở Module; tab "Tính giờ" ở thanh dưới.
- Giá theo khung giờ / thứ / ngày lễ, làm tròn block, tối thiểu, ân hạn; gói giờ (về sớm đủ gói, lố tính thêm) + nhắc hết gói.
- Lịch đặt dạng lưới giờ × bàn, hộp đặt (tìm khách, giờ −/+, dải lịch trong ngày, tạm tính), lịch cố định hàng tuần, nhắc 30 phút; tiền cọc vào ví khách + Thu Chi, thanh toán bàn tự trừ, huỷ thì để ví / quán giữ / hoàn.
- Chuyển / gộp bàn giữ giờ, gói, cọc; báo cáo tính giờ là khối cuối Báo cáo → Doanh thu (chỉ khi bật module).
- Mã: `lib/modules/tinh_gio/`, `lib/screens/ban_screen.dart` (`cheDoTinhGio`); máy chủ xem `.docs/kien-truc-data.md`; lộ trình `.docs/lo-trinh-tinh-gio.md`; hướng dẫn `.docs/Huong_dan/tinh-gio.md`.

## Features

### 🤖 AI Assistant (Boom)
- `features/ai_assistant/`
- **Trạng thái**: Đang xây dựng — "Coming Soon"
- Mascot: Boom 🐘, hiện tại chỉ hiển thị bottom sheet thông báo

### 💾 Backup
- `features/backup/`
- Backup dữ liệu local/cloud

### 🧾 Bill Designer
- `features/bill_designer/`
- Thiết kế mẫu hoá đơn in

### 🏪 Module Store
- `features/module_store/`
- Mua thêm tính năng/module

### 📋 Module Picker
- `screens/module_picker_screen.dart` (18KB)
- Chọn module hiển thị trên nav bar

---

## Chi Tiết Các Module Kỹ Thuật

### bill_printer — In Hoá Đơn
- In hoá đơn qua Bluetooth/WiFi

### menu — Quản Lý Thực Đơn
- Quản lý danh mục món, giá bán, hình ảnh

---

## 🏗️ Kiến Trúc Phân Quyền Module Trực Tiếp (Bắt buộc đọc khi thêm module mới)

### Luồng hoạt động (Cập nhật 2026-07-28 — Gán Module Trực Tiếp cho NV)
```
Chủ quán/Quản lý gán trực tiếp module X cho nhân viên (trong NhanVienScreen)
    → staff_members.modules + store_members.modules cập nhật trên Supabase
    → Thiết bị nhân viên nhận Postgres Realtime event
    → permsVersionProvider.bump()
    → _staffPermsProvider đọc trực tiếp mảng modules của NV
    → activeModules filter lại → tile & tab hiển thị đúng 100%
```

### Checklist khi thêm module mới

| # | Việc cần làm | File | Ví dụ chamcong |
|---|---|---|---|
| **0** | **Bọc màn hình bằng `ResponsiveLayout`** | màn hình mới | xem mẫu bên dưới |
| 1 | Đăng ký screen trong `ActiveModuleHost` | `main.dart` | index 10; chỉ mount khi active |
| 2 | Khai báo `_kTabMeta` | `main.dart` | `chamcong` |
| 3 | Khai báo `kModuleConfigs` | `shared/widgets/module_tile.dart` | route `/chamcong` |
| 4 | Seed vào SQLite local | `core/database/app_database.dart` | migration v12 + beforeOpen |
| 5 | Thêm vào `permMap` | `dashboard_screen.dart` | `'chamcong': 'chamcong'` |
| 6 | Thêm vào `_navigateTo tabMap` | `dashboard_screen.dart` | `'/chamcong': 10` |
| 7 | Thêm vào `_kModuleNames` | `role_manager_screen.dart` | checkbox phân quyền |
| **8** | **Nút bấm tối thiểu 52px height** (cảm ứng desktop) | màn hình mới | `SizedBox(height: 52, ...)` |

> ⚠️ Thiếu bất kỳ bước nào trong 8 bước trên → module không hoạt động đúng

### Mẫu Responsive Bắt Buộc (Bước 0)

```dart
import '../core/utils/responsive.dart';

class TenManHinhScreen extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ✅ BẮT BUỘC từ 2026-04-30 — tất cả màn hình mới phải dùng
    return ResponsiveLayout(
      mobile:  _TenManHinhMobile(),
      tablet:  _TenManHinhTablet(),   // bỏ qua nếu giống mobile
      desktop: _TenManHinhDesktop(),  // layout 2 cột, nút to hơn
    );
  }
}
```

### Realtime Permissions — Quy tắc vàng

> **KHÔNG** đặt subscription realtime trong màn hình có điều kiện quyền truy cập.

**Lý do:** Nếu nhân viên không có quyền vào module X, màn hình X không mount → subscription không chạy → realtime không hoạt động.

**Đúng:** Đặt subscription trong `DashboardScreen` — màn hình **luôn mount** với mọi user đã đăng nhập.

**File chịu trách nhiệm realtime:**
- `dashboard_screen.dart` → `_subscribeStoreRolesRealtime()` — watch `store_roles` table
- `permsVersionProvider` (NotifierProvider) — counter trigger refetch
- `_staffPermsProvider` — watch counter, refetch `getModulePermissions`

### SQL bắt buộc khi deploy
```sql
-- Bật Realtime cho bảng store_roles (chỉ cần chạy 1 lần)
ALTER PUBLICATION supabase_realtime ADD TABLE store_roles;
```

---

## Hóa đơn điện tử (nền tảng — TẠM GỠ KHỎI MÀN HÌNH từ 27/10/2026)

Quyết định của Chủ Quán: chưa tích hợp hóa đơn điện tử (chỉ 3–4 quán chạy thật, chưa quán nào bắt buộc). Công tắc đã gỡ khỏi Cài đặt; tab "Hóa đơn" ở Báo cáo **giữ lại** (Chủ Quán chọn 31/10) nhưng chỉ còn "Tra cứu & in lại bill" — phần hoá đơn điện tử ẩn bằng `_kEinvoiceVisible = false` trong `einvoice_report_tab.dart`, không gọi máy chủ. Các tệp `einvoice_*` và migration `20261016_einvoice_foundation_v1.sql` còn lưu, chưa áp, chưa gắn. Mô tả dưới đây là thiết kế khi mở lại.

- Cài đặt → công tắc "Hóa đơn điện tử": chỉ Chủ quán thấy, cần PIN duyệt nhanh, có audit. Mặc định tắt. Tắt/bật không ảnh hưởng doanh thu.
- Báo cáo → tab "Hóa đơn": số tiền đã xuất hóa đơn, đối chiếu với doanh thu bill cùng kỳ, chờ xử lý, lỗi/từ chối, danh sách hóa đơn cần xử lý. Số liệu là 0 cho đến khi có worker phát hành meInvoice.
- Cần áp migration `20261016_einvoice_foundation_v1.sql` trước khi dùng; trước đó tab báo cáo hiện thông báo lỗi tải.

## Tra cứu & in lại bill cũ (Báo cáo → tab "Hóa đơn", 22/10/2026)

- Đầu tab "Hóa đơn" có thẻ **"Tra cứu & in lại bill"**, theo kỳ Hôm nay / Tuần này / Tháng này của tab. Không phụ thuộc migration hóa đơn điện tử (chạy được cả khi phần điện tử báo lỗi tải).
- Danh sách bill = các khoản thu tự động trong `finance_records` có `checkout_reference_id` (một bill bán quầy → `orders.id`; một lần thanh toán bàn → `payment_settlements.id`). Tối đa 500 bill/kỳ, hiện 30 rồi "Xem thêm".
- Tìm theo số đơn, tên bàn (không cần dấu) hoặc số tiền. Chạm dòng → hộp chi tiết đơn (dùng chung với Thu Chi).
- Nút máy in → hỏi "In lại bill?" → in **chỉ hoá đơn thu ngân** (không in lại phiếu bếp/tem). Số đơn in kèm **"BẢN IN LẠI"**, giờ trên bill là giờ thanh toán gốc, giảm giá suy từ tổng máy chủ nên bill khớp số đã thu. Bill bàn có dòng "Phí dịch vụ / Ship" nếu có phụ phí.
- Quyền: cần `pos.view_history` (thu ngân, quản lý, chủ quán mặc định có); thiếu quyền → "Bạn không có quyền in lại bill". Mỗi lần in ghi `app_logs` mã `reprint_bill` (critical) kèm nhân viên, thiết bị, số đơn.
- Code: `core/repositories/bill_history_repository.dart`, `modules/bill_printer/services/bill_reprint_service.dart`, `screens/bill_lookup_section.dart`; test `test/screens/bill_lookup_reprint_test.dart`. Chỉ đọc DB, không có migration.

## Tạo thêm cửa hàng cho Chủ quán đã có quán (22/10/2026)
- **Lối vào:** Cài đặt → thẻ quán → **Đổi quán** → nút **Tạo cửa hàng mới** (cuối bảng; chỉ hiện khi tài khoản là chủ của ít nhất một quán; ẩn trên iOS bản App Store theo Guideline 3.1.1).
- **Luồng:** nhập tên quán → `create_store_with_owner_v4` bằng phiên cửa hàng hiện tại (chủ đã có quán không xin được Onboarding JWT: máy chủ trả 409 `ONBOARDING_NOT_REQUIRED`) → app hỏi mật khẩu để cấp phiên cho quán mới (`selectStore`) → cài mặc định (`seedNewStoreDefaults`) → chuyển sang quán mới. Tài khoản chưa có quán vẫn đi luồng Onboarding JWT cũ.
- Quán mới KHÔNG tự vào chuỗi; thêm trong module Báo cáo chuỗi.
- **Trang chủ tự nạp lại module/quyền** khi mở lại app/quay lại tab và khi kéo xuống làm tươi (`dashboard_screen.dart`, bỏ qua khi đang Sửa module). Chưa deploy.

## Báo cáo chuỗi cửa hàng (Chủ quán)
- 📄 Tài liệu đầy đủ (cấu trúc, DB, quy tắc nhận xét, kiểm thử): `.docs/Ai_Boom/cac-module/chuoi-cua-hang.md`
- **Module `chain`** — ô **"Báo Cáo Nhiều Cửa Hàng / Chuỗi"** (màu xanh chanh) trong lưới Modules ở Trang chủ. CHỈ Chủ quán thấy (lọc cứng ở `dashboard_screen.dart`, không cấp qua vai trò/`store_roles.modules`); Quản lý và nhân viên không thấy, server cũng kiểm lại.
- Tự bật MỘT LẦN cho mỗi cửa hàng khi Chủ quán sở hữu từ 2 cửa hàng trở lên hoặc đã có chuỗi (`ChainModuleOffer`, cờ `chain_module_offered_<storeId>`); sau đó Chủ quán gỡ/thêm lại như mọi module trong chế độ Sửa, không tự quay lại. Chủ chỉ có 1 cửa hàng thì chưa tự bật nhưng vẫn thêm tay được từ bộ chọn module.
- Màn **Báo cáo chuỗi** = báo cáo **SO SÁNH các cửa hàng**, thiết kế theo đúng ngôn ngữ của module Báo cáo (header navy + 2 thẻ hero kem, chọn kỳ Hôm nay/Tuần này/Tháng này + thanh ‹ kỳ › để xem kỳ cũ):
  - **Nhận xét nhanh** (quy tắc cố định, KHÔNG phải AI; mọi ngưỡng ở `InsightConfig`, `lib/core/utils/chain_insights.dart`). Nguyên tắc: chỉ nói điều dữ liệu đủ chứng minh.
    - Tăng/giảm chỉ được nêu khi vượt **mức dao động bình thường** (đo thật: so 1 ngày với cùng thứ tuần trước lệch P80 = 26% số đơn / 34% doanh thu; kỳ nhiều ngày thu hẹp theo 1/√số ngày, sàn 5%/6%), mỗi bên ≥ 15 đơn; so theo **ngày có bán** (tuần nghỉ 3 ngày không bị báo "nhu cầu giảm"); kèm nguyên nhân (số đơn hay giá trị mỗi đơn) và dòng giải thích ngưỡng.
    - Cảnh báo riêng: quán im lặng (kỳ này 0 đơn, cùng kỳ trước ≥ 5 đơn), ngày không có đơn khi kỳ trước bán đều, hủy món/bàn ≥ 5% doanh thu và ≥ 1,8× các quán khác, giảm giá ≥ 4% giá trị bán và ≥ 2× các quán khác (cần ≥ 30 đơn), TB/đơn thấp ≤ 80% trung bình chuỗi. Nêu: quán dẫn đầu/tập trung ≥ 70%, TB/đơn cao ≥ 115%, quán mới, quán chưa từng có đơn. Tối đa 6 nhận xét, cảnh báo xếp trước.
    - Không kết luận khi: mẫu ít (chip "Ít dữ liệu"), quán mới ("Quán mới"), kỳ trước không có gốc ("Mới"), không tải được kỳ so sánh, máy chủ chưa gửi trường (coi là "không rõ", không phải 0).
    - Chip **tổng chuỗi** (thẻ trên cùng) tính kiểu "**cùng cửa hàng**": chỉ gộp các quán so sánh được (loại quán mới), mỗi quán quy đổi theo ngày bán của chính nó — mở thêm quán không làm cả chuỗi "tăng giả", một quán nghỉ vài ngày không kéo cả chuỗi "giảm giả". Quán mới được **gộp thành một dòng**.
    - Chip chỉ tô xanh/đỏ khi bình quân ngày bán vượt ngưỡng **và** tổng thô cùng chiều, đạt ≥ nửa ngưỡng (tránh "xanh +1,3%"); không thì xám + giải thích khi chạm.
    - Ngày được so với **cùng thứ tuần trước** (cuối tuần bán nhiều hơn ngày thường ~40%); tuần/tháng so kỳ liền trước; kỳ đang diễn ra so với phần đã trôi của kỳ trước.
  - **Xếp hạng doanh thu:** thứ hạng, màu riêng mỗi quán, thanh so sánh, số đơn/TB/tỷ trọng và chip so với cùng kỳ trước — chỉ tô xanh/đỏ khi vượt dao động bình thường; chạm chip xem lý do.
  - **So sánh theo chỉ số:** Doanh thu / Số đơn / TB/đơn / Giảm giá, vạch trung bình chuỗi, nhãn Cao nhất/Thấp nhất.
  - **Cơ cấu thanh toán:** cột chồng 100% tiền mặt/chuyển khoản/thẻ từng quán. **Xu hướng theo ngày:** mỗi quán một đường (không vẽ ngày chưa tới).
  - So kỳ ĐANG diễn ra với phần đã trôi của kỳ trước (không so nửa ngày/nửa tuần với cả kỳ trước). Màu quán cố ý tránh lục/xanh dương/vàng (dành cho phương thức thanh toán). Biểu tượng cửa hàng trên màn đó mở bảng quản lý chuỗi (tạo chuỗi, thêm/gỡ cửa hàng). Biểu tượng cửa hàng ở header màn Báo cáo vẫn là lối phụ.
- Không có KPI cá nhân nhân viên xuyên chuỗi; muốn xem chi tiết hãy chuyển sang cửa hàng đó. Cần migration `20261017_chuoi_cua_hang_v1.sql` (đã áp production 17/10/2026).

## Lưu Ý Quan Trọng
- Màn hình lớn nhất: `ban_screen.dart` (187KB) — phức tạp nhất, chứa logic sơ đồ bàn
- Màn hình bếp dùng giao diện Kanban (kéo thả trạng thái đơn)
- **Thêm module mới**: Bắt buộc đi qua đủ 7 bước trong bảng checklist ở trên
- Giữ lâu vào ô điều hướng → mở bảng chọn tab để thay đổi
- `chamcong` mặc định `isActive = false` trong SQLite — chủ bật thủ công

## Trang quản trị: theo dõi tăng trưởng (/admin, không thuộc app)

Tổng quan có khối "Tiền của công ty" (MRR, thực thu 30 ngày, Pro hết hạn, sắp hết dùng thử), bảng "Giữ chân theo lứa quán", số quán dùng thật và số khách; "Doanh số qua POS" là tiền các quán bán, không phải tiền công ty. Tab Quán sắp xếp trên toàn bộ danh sách, tìm được theo tên chủ, bấm "· N quán" để xem các quán của một chủ. Định nghĩa từng chỉ số ở "Cách tính các chỉ số" cuối tab Tổng quan.

## Trang quản trị: phiên bản và ổn định (/admin ĐÃ ÁP 05/11; có số khi bản app mới lên)

Khối "Phiên bản và ổn định" ở Tổng quan: số máy mở app mỗi ngày, bảng nền tảng × phiên bản, số quán có đơn chưa báo nhịp, lỗi 7 ngày so với 7 ngày trước, nguồn khách. Form tạo quán có ô "Biết Quán Nhỏ từ đâu?" không bắt buộc (không có trên iOS vì iOS không tạo quán).
