---
module: chamcong
ten: Chấm công
phien_ban: 1.0.9+39
cap_nhat: 2026-12-13
nguon:
  - lib/screens/chamcong_screen.dart (vào/ra ca, selfie, GPS, định vị quán, xem quản lý, tiền công tạm tính, chi tiết ca, cộng/trừ giờ, sửa giờ ca, thêm ca bù, lịch sử điều chỉnh minh bạch, OT, quên chốt, gán lại, xoá ca, lương tích luỹ)
  - lib/screens/shift_adjustment_sheets.dart (hộp cộng/trừ thời gian, sửa giờ vào/ra, thêm ca bù, khối lịch sử điều chỉnh minh bạch)
  - lib/core/services/staff_service.dart, lib/core/utils/shift_schedule_utils.dart (tự động cắt ca + RPC điều chỉnh ca & tạo ca bù)
  - supabase/migrations/20261211_tu_cat_ca_cham_cong_v1.sql (tự cắt ca trên máy chủ + trigger chặn ra ca quá hạn)
  - supabase/migrations/20261213_chinh_sua_ca_va_log_cham_cong_v1.sql (cộng/trừ phút, giữ giờ chấm gốc, bảng log minh bạch staff_shift_adjustments, khoá ca theo kỳ lương đã duyệt)
  - .docs/Ai_Boom/cac-module/quy-chuan-cham-cong-tinh-luong-chuan.md (quy chuẩn tính lương — xem bài Lương)
---

# Chấm công

> Nhân viên bấm VÀO CA / RA CA, chụp selfie tại quán, app ghi vị trí GPS; Chủ quán / Quản lý xem ai đang làm, lịch sử ca, duyệt tăng ca và xử lý ca quên chốt. Mỗi ca tự tính tiền vào lương.

## Ai dùng được
- Người có module **Chấm công** (mặc định **tắt**; vai trò Thu ngân, Phục vụ, Bếp, Kho có sẵn).
- **Nhân viên**: chấm công cho chính mình, xem ca và lương tích luỹ của mình.
- **Chủ quán / Quản lý**: thấy ca của mọi người (kể cả vai trò tên như **"Quản lý nhà hàng"**, **"Quản lý ca"**), xem tiền công tạm tính trong ngày, cài **định vị quán**, **cộng/trừ thời gian**, **sửa giờ vào/ra**, **thêm ca bù**, duyệt OT, xác nhận ca quên chốt, gán lại tên, xoá ca rác.

## Màn hình gồm những gì
**Nhân viên:**
- Nút tròn lớn **"VÀO CA"** / **"RA CA"**; khi đang làm hiện **"Thời gian đang làm"** chạy giờ; chưa vào hiện "Chưa vào ca – Nhấn để bắt đầu ca làm việc".
- Thống kê **"Ca hôm nay"**, **"Giờ hôm nay"**, **"Giờ tuần"**.
- Thẻ **"LƯƠNG TÍCH LŨY THÁNG …"**: số ca, Tổng giờ, Ghi nhận/OT, Khấu trừ.
- **"Lịch sử ca"** của mình.

**Chủ quán / Quản lý:**
- Lọc **"Hôm nay" / "Tuần này" / "Tháng này"**, chuyển tuần/tháng trước-sau, nút **"Thêm ca bù"** và **"Làm mới"**.
- Thống kê: Đang làm, số ca, **Tổng giờ** (đã cộng/trừ phút điều chỉnh) và **Tiền công tạm tính** (gồm cả ca đang chạy).
- **"Đang làm ca"** (ai đang ở quán + tiền công tạm tính) và **"Lịch sử ca"** nhóm theo từng nhân viên ("N ca · Xh làm việc" kèm tiền công).
- Mỗi ca hiện giờ vào → ra, thời lượng tính công, nhãn cộng/trừ phút (nếu có) và nhãn vị trí: **"✓ Ở quán"**, **"⚠️ Lệch …m"**, **"⚠️ Không GPS"**.
- Nút **"Cài đặt định vị quán"** trên đầu màn hình.

## Các việc thường làm

### Chấm công ở đâu, mở Chấm công, thiết lập chấm công lần đầu
1. Mở ô **Chấm công** ở Trang chủ. Chưa thấy ô: Chủ quán ở Trang chủ bấm "Sửa", cuộn xuống cuối, bấm ô "Thêm", chọn Chấm công rồi bấm "Xong". Nhân viên không thấy ô là vai trò chưa có module Chấm công.
2. Thiết lập chấm công lần đầu (Chủ quán / Quản lý): làm việc 1 "Cài vị trí quán". Thiết lập xong thì nhân viên chấm công được.

### 1. Cài vị trí quán (Chủ quán / Quản lý, làm một lần)
1. Đứng tại quán, bấm **"Cài đặt định vị quán"** → **"Định vị của quán"**.
2. Bấm **"Lấy vị trí hiện tại của quán"** (cần bật GPS và cho phép vị trí), hoặc nhập tay **"Vĩ độ (Latitude)"**, **"Kinh độ (Longitude)"**.
3. Đổi bán kính chấm công cũng ở đây: **"Địa chỉ / Ghi chú vị trí quán"**, **"Bán kính cho phép (mét)"** (mặc định **200**).
4. **"Lưu cài đặt"** → "Đã lưu cấu hình định vị của quán."

### 2. Vào ca (nhân viên)
1. Bấm **"VÀO CA"** để chấm công vào ca.
2. Chụp **selfie trực tiếp** bằng camera — không chọn ảnh có sẵn, không vào ca được nếu không có ảnh.
3. App lấy vị trí. Nếu xa quán hơn bán kính: hỏi **"Định vị lệch phạm vi"** — bấm **"Tiếp tục"** thì ca vẫn được ghi nhưng **gắn cờ "Lệch vị trí"** gửi chủ quán; **"Hủy"** để không vào ca.
4. Thành công: "Đã vào ca lúc HH:mm".

### 3. Ra ca
1. Bấm **"RA CA"** → **"Xác nhận ra ca"** ("Thời gian làm việc và tiền ca sẽ được ghi nhận tự động") → **"Ra ca"**.
2. Màn **"ĐÃ RA CA THÀNH CÔNG"**: **"CỘNG VÀO LƯƠNG CA NÀY"** gồm lương giờ làm, tăng ca (nếu đã duyệt), **"KHẤU TRỪ & LÝ DO LỖI"** (đi muộn…), và **"Lương tích lũy tháng"**. Bấm **"Đã hiểu"**.

> **Tự động cắt công khi quên bấm Ra ca**:
> - Nếu nhân viên **đã được xếp ca** (trong *Nhân viên › Phân quyền › Khung giờ & Ca làm việc*): quá **giờ kết thúc ca + 2 tiếng** mà chưa bấm Ra ca, hệ thống tự cắt giờ Ra ca về **giờ kết thúc ca**.
> - Nếu nhân viên **chưa xếp ca** hoặc làm lệch khung ca: quá **14 tiếng** mà chưa bấm Ra ca, hệ thống tự cắt tạm **+8 tiếng** kể từ lúc Vào ca.
> - Ca bị tự cắt công được gắn nhãn **"🤖 Hệ thống tự cắt ca · Quên ra ca"** (tạm trừ 50% lương) cho tới khi quản lý xác nhận và chỉnh lại giờ Ra ca thực tế. Hôm sau nhân viên mở app phải bấm **VÀO CA** mới (không còn chấm 1 lần để đó mãi).

### 4. Xem chi tiết một ca & Lịch sử điều chỉnh minh bạch
- Chạm vào bất kỳ ca nào (cả **Chủ quán / Quản lý** lẫn **Nhân viên**): thấy tên nhân viên, **"🟢 Đang làm việc" / "⚪ Đã kết thúc ca"**, **ảnh selfie**, **"Vào ca:"**, **"Ra ca:"**, **"Giờ chấm gốc:"** (nếu đã sửa giờ), **"Cộng/trừ giờ:"**, **"Tiền ca tạm tính:"**, **"Vị trí Check-in:"**, **"Khoảng cách quán:"**.
- Khối **"Lịch sử điều chỉnh minh bạch"** hiện rõ mọi lượt cộng/trừ phút, sửa giờ, chốt hộ, thêm ca bù, duyệt OT, miễn phạt đi muộn kèm **tên người thực hiện**, **thời điểm** và **Lý do** — nhân viên xem được trực tiếp để đối chiếu công bằng.

### 4b. Cộng / trừ thời gian, sửa giờ ca & thêm ca bù (Chủ quán / Quản lý)
1. **Cộng / trừ thời gian hoặc sửa giờ ca**: chạm vào ca cần chỉnh → bấm **"Cộng / Trừ giờ · Sửa ca làm"**:
   - Tab **"± Cộng / Trừ phút"**: chọn chip nhanh (`-60p`, `-30p`, `-15p`, `+15p`, `+30p`, `+60p`) hoặc tự nhập số phút cộng/trừ; xem trước ngay thời gian và tiền ca mới.
   - Tab **"Sửa giờ Vào / Ra"** (hoặc **"Chốt ca / Sửa giờ"** với ca đang mở): đổi giờ vào/ra thực tế, bật chốt ca hộ, hoặc bật **Miễn phạt đi muộn** (nếu ca bị trễ). Giờ chấm gốc của nhân viên vẫn được lưu giữ để đối chiếu.
   - Bắt buộc nhập **"Lý do điều chỉnh"** (nhân viên sẽ thấy lý do này) → **"Lưu điều chỉnh & ghi nhật ký"**.
2. **Thêm ca bù** (khi nhân viên đi làm nhưng quên bấm Vào ca): bấm nút **"Thêm ca bù"** → chọn nhân viên, ngày làm việc, giờ vào/ra và nhập lý do bắt buộc → **"Tạo ca bù & ghi nhật ký"**.
3. **Bảo vệ kỳ lương đã khoá**: ca thuộc kỳ lương đã duyệt hoặc đã trả sẽ bị máy chủ khoá cứng, không chỉnh sửa hay xoá được.

### 5. Duyệt tăng ca (OT)
- Ca vượt **"Ngưỡng bắt đầu OT"** trong cấu hình lương của nhân viên đó (mặc định 8 giờ) mà chưa duyệt hiện **"🟡 Chờ Quản lý duyệt OT"**. Trong chi tiết ca bấm **"Duyệt Tăng Ca (OT)"** → nhập **"Lý do tăng ca (bắt buộc)"** → xác nhận. Ca hiện **"🟢 OT đã duyệt (…)"** và phần tăng ca được tính tiền.

### 6. Xử lý ca quên chốt
- Chi tiết ca → **"Xác nhận ca quên chốt"** → mở hộp **"Xác nhận & sửa giờ ra ca"**: chạm vào **"Giờ ra ca thực tế"** để chọn đúng giờ nhân viên nghỉ (có thể chọn Cùng ngày hoặc Hôm sau nếu ca qua đêm), nhập **"Lý do điều chỉnh (bắt buộc)"** → **"Lưu & xác nhận"**.
- Ca cập nhật đúng giờ Ra ca mới, hiện "🛡️ Điều chỉnh bởi …" và **khôi phục 100% lương** theo số giờ thực tế.

### 7. Gán lại tên / xoá ca rác
- **"Gán lại tên nhân viên"** → **"Gán ca này cho nhân viên:"** chọn người → "✅ Đã gán ca cho nhân viên …" (dùng khi chấm nhầm máy/nhầm tài khoản).
- **"Xoá ca rác / ca thử này"** → **"Xoá ca làm việc này?"** → **"Xoá"**.

## Lỗi thường gặp
| Thấy gì | Vì sao | Làm gì |
|---|---|---|
| Nhân viên đi làm mà app không ghi giờ | Chưa bấm "VÀO CA" hoặc chưa chụp selfie xong, ca chưa được ghi | Mở Chấm công xem trạng thái ca, bấm "VÀO CA" lại |
| "Chưa thiết lập vị trí cho quán này." | Quán chưa cài định vị | Chủ quán / Quản lý bấm "Cài đặt định vị quán", đứng tại quán rồi lưu |
| **"Yêu cầu chụp ảnh trực tiếp"** | Chưa cho phép camera / huỷ chụp | Cấp quyền Camera cho app rồi bấm lại |
| **"Tải ảnh thất bại"** | Mạng yếu khi gửi ảnh | Kiểm tra Wi-Fi/4G, bấm **"Thử lại"** |
| Đứng trong quán mà app báo xa quá, không cho vào làm | GPS trong nhà kém | Ra gần cửa cho GPS bắt rồi thử; hoặc bấm "Tiếp tục" (ca bị gắn cờ lệch vị trí) |
| **"Định vị lệch phạm vi"** | Đang xa quán hơn bán kính, hoặc GPS trong nhà kém | Ra gần cửa/ngoài trời cho GPS bắt rồi thử; hoặc "Tiếp tục" (bị gắn cờ) |
| Ca hiện **"⚠️ Không GPS"** | Máy tắt GPS / từ chối quyền vị trí | Bật GPS và cho phép vị trí |
| "Dịch vụ định vị (GPS) trên thiết bị đang tắt…" (khi cài định vị quán) | GPS tắt | Bật GPS hoặc nhập toạ độ tay |
| "Quyền truy cập vị trí bị từ chối…" | Chưa cho phép vị trí | Cấp quyền hoặc nhập toạ độ tay |
| "Vui lòng chọn cửa hàng trước khi thiết lập định vị." | Chưa chọn quán | Chọn quán rồi làm lại |
| Quên bấm Vào ca, muốn thêm ca bù hoặc cộng/trừ giờ | Quản lý/Chủ quán thao tác trực tiếp trên Chấm công | Bấm **"Thêm ca bù"** hoặc chạm ca → **"Cộng / Trừ giờ · Sửa ca làm"** kèm lý do minh bạch |
| Ca bị trừ 50% | Quên Ra ca > 14 giờ | Quản lý "Xác nhận ca quên chốt" |
| Quản lý mở Chấm công chỉ thấy ca của mình | Tên vai trò không đúng "Quản lý" (vd "Quản lý nhà hàng") | Đổi vai trò sang "Quản lý" |
| "Chưa có ảnh chụp selfie ca này" | Ca tạo trước khi bắt buộc chụp ảnh live, hoặc ảnh lỗi | — |

## Liên quan module khác
- **Lương**: mỗi ca tính tiền theo cấu hình lương (giờ/ngày/tháng, OT, đi muộn); duyệt và chốt bảng lương.
- **Nhân viên**: ca làm việc mẫu, hồ sơ, cấu hình lương từng người.
- **Vận Hành**: việc theo ca.

## Ghi chú cho Chủ Quán (không đưa cho khách)

### Khác biệt với bản app cũ (cho Chủ Quán)
- App cũ dùng mốc OT cố định 8 giờ thay vì "Ngưỡng bắt đầu OT" của từng nhân viên: ca dưới 8 giờ vượt ngưỡng OT (ví dụ ngưỡng 6 giờ) không có nút duyệt ở Chấm công — duyệt ở Lương → "Báo cáo lương".

1. **Vị trí lệch vẫn vào ca được** (chỉ gắn cờ) — chống gian lận dựa vào việc chủ quán xem cờ "Lệch …m" và ảnh selfie.
2. **Không có GPS vẫn vào ca được** (gắn "⚠️ Không GPS").
3. Phân quyền màn này so **đúng nguyên chuỗi** vai trò `owner` / `manager` / `quản lý` ở client (`chamcong_screen.dart:55-59`, 156, 2159, 2683), không dùng `canonicalRole`, không theo quyền `tinhluong.*` — "Quản lý nhà hàng" (gợi ý F&B) hay vai trò tuỳ chỉnh có quyền lương sẽ không thấy chế độ quản lý. Khác với màn Lương (dùng `canonicalRole`).
4. Hai test cũ `attendance_location_config_test` đang lỗi câu chữ (nhật ký 10/10, 17/10) — chưa sửa.
5. **[ĐÃ SỬA trong app 23/10 — chưa phát hành]** Mốc "Chờ Quản lý duyệt OT" từng cố định 8 giờ → nay theo `otThresholdHours` của cấu hình lương từng người (`_otThresholdProvider`, `shiftHasOvertime`: OT khi tổng giờ > ngưỡng — đúng công thức `calculateSingleShiftEarnings`). Chấm công và Lương giờ thống nhất. Test cũ `attendance_location_config_test` (lỗi câu chữ) đã sửa theo câu hiện tại.
