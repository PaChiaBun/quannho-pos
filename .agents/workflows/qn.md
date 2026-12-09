---
description: Điều phối Graphify để hiểu kiến trúc và CodeGraph để truy nguyên, sửa lỗi Quán Nhỏ POS
---

# Workflow `/qn` — Quán Nhỏ POS

Đây là workflow `qn.md` chuẩn của dự án. Khi gọi `/qn` hoặc đính kèm file này, làm việc theo luồng dưới đây. Không gọi hai graph lặp lại cho cùng mục đích.

> **Phạm vi file:** `qn.md` chỉ lưu **tổng quan dự án, quy chuẩn cố định và quy trình `/qn`**. Mọi nhật ký công việc, mốc phát hành và log triển khai được lưu tách riêng theo tháng tại `.docs/nhat-ky/YYYY-MM.md` (mục lục ở `nhat_ky.md`) — không nhồi log triển khai từng đợt vào file này.

## 0. Điều phối nhanh — kiểm duyệt bài AI Boom

Khi Chủ Quán gọi **`/qn vào kiểm tra ai boom đã làm bài chuẩn chưa`**, hoặc diễn đạt tương đương như “kiểm duyệt bài Boom”, “xem Boom học tới đâu, bài có đúng không”, tự chọn nhánh này. Đây là yêu cầu **kiểm tra nội dung và chủ động kiểm duyệt**, không chỉ xem dịch vụ/job còn chạy. Nếu người dùng nói rõ chỉ xem trạng thái, chỉ báo cáo, hoặc không duyệt thì tuân theo phạm vi hẹp đó.

**Ủy quyền đã có:** Chủ Quán giao Codex quyết định `approved` / `needs_revision` / `rejected`, kèm lý do; không hỏi lại quyền duyệt từng bài hoặc mỗi lần gọi. Tiết kiệm quota là yêu cầu mặc định.

Luồng thực hiện:

1. Đọc đúng `../ai-bum-implementation/training/REVIEW_DESIGN.md` (đường dẫn tính từ root `quan_nho`), rồi manifest/checkpoint kiểm duyệt hiện có. Không nạp lại toàn bộ nhật ký, source, bài cũ hoặc hai graph cho công việc đọc/duyệt dataset thông thường. Chỉ dùng quy trình điều tra code bên dưới nếu phát hiện lỗi cần truy nguyên.
2. Kiểm tra metadata hiện tại của dịch vụ/job và số bài chờ duyệt. Không tạo/resume lô mới chỉ để kiểm duyệt; không coi nhật ký cũ là trạng thái đang chạy.
3. Dùng `review_queue.py pack` theo tài liệu thiết kế trên snapshot được phép xử lý. Đọc manifest rồi lần lượt các trang chưa có quyết định; ưu tiên xử lý tại nơi lưu dữ liệu, không tự sao chép toàn bộ kho sang máy khác. Nếu quyền truy cập hoặc công cụ chưa sẵn sàng, nói rõ phần bị chặn, không báo đã kiểm tra nội dung khi mới xem số lượng.
4. Đọc đầy đủ dữ kiện, câu hỏi và đáp án dự tuyển; dùng phép tính deterministic hỗ trợ. Chỉ mở bài làm/nhận xét của Thầy khi cần đối chiếu. Gộp duyệt chỉ cho nội dung trùng chính xác; không duyệt theo điểm, theo mẫu đại diện cho bài khác nội dung hoặc theo bản tóm tắt bị cắt ngắn.
5. Ghi quyết định ngắn theo hash/version, đáp án được duyệt và danh tính reviewer. Lưu checkpoint sau mỗi trang; tiếp tục phần còn lại, không đọc lại nhóm đã duyệt còn nguyên phiên bản. Bài không đủ căn cứ phải giữ chờ hoặc đánh dấu cần sửa, không cố duyệt cho hết.
6. Phân biệt hai kết luận: **Boom làm đúng hay sai** và **đáp án chuẩn có đủ tốt để dạy Boom hay không**. Điểm học viên thấp vẫn có thể đi cùng đáp án tham chiếu tốt. Nếu đáp án tham chiếu sai, không duyệt nó chỉ vì phần feedback có đáp án sửa đúng.
7. Báo ngắn: số bài/nhóm đã kiểm tra; duyệt/cần sửa/từ chối/còn chờ; lỗi chính; checkpoint và trạng thái đồng bộ. Không chép lại cả bài làm hoặc mọi lý do vào câu trả lời.

**Ranh giới kiểm duyệt & mô hình AI Boom:** Công cụ kiểm duyệt và ledger chạy local; quyết định local không được báo thành trạng thái đã đổi trên server cho tới khi có đường đồng bộ được xác minh bằng hash/version và audit. Không dùng export cũ còn lẫn câu trả lời học viên làm dataset chuẩn. AI Boom (nhánh tự huấn luyện) dùng Qwen2.5 làm base model với framework Unsloth; Quán Nhỏ sở hữu dữ liệu tự tạo và LoRA adapter trong phạm vi giấy phép base model và dependency liên quan. Kiểm duyệt không tự cấp quyền fine-tune, promote kiến thức, deploy POS, tạo job hoặc chạy lịch định kỳ khi chưa có chỉ thị từ Chủ Quán.

### Kích hoạt chương trình dạy AI Boom (Theo lệnh & Chạy đêm)

Chủ Quán có thể điều phối chương trình đào tạo của AI Boom qua các khẩu lệnh:
- **Theo lệnh tức thì:** Khi Chủ Quán gọi **`/qn dạy boom [số_bài]`** (ví dụ: `/qn dạy boom 10 bài`), thực hiện lệnh:
  `python3 ../ai-bum-implementation/training/run_bum_class.py run --count [số_bài]` (tính từ root `quan_nho`).
- **Chạy lớp học đêm:** Khi Chủ Quán gọi **`/qn chạy lớp học đêm`**, thực hiện lệnh:
  `python3 ../ai-bum-implementation/training/run_bum_class.py overnight --count [số_bài] --start-time 23:00` (hoặc cờ `--now` nếu Chủ Quán yêu cầu chạy ngay).
- **Kiểm tra trạng thái:** Dùng `python3 ../ai-bum-implementation/training/run_bum_class.py status` để báo cáo số bài đã duyệt, chờ duyệt và điểm trung bình hiện tại.
- **Quy tắc an toàn lớp học:**
  1. Người Thầy (Codex) ra đề và chấm bài rèn luyện tư duy 3 bước: Phân loại câu hỏi $\rightarrow$ Tra cứu đối chiếu dữ kiện RAG SQLite FTS5 $\rightarrow$ Đưa ra câu trả lời thiết thực (có Immediate Action SOP trong 30 giây).
  2. Tuyệt đối không tự ý can thiệp CSDL production hay POS; toàn bộ bài học dừng ở trạng thái `pending` cho tới khi được duyệt.


## 1. Context cố định

- Quán Nhỏ POS là ứng dụng quản lý F&B viết bằng Flutter; iOS (Apple App Store ID: 6795376140), Android (Google Play Store), Web POS (quannho.lpm.vn/pos) và Windows POS đã chính thức phát hành hoạt động 100%.
- Supabase là nguồn dữ liệu chuẩn. Drift/SQLite còn trong code nhưng chưa tạo thành offline hoàn chỉnh.
- Mọi dữ liệu và quyền phải cô lập theo `store_id`; kiến trúc phải hỗ trợ một Chủ quán quản lý nhiều cửa hàng.
- Pilot chính thức tại quán KAY.
- P0 ưu tiên tính đúng đắn, bảo mật và chống mất/trùng dữ liệu trong POS → Bàn → Bếp → Thanh toán → Kho/Thu Chi.
- Offline thuộc bản nâng cấp đầu; POS → KDS qua LAN làm sau.

Quy tắc nghiệp vụ lõi:

- Đăng nhập bằng số điện thoại + mật khẩu; mã quán dùng khi tham gia quán. PIN chỉ dùng phê duyệt quản lý.
- **RÀO CHẮN BẤT BIẾN CHO PHÁT HÀNH TRÊN iOS (Apple Guideline 3.1.1)**: **Tuyệt đối KHÔNG ĐƯỢC CÓ NÚT/TAB ĐĂNG KÝ trên iOS, CHỈ CHO PHÉP ĐĂNG NHẬP**. Mọi tính năng tạo tài khoản doanh nghiệp mới hoặc tạo quán mới (`+ Tạo quán mới`) phải bị ẩn hoàn toàn trên iOS (`defaultTargetPlatform == TargetPlatform.iOS`). Nhân viên chỉ vào quán bằng mã kết nối do chủ quán cấp. Web, Android và Windows giữ nguyên tính năng đăng ký tài khoản và tạo quán mới bình thường, tự động tích hợp cấu hình phiên bảo mật POS JWT. Riêng nút "Tạo cửa hàng mới" trong Cài đặt → Đổi quán chỉ hiện trên web; app cài máy (kể cả iOS) chỉ hiện dòng chữ chỉ dẫn lên `quannho.lpm.vn/pos` (không nút, không link).
- Nhiều nhân viên được order cùng bàn; lưu người mở bàn và người thêm từng món.
- Món đã gửi Bếp chỉ Chủ quán/Quản lý được hủy, bắt buộc lý do, phê duyệt và audit.
- Chỉ trừ kho sau thanh toán. Thiếu tồn chỉ cảnh báo; `is_available=false` mới khóa bán.
- QR COUNTER/mang đi phải thanh toán trước khi gửi Bếp. QR TABLE được gán vào phiên bàn sau khi nhân viên quét/xác nhận và thanh toán toàn bộ bàn theo luồng TABLE.
- AI Boom chỉ tư vấn/nhắc nhở, không tự tạo hiệu lực kho hoặc tài chính.

## 2. Quy chuẩn sản phẩm đã hợp nhất

### Nguồn sự thật và trạng thái

- Source hiện tại + migration đã apply + test là nguồn sự thật. Bản release/tài liệu cũ chỉ là lịch sử; không coi “offline 100%”, “đã deploy”, “đã duyệt store” hoặc số phiên bản là hiện trạng nếu chưa kiểm chứng.
- Supabase là data source chuẩn. Offline/hybrid, auto sync hai chiều và POS → KDS qua LAN là mục tiêu nâng cấp, không được báo đã hoàn chỉnh chỉ vì còn Drift/SQLite hoặc tài liệu cũ mô tả như vậy.
- Không đưa mật khẩu, tài khoản reviewer, IP riêng, Tailscale hoặc secret vào workflow, log, report hay output công khai.

### UI/UX và responsive

- Mobile `< 600px`; Tablet/PC `>= 600px`. Giữ Bottom Navigation cho Mobile và Navigation Rail/Sidebar cho Tablet/PC; không tự tạo nhánh Desktop riêng.
- Màn hình cấu hình phải dùng tốt trên Mobile/Tablet/PC, ưu tiên grid/card ngang gọn, vùng chạm rõ. `childAspectRatio` tham chiếu: Mobile `1.5–1.8`, Tablet/PC `2.0–2.5`; font card `13–17`, nhưng phải kiểm tra thực tế ở breakpoint thay vì áp số máy móc.

### Data, quyền và audit

- `staff_members` là bảng nhân viên chuẩn; tra cứu tên theo `staff_members.id → name`.
- **Lego Modules (`store_roles.modules`) là nguồn sự thật duy nhất cho phân quyền vai trò (Single Source of Truth)**:
  1. **Không tạo hay phụ thuộc bảng phụ `app_settings`**: Phân quyền nhân viên được cấu hình trực tiếp bằng việc bật/tắt các Lego Modules trong vai trò (`store_roles.modules`). Client và Server tuyệt đối không bắt buộc phải có bản ghi cấu hình `app_settings` (`action_perms_*`) thì mới cho phép thao tác.
  2. **Cơ chế suy diễn quyền hành động tự động (`deriveActionPermsFromModules`)**:
     - `pos` $\rightarrow$ Tự động cấp các quyền: `pos.checkout`, `pos.cancel_bill`, `pos.apply_discount`, `pos.edit_price`, `pos.view_history`.
     - `ban` $\rightarrow$ Tự động cấp: `ban.manage_structure`, `pos.checkout`.
     - `kho` / `kho_pro` $\rightarrow$ Tự động cấp: `kho.edit_quantity`, `kho.delete_item`.
     - `finance` $\rightarrow$ Tự động cấp: `finance.view_all`.
     - `report` $\rightarrow$ Tự động cấp: `report.view`.
     - `tinhluong` $\rightarrow$ Tự động cấp: `tinhluong.view_all`, `tinhluong.manage_config`, `tinhluong.approve_payroll`, `tinhluong.srm_settings`, `tinhluong.srm_review`.
     - `bill_printer` $\rightarrow$ Tự động cấp: `printer.manage_server`.
  3. **Vai trò chuẩn & Fail-safe mặc nhiên**:
     - Vai trò `owner` (hoặc `is_owner = true`): Có toàn quyền tất cả action permissions trong POS và toàn bộ 9 quyền AI Boom.
     - Vai trò `manager`: Có toàn quyền tất cả action permissions của POS (`kAllActions`: bán hàng, bàn, kho, thu chi, báo cáo, tính lương, máy in) để điều hành ca làm việc tại quán; nhưng **tuyệt đối KHÔNG tự động được cấp các quyền dữ liệu nhạy cảm qua AI Boom** (`ai_boom.sales`, `ai_boom.inventory`, `ai_boom.finance`, `ai_boom.operations`, `ai_boom.team_shift`, `ai_boom.all_payroll`). Mặc định qua AI Boom, Manager chỉ có 3 quyền an toàn cá nhân (`ai_boom.help`, `ai_boom.my_shift`, `ai_boom.my_payroll`), các quyền nhạy cảm khác phải suy trực tiếp từ Lego Modules (`store_roles.modules`) hoặc được Chủ Quán cấp chủ động; nếu chưa được cấp phải **fail-closed**.
     - Vai trò `cashier` hoặc tên vai trò có chứa `"thu ngân"`, `"quầy"`: Mặc nhiên có quyền thanh toán `pos.checkout`, xem lịch sử `pos.view_history`, giảm giá `pos.apply_discount`.
  4. **Chuẩn hóa Vai trò Nghiệp vụ F&B & Bộ Quy Tắc Nhận Diện Canonical (`StaffService.canonicalRole`)**:
     - Danh mục mã chuẩn hệ thống (Canonical Codes):
       * `owner`: Chủ quán (quyền tối cao, gắn liền tài khoản chủ sở hữu, **khóa cứng tuyệt đối không cho tạo/sửa hoặc gán qua danh mục vai trò tùy chỉnh `store_roles`**).
       * `manager`: Quản lý nhà hàng (`kAllActions` POS, điều hành ca).
       * `cashier`: Thu ngân (`pos`, `ban`, `finance`, `bill_printer`, `chamcong`).
       * `waiter`: Phục vụ & Tiếp thực (`ban`, `pos`, `kitchen`, `chamcong`). **Tuyệt đối không coi vai trò `waiter` là chưa phân quyền (`unassigned`)**; nhân sự mang vai trò phục vụ/chạy bàn là nhân viên chính thức đã có quyền hạn đầy đủ.
       * `kitchen`: Bếp chính, Phụ bếp & Pha chế/Barista (`kitchen`, `pos`, `kho`, `chamcong`).
       * `stock`: Thủ kho (`kho`, `kho_pro`, `chamcong`).
       * `custom`: Vai trò mở rộng linh hoạt (`bảo vệ`, `tạp vụ`, `lễ tân`...).
     - **Từ điển chuẩn hóa tự động (`canonicalRole`)**: Nhận diện không phân biệt hoa thường, có dấu / không dấu / viết tắt / tiếng Anh (`thu ngân`, `thu ngan`, `tn`, `cashier`, `bán hàng`, `phục vụ`, `phuc vu`, `pv`, `waiter`, `waitress`, `chạy bàn`, `runner`, `tiếp thực`, `bếp`, `bep`, `cook`, `chef`, `pha chế`, `barista`, `kho`, `thủ kho`, `stock`, `quản lý`, `quan ly`, `ql`, `admin`...).
     - **Chống trùng lặp & Rào chắn bảo vệ vai trò**:
       * Chặn 100% việc tạo trùng tên vai trò đã có trong cơ sở.
       * Hiển thị cảnh báo màu vàng khi tạo vai trò mới có tên mang cùng mã chuẩn hệ thống với vai trò đã tồn tại.
       * Khóa hoàn toàn nút Lưu khi tên vai trò bị nhận diện là `owner` để bảo toàn quyền kiểm soát của Chủ Quán.
  5. **4 Cụm Vận Hành F&B Thực Tế & Thẻ Hướng Dẫn Mô Tả Công Việc (Job Guidance Cards)**:
     - **🍽️ Vận hành Quầy & Bàn (FOH)**: `Thu ngân`, `Phục vụ`, `Tiếp thực (Runner)`, `Lễ tân`.
     - **🍳 Bếp & Pha Chế (BOH)**: `Bếp chính`, `Phụ bếp`, `Pha chế (Barista)`.
     - **📦 Quản Trị & Kho Vận**: `Quản lý nhà hàng`, `Thủ kho`.
     - **💼 Văn Phòng & Phụ Trợ**: `Kế toán / Thu chi`, `Bảo vệ`, `Tạp vụ`.
     - Hỗ trợ chip 1-chạm thiết lập (Tên, Icon, Màu sắc HSL, Module) kèm mô tả chi tiết nhiệm vụ và trách nhiệm thực tế của từng vị trí trong nhà hàng.
  6. **Quy Chuẩn Phân Cấp Quản Lý Nhân Sự & Onboarding Tự Động (Staff Hierarchy & Onboarding Flow)**:
     - **Onboarding 100% tự phục vụ**: Nhân viên tự đăng ký và tham gia bằng cách quét mã QR hoặc nhập Mã Quán (`join_store_by_code_v4`). **Đã loại bỏ hoàn toàn nút bấm thủ công `+👤 Thêm nhân viên` và form nhập số điện thoại thủ công ở module Nhân viên**.
     - **Rào chắn phân cấp quản lý (Hierarchy Guard)**:
       * Chủ quán (`is_owner`): Toàn quyền duyệt, đổi vai trò, xóa/thu hồi quyền của bất kỳ nhân sự nào (ngoại trừ chính mình).
       * Quản lý (`manager`): Chỉ có quyền điều phối nhân viên cấp dưới (Thu ngân, Phục vụ, Bếp, Kho, Custom); **tuyệt đối KHÔNG được gán vai trò `manager` hoặc `owner`**, và không được xóa/thu hồi tài khoản của Quản lý khác hay Chủ quán.
       * Cả Client (`StaffService.updateRole`, `_confirmRemove`) và Server RPC `staff_management_v4` đều thực thi chốt chặn phân cấp 2 tầng này, đồng thời chặn người ngoài quán ở các RPC quản lý nhân viên.
       * RPC `staff_management_v4` hỗ trợ động toàn bộ các vai trò custom từ `store_roles` không phát sinh lỗi khóa ngoại/ràng buộc.
     - **Đồng bộ Dropdown & Trạng thái phân vai**: Dropdown vai trò và danh sách nhân viên đồng bộ trực tiếp với `store_roles`, không bị lệch vai trò mặc định.
  7. **Quy chuẩn Server RPC xác thực quyền (`verify_staff_qr_membership_v4`, `settle_ban_session_v5`)**:
     - Xác thực nhận diện user qua 4 tầng: `auth.uid()`, `request.jwt.claim.sub`, `request.headers -> x-user-id`, `request.header.x-user-id`.
     - Kiểm tra quyền ưu tiên: `is_owner OR role IN ('owner', 'manager', 'cashier', 'admin') OR store_roles.modules ? 'pos'/'ban' OR app_settings fallback`.
     - `GRANT EXECUTE` bắt buộc cho cả 3 vai trò: `anon, authenticated, service_role`.
  8. **Quy chuẩn RLS & SELECT cho Thống kê / Báo cáo / Dashboard**:
     - Các bảng giao dịch: `payment_settlements`, `ban_session_orders`, `ban_session_order_items`, `finance_records`, `orders`, `order_items` bắt buộc phải được `GRANT SELECT` cho `anon, authenticated, service_role` và tạo chính sách RLS `CREATE POLICY ... FOR ALL TO public USING (true)` để các stream báo cáo, biểu đồ doanh thu theo giờ và doanh thu thu ngân không bị nghẽn (42501 Unauthorized) làm xoay vô tận màn hình.
- `app_logs` dùng cho lỗi/hoạt động; `void_audit_logs` cho hủy món/bill; `coupons` cho khuyến mãi. Khi có sự cố, ưu tiên log/stack trace và dữ kiện thiết bị, không đoán mò.
- Thu chi phải phân biệt tiền mặt/tiền gửi, hoàn đúng nguồn khi rollback và xuất báo cáo có tồn đầu kỳ/running balance khi nghiệp vụ yêu cầu.
- Dọn dữ liệu chỉ khi được phép và phải xét FK theo luồng `kitchen_tickets → ban_sessions → orders → finance_records → stock_movements`; không dùng chuỗi này như lệnh xóa tự động.

### In ấn, thiết bị và phát hành

- Tách template/cấu hình Hóa đơn Thu ngân, Bếp nóng và Bếp bar; định tuyến theo bộ phận chế biến. Tem ly của Bar in theo từng số lượng món.
- Windows installer/auto-update, Web `/pos/`, Android/iOS là luồng phát hành riêng. Trạng thái phát hành chính thức hiện tại:
  * **iOS (Apple App Store)**: `https://apps.apple.com/app/id6795376140` (App ID: `6795376140`, Bundle: `vn.lpm.quannhoPos`) — 🟢 **Ready for Sale** (Đã mở bán toàn cầu).
  * **Android (Google Play)**: `https://play.google.com/store/apps/details?id=vn.lpm.quannho_pos` (Package: `vn.lpm.quannho_pos`).
  * **Web POS**: `https://quannho.lpm.vn/pos`.
  * **Web Landing**: `https://quannho.lpm.vn`.
  * **Bản cài trực tiếp**: `/QuanNhoPOS-latest.apk` (Android) & `/QuanNhoPOS-latest.exe` (Windows).
- **Quy chuẩn Apple App Store Review (Guideline 3.1.1 & 3.1.3 Anti-Steering) cho iOS**:
  * **Cấm tuyệt đối trên iOS**: Không hiển thị tính năng tạo tài khoản doanh nghiệp mới (`Đăng ký`), không hiển thị nút khởi tạo cửa hàng mới (`+ Tạo quán mới`), và **tuyệt đối KHÔNG đặt link bấm được (clickable link) hay lời kêu gọi hành động (Call To Action)** dẫn ra website ngoài để đăng ký/mua gói/thanh toán (vi phạm nặng Anti-Steering).
  * **Cách thức triển khai chuẩn B2B / Multiplatform Services**: Gated bằng `defaultTargetPlatform == TargetPlatform.iOS`:
    - Trên iOS: Chỉ giữ màn hình **Đăng nhập** và tính năng **Kết nối quán bằng mã** (`join_store_by_code_v4`).
    - Sử dụng câu văn chỉ dẫn trung tính (Neutral statement), không link: *"Ứng dụng POS dành cho nhân viên và quản lý có tài khoản Quán Nhỏ. Vui lòng đăng nhập bằng thông tin do chủ cửa hàng cấp."*
    - Trên Android, Web và Windows: Giữ nguyên đầy đủ luồng Đăng ký và Tạo quán mới; tự động phân giải endpoint POS JWT (`https://quannho.lpm.vn` hoặc `Uri.base`) để việc đăng ký tài khoản và cấp Onboarding JWT luôn trơn tru, tuyệt đối không bị lỗi `POS_JWT_NOT_CONFIGURED` chặn lại.
  * **Quyền riêng tư Info.plist**: Mọi quyền truy cập nhạy cảm (Camera, Location, Photos) phải khai báo đầy đủ chuỗi mục đích (`NSLocationAlwaysAndWhenInUseUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`) giải thích rõ ràng mục đích nghiệp vụ (check-in nhân viên, quét QR bàn/thanh toán).
- **Quy Chuẩn Đồng Bộ & Tự Động Hóa Phát Hành Đa Nền Tảng (Windows, Android, iOS, Web)**:
  * **Nguồn sự thật cập nhật duy nhất (Single Source of Truth)**: Không dùng GitHub API công khai cho client update (tránh rate-limit/lỗi thời). Bảng `public.app_versions` trên Supabase và máy chủ VPS `quannho.lpm.vn` là nguồn sự thật duy nhất về phiên bản và link tải.
  * **Đồng bộ File Tải Web (`quannho.lpm.vn`)**: Sau mỗi đợt build phát hành, các file nhị phân mới (`QuanNhoPOS-latest.apk`, `QuanNhoPOS-latest.exe`, `QuanNhoPOS-latest-macOS.zip`) phải được tự động copy sang thư mục public web download (`/Users/banhbao/LPM.VN/lpm-web/public/` hoặc sync lên `/var/www/quannho/` trên VPS) và cập nhật số phiên bản/badge trên trang web download.
  * **Giao thức khẩu lệnh phát hành của Chủ Quán**:
    - Khi Chủ Quán ra lệnh: **`/qn phát hành bản mới [mô_tả]`** hoặc **`/qn build release`**, AI phải tự động:
      1. Tăng `version + build_number` trong `pubspec.yaml` (ví dụ `1.0.2+7` $\rightarrow$ `1.0.2+8`).
      2. Biên dịch song song các gói được yêu cầu (APK cho Sunmi/Android, IPA cho iOS, EXE cho Windows, tar.gz cho Web).
      3. Tự động đồng bộ file sang web download `quannho.lpm.vn` và nạp bản ghi vào bảng `app_versions`.
      4. Mở sẵn Archive trong Xcode Organizer (cho iOS) và đưa ra hướng dẫn 1-click cho Chủ Quán.
      5. Ghi nhật ký phát hành đầy đủ vào file tháng hiện tại trong `.docs/nhat-ky/YYYY-MM.md`.

### QR Order và AI Boom

- Mỗi cửa hàng dùng một QR `TABLE_SHARED` chung và một QR `COUNTER` mang đi; không in QR riêng từng bàn. Khách tự chọn bàn trên web khi đặt `TABLE`; đơn mới vào hàng chờ chung có chuông, nhân viên mở đơn (atomic claim), xem/sửa món, đổi bàn nếu sai rồi bấm một nút: `TABLE` ("Duyệt & gửi bếp"), `COUNTER` ("Đã thu tiền & gửi bếp"). Trạng thái gồm `submitted, claimed, sent_kitchen, rejected, expired, cancelled`. Hợp đồng RPC: `.docs/qr-rpc-contract-don-gian.md`.
- QR `TABLE`/`COUNTER` bắt buộc dùng giá authoritative từ server, atomic claim chống duyệt trùng và commit boundary rõ ràng. Một request hội tụ vào đúng một order; không rollback sau khi vé Bếp đã commit; retry chỉ reconcile trạng thái idempotent (khóa suy ra từ `request_id`, không sinh ở UI).
- QR `COUNTER` bắt buộc thanh toán trước khi gửi Bếp bởi Thu ngân hoặc actor có `pos.checkout` (kiểm ở server trong `pay_and_send_counter_v4`). QR `TABLE` gửi Bếp trước và thanh toán toàn bộ `ban_session` sau. Không có QR Payment tự động; không tự giả định đã thu tiền chỉ vì hiển thị VietQR.
- **Chống phá QR 3 lớp:** Lớp 1: nginx gắn `X-QN-Client-IP` + rate-limit và DB băm IP (SHA-256 + muối) giới hạn theo phút/giờ/đơn chờ (`qr_security_config`). Lớp 2: vượt ngưỡng spam trên kênh → tự khóa (`locked_at`), hiện dải đỏ `QrLockedBanner` và chỉ mở lại bằng cách tạo mã mới (`rotate_qr_channel_v4`, mã cũ vô hiệu). Lớp 3: Cloudflare Turnstile → `/api/auth/qr-ticket` cấp vé HMAC ngắn hạn chống dùng lại (`submit_qr_order_v4` 6 tham số có `p_ticket`).
- Link QR chỉ được dựng bằng `QrUrlBuilder`; không hard-code tên miền, không in QR khi kênh tắt hoặc chưa có mã. Nhân viên dùng tài khoản + mã quán; `device_id` nếu có chỉ là metadata audit/idempotency, không phải credential.
- **AI Boom (production & đào tạo):**
  - **Production (`boom-chat`):** app → Supabase Edge Function `boom-chat` (`supabase/functions/boom-chat/`) → OpenAI (khóa chỉ giữ trên server, không vào repo). Định tuyến gồm: số liệu nhanh, hướng dẫn (`assets/boom_help/huong_dan.json`), tư vấn kèm số liệu thật, so sánh chi nhánh (chỉ chủ chuỗi), và 5 nhóm dữ liệu nghiệp vụ (`services/boom_module_data_service.dart`, **chỉ `select`**, kiểm bằng `boom_read_only_guard_test`).
  - **Quyền & cô lập dữ liệu:** AI Boom luôn read-only, không tự tạo hiệu lực kho/tài chính, khử PII trước cloud fallback, có quota/circuit breaker và cô lập theo `store_id`. Vì RLS chỉ chặn theo quán, Boom tự kiểm lại vai trò từ `store_members` + `store_roles.modules` + module đang bật (`resolveBoomPerms`), lỗi đọc quyền = **fail-closed**. `boom_qa_log` không lưu câu trả lời chứa số chuỗi/số module; bản nguyên văn chỉ nằm ở `boom_qa_full` (trang quản trị).
  - **Nhánh tự huấn luyện (BunServer):** Kiến trúc 2 tầng — Tầng 1 RAG SQLite FTS5 và Tầng 2 SFT Qwen2.5 + Unsloth LoRA (`MAX_SEQ_LENGTH = 512`, tuân thủ Zero Verbatim Ingestion, Zero PII, Zero Business Secrets).

### Trang quản trị nền tảng (`/admin`)

- **Truy cập & xác thực riêng:** `https://quannho.lpm.vn/admin/` là trang tĩnh `admin_web/` (tách biệt khỏi Flutter app và Next.js web). Đăng nhập bằng `platform_admin_accounts` (không dùng tài khoản quán); cổng `/api/auth/admin-jwt` (`services/pos_jwt_auth_service.py`) cấp vé 4 giờ với role Postgres riêng `qn_admin` (`token_use='admin'`, chỉ gọi được `admin_*_v1`, có rate-limit riêng; đổi mật khẩu/khóa tài khoản vô hiệu vé cũ). Agent **tuyệt đối không** tự đặt mật khẩu quản trị hay tự cấp/đọc mật khẩu tạm hỗ trợ.
- **Bất biến khóa quán, gói & thu phí:**
  - Khóa quán (`stores.status='locked'`) bị từ chối ở `current_store_id()`, `qn_is_member`, `verify_staff_qr_membership_v4`; trigger `qn_stores_guard_plan_cols` và `qn_store_members_guard_owner` chặn tài khoản quán tự đổi cột gói/trạng thái/chủ quán.
  - Mọi điểm hiển thị giá, nút mua hoặc lời mời mua trong app phải đi qua `billingAllowedHere()` (`lib/core/utils/billing_platform.dart`) — ẩn trên iOS/Android và không đưa giá/thanh toán vào hướng dẫn Boom. Gia hạn Pro chỉ đi qua `qn_billing_apply_order` (`service_role`).
- **Bất biến chỉ số & sức khỏe app:**
  - MRR chỉ tính từ đơn `billing_orders` trả phí thực (không suy đoán số tháng từ khoản ghi tay `set_plan`); phân biệt rõ "Doanh số qua POS" của quán với doanh thu công ty.
  - Nhịp app (`app_device_days`) không lưu IP/tên/SĐT; `AppLogger.uncaught` có giới hạn tần suất và che query/dãy số dài.
  - Mỗi lần cập nhật bản Boom production cần thêm 1 dòng vào `boom_changelog` để trang quản trị khớp thực tế.
- **Chốt an toàn giao diện & vận hành:** Giao diện `/admin/` cấm `innerHTML` (chỉ dùng `textContent`), CSP `'self'` (font tự host ở `admin_web/fonts/`), vé chỉ lưu `sessionStorage`, đăng xuất xóa sạch DOM. Khi chạy thử migration trên staging dùng chung cụm Postgres, **bỏ mọi lệnh cấp vai trò** (`CREATE/ALTER/GRANT ROLE`) để không ảnh hưởng production.
- *(Chi tiết từng đợt triển khai, tên script `db-fix/*.sh` và mốc hoàn tác của `/admin` xem trong `.docs/nhat-ky/2026-10.md` và `.docs/nhat-ky/2026-11.md`.)*

## 3. Phân vai hai graph & Logic vận hành CodeGraph

| Nhu cầu | Công cụ chính | Kết quả cần lấy |
|---|---|---|
| Hiểu hệ thống, module, tài liệu và luồng xuyên miền | Graphify | Community, god node, quan hệ code–docs–schema, câu hỏi kiến trúc |
| Chẩn đoán lỗi, tìm symbol và nguyên nhân | CodeGraph | Source hiện tại, call path, callers, dynamic dispatch, blast radius |
| Xác định file/test bị ảnh hưởng trước và sau khi sửa | CodeGraph | `impact`, `affected`, source và đường gọi |
| Cập nhật bản đồ tổng quan sau thay đổi | Graphify | Graph/report/HTML mới |

Nguyên tắc & Logic vận hành CodeGraph:

- **Đường dẫn thực thi**: Binary CLI đặt tại `/Users/banhbao/.local/bin/codegraph` (luôn ưu tiên đảm bảo `PATH` hoặc gọi trực tiếp qua đường dẫn tuyệt đối khi chạy terminal).
- **Lưu trữ CSDL & WAL**: Database lưu tại `.codegraph/codegraph.db` (backend `node:sqlite`, chế độ full WAL `codegraph.db-wal`), đảm bảo hiệu năng cao và an toàn giao dịch.
- **Trích xuất AST & Đồ thị quan hệ**: CodeGraph phân tích cú pháp AST của Dart (233+ files) và Python (17+ files), lập chỉ mục các classes, methods, functions, constants, imports, và xây dựng đồ thị hai chiều (Callers $\leftrightarrow$ Callees, References, Instantiations).
- **Explore Logic (Khám phá tức thì)**: `codegraph explore "<query>"` kết hợp tìm kiếm ngữ nghĩa symbol + hiển thị trực tiếp source code có số dòng + cây phân nhánh gọi (call path) chỉ trong 1 lệnh duy nhất, giúp tiết kiệm tối đa context window so với việc đọc file thủ công.
- **Impact & Affected Logic (Rà soát ảnh hưởng & Test)**:
  * `codegraph callers "<symbol>"`: Truy vết tất cả các hàm/phương thức cấp trên đang gọi symbol này.
  * `codegraph callees "<symbol>"`: Liệt kê tất cả các phụ thuộc mà symbol này triệu gọi.
  * `codegraph impact "<symbol>"`: Tính toán toàn bộ bán kính ảnh hưởng (blast radius) khi thay đổi một phương thức hoặc model (rất quan trọng với các thay đổi phân quyền trong `StaffService`, `StoreRole`).
  * `codegraph affected <files...>`: Tự động phát hiện các file kiểm thử (`test/**`) bị ảnh hưởng bởi danh sách file source vừa thay đổi.
- **Vòng đời đồng bộ (Sync Lifecycle)**:
  * **Bắt buộc sau mỗi đợt sửa code**: Chạy `/Users/banhbao/.local/bin/codegraph sync .` để quét delta AST và cập nhật nodes/edges mới.
  * Kiểm tra `codegraph status .` phải xác nhận `✓ Index is up to date`.
  * Nếu phát hiện symbol mới chưa nhận hoặc sau tái cấu trúc lớn: Chạy `codegraph index .` để rebuild toàn diện.
- **Cơ chế cầu nối đối chiếu SQL / Supabase (Cross-verification)**:
  * CodeGraph lập chỉ mục client code. Đối với các RPC (`staff_management_v4`, `verify_staff_qr_membership_v4`, `settle_ban_session_v5`), dùng CodeGraph để định vị chính xác vị trí gọi `_sb.rpc(...)` và tham số truyền từ Dart, sau đó đối chiếu chéo 1:1 với định nghĩa hàm trong `supabase/migrations/` và unit test backend/dart.
- **Graphify là bản đồ tổng quan, CodeGraph là kính hiển vi chi tiết**:
  * Không dùng cạnh `INFERRED` hoặc `AMBIGUOUS` của Graphify làm bằng chứng kết luận lỗi.
  * Khi kết quả hai graph khác nhau, ưu tiên source hiện tại do CodeGraph trả về, sau đó kiểm tra schema/migration và test thực tế.

## 4. Chế độ phân tích sâu

Khi dùng Antigravity, ưu tiên chọn reasoning model ở mức **High** hoặc model có nhãn **Thinking** trước khi gọi `/qn`. Workflow này bắt buộc quy trình phân tích sâu, nhưng không thể tự thay đổi model/effort trong model selector.

Luôn bật chế độ phân tích sâu khi công việc liên quan P0, schema/data, phân quyền, nhiều module, retry/concurrency, offline/realtime hoặc chưa rõ nguyên nhân. Trước khi sửa phải tạo một bản phân tích ngắn, có thể kiểm chứng, gồm:

1. Triệu chứng, dữ kiện đã biết và phần chưa biết.
2. Từ 2–4 giả thuyết nguyên nhân, xếp theo khả năng và mức ảnh hưởng.
3. Luồng Graphify ở mức module/domain và luồng CodeGraph ở mức symbol/call path.
4. Đường đi dữ liệu: UI → provider/service/repository → RPC/schema → realtime/cache.
5. Các bất biến phải giữ: `store_id`, auth server-side, RLS, audit, idempotency và không tạo bản ghi trùng.
6. Blast radius: caller/callee, module, migration, test và nền tảng bị ảnh hưởng.
7. Kế hoạch sửa tối thiểu cùng test có thể bác bỏ từng giả thuyết chính.

Không chấp nhận nguyên nhân hợp lý đầu tiên nếu chưa tìm bằng chứng phản chứng. Nếu chưa đủ dữ kiện, ghi rõ `chưa kết luận` và tiếp tục kiểm tra; không đoán rồi sửa. Chỉ báo cáo bằng chứng và quyết định cần thiết.

## 5. Luồng bắt buộc khi tìm hiểu hoặc fix lỗi

### Bước A — Chốt triệu chứng và phạm vi

Ghi rõ:

- Hành vi hiện tại và hành vi mong đợi.
- Module, màn hình, vai trò người dùng và `store_id` liên quan.
- Lỗi xảy ra online/offline, trên nền tảng nào và có tái hiện được không.
- Người dùng đang yêu cầu **chẩn đoán** hay đã cho phép **sửa code**.

Nếu chỉ yêu cầu chẩn đoán, không sửa code/database.

### Bước B — Dùng Graphify để định hướng kiến trúc

Nếu `graphify-out/graph.json` tồn tại, chạy tối đa một truy vấn tổng quan ban đầu:

```bash
graphify query "<luồng nghiệp vụ hoặc các module liên quan đến lỗi>"
```

Chỉ dùng thêm khi thực sự cần:

```bash
graphify path "<khái niệm A>" "<khái niệm B>"
graphify explain "<module hoặc khái niệm>"
```

Mục tiêu của bước này là xác định module, tài liệu, schema và ranh giới hệ thống cần điều tra. Không đọc toàn bộ `graph.json`. Nếu graph chưa có hoặc đang lỗi, ghi nhận rồi tiếp tục bằng CodeGraph; không để Graphify chặn việc sửa lỗi.

### Bước C — Dùng CodeGraph để truy nguyên nguyên nhân

Từ root `quan_nho`, kiểm tra index và ưu tiên một truy vấn đủ cụ thể (sử dụng `codegraph` hoặc binary `/Users/banhbao/.local/bin/codegraph`):

```bash
codegraph status .
codegraph explore "<triệu chứng + màn hình/repository/symbol nghi ngờ + luồng cần lần theo>"
```

Khi cần đào sâu thêm:

```bash
codegraph node "<symbol hoặc file>"
codegraph callers "<symbol>"
codegraph callees "<symbol>"
codegraph impact "<symbol>"
```

CodeGraph phải cung cấp source hiện tại, call path và blast radius. Không grep/read lại những source đã được CodeGraph trả về đầy đủ; chỉ mở thêm phần chưa có trong kết quả.

### Bước D — Đối chiếu nguồn sự thật

Trước khi kết luận nguyên nhân:

1. Đối chiếu source hiện tại và đường gọi.
2. Kiểm tra migration/RPC/RLS liên quan trong `supabase/migrations/`.
3. Mở đúng phần tài liệu nghiệp vụ; không nạp toàn bộ tài liệu dài.
4. Kiểm tra test hiện có và khoảng trống kiểm thử.
5. Phân biệt rõ `đã có`, `có một phần`, `chưa có`, `nợ kỹ thuật`.

Tài liệu định tuyến:

- `.docs/tong-quan.md`: phạm vi và tổng quan sản phẩm.
- `.docs/trien-khai-sap-toi.md`: quyết định nghiệp vụ, hiện trạng và P0/P1/P2.
- `.docs/kien-truc-data.md`: schema và luồng dữ liệu.
- `.docs/kien-truc.md`: kiến trúc kỹ thuật.
- `.docs/tinh-nang.md`: chức năng hiện hành.
- `.docs/lam-viec.md`: quy chuẩn code và giao diện.
- `.docs/deploy_ios_android.md`, `.docs/store_listing.md`: phát hành; phải xác minh vì dễ lỗi thời.
- `maqr.md`: QR Order; đối chiếu migration/source trước khi tin trạng thái triển khai.
- `nhat_ky.md` → `.docs/nhat-ky/YYYY-MM.md`: nhật ký theo tháng; chỉ đọc tháng gần nhất khi công việc liên quan tiến độ hiện tại.

Không coi roadmap hoặc tài liệu cũ là tính năng đang chạy. Nếu tài liệu mâu thuẫn code, nêu rõ mâu thuẫn.

### Bước E — Sửa tối thiểu, đúng nguyên nhân

Chỉ sửa khi người dùng đã yêu cầu triển khai/fix. Bản sửa phải:

- Giải quyết nguyên nhân gốc, không chỉ che triệu chứng.
- Giữ cô lập `store_id`, phân quyền server, audit và idempotency.
- Không làm trùng order, payment, kitchen ticket, stock movement hoặc finance record.
- Không âm thầm mở rộng phạm vi sang module khác.
- Có kiểm thử tương xứng với rủi ro retry, concurrency, crash và mất mạng.

### Bước F — Xác minh và cập nhật hai graph

Sau khi sửa:

```bash
codegraph affected <file đã sửa>
codegraph sync .
codegraph status .
```

Chạy test/lint phù hợp, sau đó cập nhật bản đồ Graphify:

```bash
graphify update .
```

- CodeGraph tự đồng bộ source; `status` phải báo index mới.
- `graphify update .` cập nhật cấu trúc code không cần LLM.
- Nếu thay đổi tài liệu/kiến trúc quan trọng, chạy `$graphify . --update` để cập nhật cả semantic graph và report trực quan.

**Bài hướng dẫn (`.docs/Huong_dan/`, Boom đọc nguyên văn):** đổi màn hình / chữ hiển thị / quy tắc thì
`test/docs/huong_dan_dong_bo_test.dart` báo bài nào trỏ tới file vừa đổi. Rà bài đó theo code mới (tên nút
phải có trong code), rồi:

```bash
dart run tool/xuat_huong_dan_boom.dart          # xuất lại cho Boom (tự chặn lọt tên kỹ thuật)
dart run tool/dong_dau_huong_dan.dart <bài>.md  # đóng dấu bài đã rà
flutter test test/features/ai_assistant/        # bộ câu hỏi kiểm tra Boom
```

Muốn app đang chạy nhận bài mới không cần phát hành: `bash db-fix/dang_huong_dan_boom.sh` (cần bảng
`boom_help_packs`; hỏi Chủ Quán trước khi đăng).

### Bước G — Thay đổi schema/data hoặc thêm module mới

Nếu có migration, RPC, table/column/index/policy mới, thay đổi quan hệ dữ liệu hoặc thêm module/provider/service/repository mới thì bắt buộc:

1. Cập nhật source, migration và tài liệu kiến trúc tương ứng; tối thiểu kiểm tra `.docs/kien-truc-data.md`, `.docs/kien-truc.md` và `.docs/tinh-nang.md`.
2. Đồng bộ và xác nhận CodeGraph nhìn thấy code mới:

```bash
codegraph sync .
codegraph status .
codegraph explore "<module mới + entry point + repository/service + luồng gọi>"
```

3. Nếu file code mới không xuất hiện sau `sync`, chạy `codegraph index .` để rebuild toàn bộ rồi kiểm tra lại. CodeGraph tập trung vào symbol và call path của source; với SQL/schema, phải xác nhận migration trực tiếp và dùng Graphify để bao phủ quan hệ code–docs–schema.
4. Cập nhật Graphify và kiểm tra module/schema mới đã xuất hiện:

```bash
graphify update .
graphify query "<module hoặc thay đổi data mới liên kết với luồng nghiệp vụ nào>"
```

5. Với thay đổi schema, tài liệu hoặc ranh giới kiến trúc, chạy thêm `$graphify . --update` để làm mới semantic graph và report. `graphify-out/` tiếp tục chỉ dùng local, không đưa lên web hoặc Git nếu người dùng không yêu cầu.
6. Không báo hoàn tất nếu một trong hai graph còn stale, module mới không truy vấn được, migration/RLS chưa được kiểm tra hoặc tài liệu kiến trúc chưa khớp source.

## 6. Cách báo cáo kết quả

Báo ngắn gọn theo thứ tự:

1. **Triệu chứng và nguyên nhân gốc.**
2. **Luồng ảnh hưởng:** module → symbol → dữ liệu/test.
3. **File/symbol đã sửa.**
4. **Kiểm thử và kết quả xác minh.**
5. **Trạng thái CodeGraph và Graphify**, đặc biệt khi có schema/data/module mới.
6. **Rủi ro hoặc việc còn lại.**

Không trình bày suy luận của Graphify như sự thật nếu chưa được CodeGraph/source/test xác nhận.
