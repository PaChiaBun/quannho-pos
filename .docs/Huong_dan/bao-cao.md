---
module: report
ten: Báo cáo
phien_ban: 1.0.9+39
cap_nhat: 2026-12-13
nguon:
  - lib/screens/report_screen.dart (9 tab báo cáo, tab Nhân viên hiển thị chấm công + tiền công hằng ngày, bổ sung tab Lương)
  - lib/modules/tinhluong/screens/payroll_report_summary_tab.dart (tab Lương & dải Liên kết Tính Lương ở tab Nhân viên)
  - lib/modules/tinh_gio/bao_cao_tinh_gio.dart (khối "Các hoạt động tính giờ" trong tab Doanh thu)
  - lib/core/repositories/dashboard_repository.dart (get_report_stats/daily_revenue/top_products_for_range_v1, nguồn đơn, tiền huỷ)
  - lib/core/utils/bao_cao_doanh_thu.dart (tab Doanh thu: kỳ để so, nhận xét "Nhìn nhanh", nguồn đơn, tệp Excel)
  - lib/screens/einvoice_report_tab.dart, lib/screens/bill_lookup_section.dart (tab Hóa đơn)
  - supabase/migrations/20261104_topping_bao_cao_v1.sql (Top sản phẩm / danh mục đã bán tách topping chọn kèm món)
---

# Báo cáo

> Xem doanh thu, món bán chạy, lãi lỗ, nhập hàng, lịch sử huỷ, chấm công, voucher và tra cứu / in lại bill — theo ngày, tuần, tháng.

## Ai dùng được
- Người có module **Báo cáo** (mặc định bật; vai trò Quản lý, Thu ngân có sẵn).
- Biểu tượng **"Báo cáo chuỗi cửa hàng"** trên đầu chỉ hiện với **Chủ quán**.
- In lại bill (tab Hóa đơn) cần quyền xem lịch sử đơn.

## Màn hình gồm những gì
- Đầu trang **"Báo cáo"** + ngày; hai thẻ lớn **"Hôm nay"** (doanh thu, số đơn) và **"Tháng N"** (doanh thu lũy kế); dòng **Chi phí**, **Lợi nhuận**, **TB/đơn**. Chưa ghi khoản chi nào trong Thu Chi thì Chi phí ghi **"Chưa ghi"** và Lợi nhuận ghi **"—"** (không báo lời 100%).
- Nút **"Báo cáo chuỗi cửa hàng"** (Chủ quán) và làm mới.
- 9 tab: **Doanh thu**, **Sản phẩm**, **Tài chính**, **Kho**, **Huỷ/Duyệt**, **Nhân viên**, **Lương**, **Voucher**, **Hóa đơn**. Quán bật module **Các hoạt động tính giờ**: tab **Doanh thu** có thêm khối **"Các hoạt động tính giờ"** ở cuối, cùng kỳ đang chọn (lượt chơi, giờ chơi, tiền giờ, giờ đông khách, theo ngày, theo bàn — xem bài Các hoạt động tính giờ). Không bật module thì không có khối này.
- Mỗi tab chọn kỳ **"Hôm nay" / "Tuần này" / "Tháng này"** và nút ‹ › để lùi/tiến (hôm qua, tuần trước…), hoặc chạm nhãn kỳ để chọn ngày/tuần/tháng.
- Máy tính bảng / PC: cột phải luôn là số **của hôm nay**, không đổi theo kỳ đang xem bên trái: **"KPI hôm nay"** (Doanh thu, Số đơn, TB/đơn, Chi phí, Lợi nhuận, Biên LN; chưa có khoản chi thì chỉ hiện "Chi phí: Chưa ghi"), **"Huỷ bàn / huỷ bill hôm nay"** (lượt, tiền huỷ), **"Tháng N (lũy kế)"**.

## Từng tab

### Doanh thu
- Nhân viên nào bán nhiều nhất: xem **"Doanh thu theo thu ngân"** ở tab này.
- In báo cáo doanh thu ra giấy hoặc PDF, in báo cáo cuối ngày: bấm "In báo cáo" ở tab Doanh thu.
- Xem hôm nay, hôm qua, tháng trước bán được bao nhiêu, được nhiêu: mở Báo cáo, tab Doanh thu, chọn kỳ. Trang chủ cũng có "DOANH THU HÔM NAY" cho Chủ quán, Quản lý. Ở Bán hàng, "Đơn gần đây" cũng có tổng hôm nay cho Chủ quán và Quản lý.
- Khung **"Nhìn nhanh"** ở đầu tab: vài câu đọc là hiểu, ví dụ "Hôm nay bán 7,2 triệu, 69 đơn, cao hơn 12% so với thứ Bảy tuần trước (cùng giờ)", giờ hoặc ngày đông nhất, món bán chạy nhất, tiền mặt chiếm bao nhiêu, nguồn đơn chính.
- Thẻ **"Tổng doanh thu …"** (ghi đúng kỳ đang xem: "tháng này", "tháng 10/2026", "tuần 26/10–01/11", "năm 2026"): số đơn, TB/đơn.
- Biểu đồ **"Doanh thu theo giờ"** (hôm nay), **"Doanh thu theo ngày"** (tuần, 30 ngày qua, tháng; biểu đồ tháng ghi số ngày dưới cột: 1, 9, 17, 25, 30) hoặc **"Doanh thu theo tháng"** (xem cả năm: cột T1…T12). Dòng cam dưới tiêu đề ghi **"Cao nhất: …"** (giờ, ngày hoặc cột bán nhiều nhất).
- **"Tóm tắt kỳ này"**: Doanh thu, Số đơn, TB/đơn, **Khách tích điểm** (chỉ đếm khách có số điện thoại ghi vào đơn), kèm tăng/giảm so với kỳ trước.
- **"Theo phương thức thanh toán"** (tiền mặt, chuyển khoản, thẻ, tỷ trọng).
- **"Doanh thu theo thu ngân"** (mỗi người: tiền mặt / chuyển khoản / thẻ).
- **"Số bàn phục vụ theo nhân viên"**.
- **"Món bán chạy"**: 5 món bán nhiều tiền nhất trong kỳ (số phần, doanh thu), không tính tiền giờ của bàn tính giờ. Xem cả danh sách, lọc danh mục: tab Sản phẩm.
- **"Theo nguồn đơn"**, **"Tiền bị trừ"**: xem mục ngay dưới.
- **"Tổng hợp bán hàng theo ngày"** (xem cả năm thì mỗi dòng là T1…T12): bảng Số đơn, Doanh thu, Tiền mặt, Chuyển khoản, Khuyến mại.
- Nút **"In báo cáo"**: in/lưu PDF "BÁO CÁO DOANH THU …" (tóm tắt, phương thức thanh toán, theo thu ngân, chi tiết từng ngày hoặc từng tháng; in được cả kỳ khác).

> Doanh thu tính trên **đơn đã thanh toán** (bán quầy, thanh toán bàn, QR mang đi).

### Xuất file Excel (CSV)
Xuất file Excel, gửi kế toán: tab Doanh thu, bấm nút **"Excel"** (PC ghi "Xuất Excel") cạnh "In báo cáo". App tạo tệp CSV mở được bằng Excel, Google Sheets, theo đúng kỳ đang xem (tóm tắt, so với kỳ trước, tiền mặt / chuyển khoản / thẻ, giảm giá, huỷ, từng ngày hoặc từng tháng, món bán chạy, nguồn đơn) rồi mở bảng chia sẻ để lưu hoặc gửi đi.

### Xem doanh thu 30 ngày qua, cả năm, từ ngày đến ngày
Xem doanh thu nhiều ngày, cả năm, từ ngày này tới ngày kia: tab Doanh thu, ô thứ tư **"Kỳ khác"**, chọn **"30 ngày qua"**, **"Năm …"** hoặc **"Từ ngày… đến ngày…"** (chọn ngày đầu, ngày cuối trên lịch). Thanh dưới ghi kỳ đang xem, nút **"Đổi"** để chọn lại, nút **X** để về Hôm nay. Kỳ dài hơn 2 tháng thì biểu đồ và bảng gộp theo tháng. Kỳ khác chỉ có ở tab Doanh thu.

### Doanh thu tăng hay giảm so với kỳ trước
Bán nhiều hơn hay ít hơn kỳ trước: ô **"Tóm tắt kỳ này"** ghi dưới mỗi số **"tăng …%"** (xanh) / **"giảm …%"** (đỏ) / **"bằng"**; dòng nhỏ trên cùng ghi đang so với gì; khung "Nhìn nhanh" cũng nói một câu. Hôm nay so với cùng thứ tuần trước tới cùng giờ; tuần, tháng đang chạy so với kỳ liền trước, đúng bằng số ngày đã qua; năm so với cùng kỳ năm trước; 30 ngày qua, từ–đến so với số ngày liền trước. Kỳ trước chưa có đơn thì không ghi tăng giảm.

### Tiền giảm giá, tiền huỷ món, bán tại bàn hay mang đi
Ở cuối tab Doanh thu, cùng kỳ đang chọn:
- **"Theo nguồn đơn"**: tiền và số đơn chia theo **Tại bàn** (gồm đơn QR tại bàn đã duyệt vào bàn), **Bán ở quầy**, **QR mang đi**.
- **"Tiền bị trừ"**: **Giảm giá, voucher** (số đơn được giảm, tiền giảm) và **Huỷ món, huỷ bàn** (số lượt, tiền huỷ) trong kỳ. Doanh thu ở trên đã trừ giảm giá; món, bàn bị huỷ không tính vào doanh thu. Xem chi tiết từng lượt huỷ: tab Huỷ/Duyệt.

### Sản phẩm
- Món nào bán chạy, lời nhiều nhất coi ở đây (tab Doanh thu chỉ có 5 món đầu): tab này xếp theo doanh thu, chưa xếp theo tiền lời. Muốn xem % lãi từng món: Kho Chuyên Nghiệp, phần Công thức.
- Lọc theo danh mục; **"Top sản phẩm bán chạy"**: số phần, giá trung bình/phần, doanh thu; xếp theo doanh thu, thanh màu dưới mỗi món dài theo doanh thu.
- Topping chọn kèm món cũng có dòng riêng; lọc **"Topping"** để xem riêng.

### Tài chính
- Xem quán lời hay lỗ theo kỳ: thẻ **"LỢI NHUẬN"** / **"ĐANG LỖ"**: Thu nhập, Chi phí, Biên LN.
- **"Kết quả kinh doanh"**: I. Doanh thu từ bán hàng (Tiền hàng; dòng "Tiền thuế GTGT (app chưa tính)" hiện "—" vì app không tính thuế) – II. Chi phí (theo danh mục) – III. Lợi nhuận (I − II), kèm cột **"%"** (tỷ trọng so với doanh thu, ghi kiểu "56,2%"; chưa có thu ghi "—").
- Nhận xét tăng/giảm so với kỳ trước ("Thu nhập tăng X% so với kỳ trước"); kỳ chưa hết thì so cùng khoảng giờ của kỳ trước (1 giờ sáng so với 0:00–1:00 hôm qua), không báo "giảm 100%" mỗi sáng.

> Số liệu lấy từ **Thu Chi** — mọi lưu ý của Thu Chi áp dụng ở đây (ví dụ lương phải ghi tay mới vào chi phí; đơn trả bằng ví không tính vào sổ Thu Chi vì tiền đã ghi thu lúc nạp ví).

### Xem lãi, xem lời ở đâu
Xem lãi ở đâu, báo cáo lãi gộp xem ở đâu, đã nhập giá vốn sao báo cáo chưa thấy lời:
- Lời cả quán: tab **Tài chính**, lấy từ Thu Chi (thu − chi), không dùng giá vốn món; phải ghi đủ khoản chi thì mới sát.
- Lời từng món: Báo cáo chưa có cột này, kể cả khi đã nhập giá vốn. Hỏi Bé Boom, Bé Boom tính theo giá vốn đã nhập. Món có công thức thì xem "Lãi gộp" ở Kho Chuyên Nghiệp, phần Công thức.

### Xem doanh thu theo thứ
Xem doanh thu theo thứ ở đâu: Báo cáo có biểu đồ theo ngày, chưa gộp theo thứ. Hỏi Bé Boom, Bé Boom tính sẵn theo thứ.

### Kho
- Cần bật module Kho ("Module Kho đang tắt — Bật module Kho trong Cài đặt để xem báo cáo nhập hàng").
- **"Nhập hàng <kỳ>"**: số phiếu nhập; **"Sản phẩm nhập nhiều nhất"**.

### Huỷ/Duyệt
- Xem lịch sử huỷ món / huỷ bàn / huỷ hoá đơn và ai duyệt. **"Nhật ký hủy / duyệt"**: tổng tiền thất thoát do huỷ trong kỳ (ghi đúng kỳ đang xem: "hôm nay", "hôm qua" hoặc ngày cụ thể), số lượt huỷ "được kiểm toán".
- Mỗi dòng: **Huỷ bàn / Huỷ hoá đơn / Huỷ món**, người **yêu cầu**, người **duyệt**, **lý do**, số tiền.
- Chạm **"Nhấn để xem chi tiết món huỷ (N)"**: từng món, số lượng, đơn giá, **"Đã trừ hao hụt"** / **"Không trừ kho"**, **"Tổng tiền huỷ"**.

### Nhân viên
- Mặc định mở kỳ **"Hôm nay"** (chuyển được sang **"Tuần này" / "Tháng này"** hoặc lùi từng ngày) để Chủ quán xem ngay hôm đó nhân viên đang làm bao nhiêu giờ và bao nhiêu tiền.
- Khi bật module **Tính Lương** và có quyền xem báo cáo lương: đầu tab hiện thẻ **"TIỀN CÔNG NHÂN VIÊN"** tổng hợp tiền công tạm tính của ngày/kỳ đang xem (tách rõ **Đã chốt** và **Đang chạy LIVE** nếu có người đang trực, kèm nút mở nhanh **"Báo cáo lương"**, **"Cấu hình"** và thanh cảnh báo **"Cài ngay"** nếu còn nhân viên chưa cài mức lương).
- Bốn thẻ tổng quan ngang: **Ca làm**, **Giờ công** (đã tính phút cộng/trừ của quản lý), **Đi trễ**, **Lệch vị trí**.
- Từng người trong mục **"Nhân sự trong kỳ"**: nhãn **"Đang làm"** (nếu đang trong ca), số ca, số giờ, **tiền công tạm tính**, các nhãn trạng thái (**"N ca chỉnh giờ"**, **"N OT chờ duyệt"**, **"N quên chốt"**, **"N trễ"**, **"N ca lệch"**, **"N ko GPS"** hoặc **"Đầy đủ"**).
- Chạm vào một nhân viên để xem danh sách từng ca trong ngày/kỳ, tiền từng ca và toàn bộ **Lịch sử điều chỉnh minh bạch** (ai chỉnh, cộng/trừ bao nhiêu phút, lý do). Muốn cộng/trừ giờ hoặc sửa ca thì thao tác trực tiếp tại module **Chấm công**.

### Lương
- Cần bật module **Tính Lương** ("Module Tính Lương đang tắt — Bật module Tính Lương trong Cài đặt để xem báo cáo lương và quỹ lương tại đây") và có quyền xem báo cáo lương toàn quán (người chưa có quyền thấy **"Bạn không có quyền xem báo cáo lương"**).
- Thẻ **"BÁO CÁO QUỸ LƯƠNG"**: hiển thị tổng quỹ lương kỳ gần nhất, số nhân viên đã cài lương, số kỳ lương đã chốt trả; có lối tắt mở thẳng **"Báo cáo lương chi tiết"**, **"Cấu hình lương"** (nếu có quyền thiết lập lương) và **"Sổ Tính Lương"**.
- **"Các kỳ lương gần đây"**: chạm vào từng kỳ để mở chi tiết phiếu lương.
- Lưu ý: trả lương chưa tự trừ vào Thu Chi — cần ghi tay khoản chi ở Thu Chi (danh mục **"Lương nhân viên"**) để tab Tài chính khớp lợi nhuận.

### Voucher
- Xem voucher / mã giảm giá đã dùng: số lần dùng là **Tổng đơn áp mã**, **Tổng tiền giảm**; danh sách theo mã: Mã đơn / Bàn, Nhân viên, Thời gian, Giảm giá.

### Hóa đơn
- Khách nói tính dư, tính thiếu tiền: tra đúng bill ở đây xem từng món và số tiền.
- Kỳ **"Hôm nay"** có thanh ‹ › để lùi về hôm qua hoặc chạm vào ngày để chọn (sau 0 giờ vẫn in lại được bill tối qua). Từ Bán hàng › "Đơn gần đây" (hôm nay chưa có đơn), nút "Xem bill hôm qua" mở thẳng tab này ở ngày hôm qua.
- **"Tra cứu & in lại bill"**: tìm bill đã thanh toán theo số đơn, tên bàn (không cần dấu) hoặc số tiền; chạm để xem chi tiết (bảng mở ngay, món giống nhau gộp một dòng, có topping); nút máy in để **in lại** (bill có dòng "BẢN IN LẠI", có topping, món giống nhau gộp một dòng, ghi nhật ký người in). Màn này tải đủ bill trong kỳ đang chọn (tối đa 20.000 bill); không thấy bill thì chọn đúng ngày của bill.

## Lỗi thường gặp
| Thấy gì | Vì sao | Làm gì |
|---|---|---|
| "Chưa có giao dịch hôm nay" / "Chưa có doanh thu kỳ này" | Chưa có đơn đã thanh toán | Kiểm tra kỳ đang chọn |
| "Module Kho đang tắt" | Chưa bật Kho | Bật module Kho |
| "Không tải được nhật ký kiểm toán" / "Không tải được dữ liệu kho" | Mạng / máy chủ | Bấm "Thử lại" |
| Lợi nhuận khác Thu Chi | Hai màn đang xem kỳ/quỹ khác nhau | Chọn cùng kỳ; Thu Chi xem "Tất cả" quỹ |
| "In báo cáo thất bại. Hãy chụp lại báo chủ app." | Lỗi tạo PDF / máy in | Thử lại hoặc lưu PDF |
| Không thấy nút Báo cáo chuỗi | Không phải Chủ quán | — |
| Nhân viên không thấy nút, ô Báo cáo | Vai trò chưa có module Báo cáo | Chủ quán thêm module ở "Tạo / sửa vai trò" |
| Không tìm thấy bill cũ ở tab Hóa đơn | Kỳ đang chọn không chứa ngày của bill | Chọn đúng ngày của bill |

## Liên quan module khác
- **Bán hàng / Quản lý Bàn / QR**: nguồn doanh thu.
- **Thu Chi**: nguồn tab Tài chính và chi phí.
- **Kho hàng**: phiếu nhập.
- **Quản lý Bàn**: nhật ký huỷ.
- **Chấm công**: tab Nhân viên.
- **Tính Lương**: tab Lương và dải Liên kết Tính Lương ở tab Nhân viên.
- **Khách hàng**: tab Voucher.
- **Báo cáo chuỗi**: so sánh nhiều cửa hàng (Chủ quán).

## Ghi chú cho Chủ Quán (không đưa cho khách)

### Khác biệt với bản app cũ (cho Chủ Quán)
- "Tra cứu & in lại bill" chỉ có từ bản phát hành sau 22/10/2026. App cũ chỉ tải 500 bill mỗi kỳ — quán đông xem tháng có thể không thấy bill cũ; cập nhật app hoặc chọn kỳ ngắn hơn. Bản mới tải tối đa 20.000 bill/kỳ.
- App cũ tính trùng đơn trả bằng ví khi xem "Tất cả" (vừa khoản nạp ví vừa khoản bán bằng ví) — bản mới đã sửa.

1. **[SỬA 23/10 — app chưa phát hành]** Dòng thuế GTGT trong "Kết quả kinh doanh" trước ghi cố định **0đ** (dễ hiểu là đã tính, thuế bằng 0). Nay ghi **"2. Tiền thuế GTGT (app chưa tính)"** với giá trị **"—"**. App vẫn **không tính thuế**; "Tiền hàng" = toàn bộ doanh thu.
2. Tab Tài chính dựa trên Thu Chi nên kế thừa các lỗi số liệu đã ghi ở bài Thu Chi: ví tính hai lần ở "Tất cả" (đã sửa trong app mới 23/10, chưa phát hành), lương chưa tự ghi chi (chờ quyết). "Giá vốn NL" khi huỷ món: app bản mới (sau 23/10/2026, chưa phát hành) không ghi nữa; 58 phiếu cũ của Kay (ghi trùng thật) đã gạch bỏ trên production 23/10 (lưu ở `finance_record_deletions`, khôi phục được); 6 phiếu của 3 quán nhỏ đã khôi phục lại vì không phải ghi trùng.
3. Bàn bị đóng bằng nút "X" cũ (trước khi vá 22/10) **không có trong nhật ký Huỷ/Duyệt** vì không ghi audit — số "thất thoát do huỷ" của các kỳ trước có thể thấp hơn thực tế.
4. Quyền `report.view` không chặn tab nào trong màn Báo cáo — ai vào được là xem được mọi tab (kể cả doanh thu theo thu ngân, lợi nhuận). Nhưng nó **mở thêm** tab Báo cáo ở thanh điều hướng (`main.dart:1244,1275`) cho vai trò có quyền này dù không được giao module Báo cáo; Thu ngân luôn có tab này (fail-safe).
5. Tab Voucher tra cứu tên nhân viên bằng nhiều truy vấn nối tiếp; kỳ dài có thể chậm.
6. **[ĐÃ SỬA 23/10 — chưa phát hành]** Tra cứu bill trước giới hạn 500/kỳ; nay tải theo trang 1.000 tới `kBillLookupLimit = 20000`, bỏ dòng trùng nếu có bill mới vào giữa lúc tải. "Kết quả kinh doanh" trước chỉ cộng 1.000 phiếu Thu Chi (quán đông thiếu số) — đã sửa, xem `thu-chi.md` mục 2b.
7. **[ĐÃ SỬA 04/11 — CHỜ ÁP DB] Topping chọn kèm món không được đếm.** Topping chọn ở "Tùy chọn" (Bàn, QR) nằm trong `order_items.modifiers_json` của dòng món, không thành dòng đơn riêng; `get_top_products_for_range_v1`, `get_sold_categories_for_range_v1` và `boom_sales_raw_v1` chỉ cộng dòng đơn → trân châu chỉ được đếm khi bán lẻ ở quầy (báo thiếu), tiền topping cộng vào món chính (quán demo 03/11: Trà đào 6 phần 215.000 đ, TB 35.833 đ/phần; đúng là 210.000 đ + trân châu 1 phần 5.000 đ), bộ lọc không có "Topping". Migration `20261104_topping_bao_cao_v1.sql` tách mỗi topping thành dòng riêng (bàn: `qty` = tổng dòng; QR: `quantity` × số món — cùng cách trừ kho), tiền = giá × số phần, trừ khỏi món chính (tổng không đổi); đơn cũ còn lưu topping nên số các kỳ trước cũng đúng lại. App (đường dự phòng khi gọi máy chủ lỗi, bộ lọc danh mục, Boom trên máy) tính cùng cách (`toppingSales` trong `string_utils.dart`). Bản sao cục bộ: bản cũ test FAIL (Trà 235.000), bản mới PASS; 50.000 dòng món chạy ~0,13 giây (cũ ~0,05). Áp: Chủ Quán chạy `db-fix/topping_bao_cao_ap_dung.sh` (`DRYRUN=1` để thử). QC 04/11: đơn QR thật (`qr_price_items_v4` dựng lại) ghi topping `{"id","price","quantity"}` KHÔNG có "type" — bản đầu lọc `type = 'topping'` nên vẫn sót topping QR; nay nhận cả dạng có "quantity" (tuỳ chọn hương vị không có cả hai), bước lọc nhanh đổi từ chữ "topping" sang khoá "id"; test dùng đúng dạng QR thật.
