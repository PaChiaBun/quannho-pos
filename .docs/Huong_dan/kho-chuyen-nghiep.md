---
module: kho_pro
ten: Kho Chuyên Nghiệp
phien_ban: 1.0.9+39
cap_nhat: 2026-12-13
nguon:
  - lib/modules/kho_chuyen_nghiep/screens/*.dart (kho_chuyen_nghiep_screen, dashboard, ingredient_list, recipe_list/detail/form, production_order, stock_count, stock_count_history, stock_waste, stock_transfer, report)
  - lib/modules/kho_chuyen_nghiep/repository/kho_chuyen_nghiep_repository.dart
  - lib/modules/kho_chuyen_nghiep/models/kho_pro_models.dart
  - lib/modules/kho_chuyen_nghiep/providers/kho_chuyen_nghiep_providers.dart
  - supabase/migrations/20261213_kho_chuyen_nghiep_nang_cap_v1.sql (giá vốn lịch sử, modifier Size/Extra, sub-recipe, sản xuất thực thu + hoàn tác, kiểm kê v2, đối soát, BCG, HSD, chuyển kho chuỗi)
---

# Kho Chuyên Nghiệp

> Công thức món (định lượng nguyên liệu, công thức con & Size/Extra), tự trừ nguyên liệu và chụp giá vốn khi bán, pha chế/sơ chế bán thành phẩm (cốt trà, nước dùng…), kiểm kê 2 đơn vị & kiểm mù, ghi hao hụt, cảnh báo hạn sử dụng (HSD), gợi ý đặt hàng theo Par Level, đối soát thất thoát, phân tích thực đơn BCG và chuyển kho giữa các chi nhánh.

Dùng **cùng danh sách hàng** với module Kho hàng: nguyên liệu, bán thành phẩm và món tạo ở Kho hàng (hoặc tạo nhanh ngay trong Kho Chuyên Nghiệp).

## Ai dùng được
- Người có module **Kho Chuyên Nghiệp** (mặc định **tắt**, Chủ quán bật ở mục "Chức năng" trên Trang chủ). Quán mới tạo, các vai trò có sẵn (Thu ngân, Nhân viên, Bếp) đều **chưa** có module này; Chủ quán thêm module cho vai trò bất kỳ ở **Nhân viên → Vai trò** (mẫu gợi ý "Kho hàng" khi tạo vai trò mới có sẵn Kho Chuyên Nghiệp).
- **4 quyền hành động chi tiết** (cài ở **Nhân viên → tab Phân quyền → Hành động nhạy cảm**):
  1. **Xem giá vốn & Food Cost**: Chủ quán và Quản lý mặc định có; nhân viên Bếp/Bar/Kho mặc định **tắt** — tự động ẩn toàn bộ giá vốn, lãi gộp và khoá tab Đối soát / BCG.
  2. **Quản lý công thức**: tạo, sửa, nhân bản, xoá công thức.
  3. **Sản xuất, hao hụt & đếm kho**: chạy lệnh sản xuất, ghi hao hụt và đếm số lượng kiểm kê.
  4. **Duyệt lệch kiểm kê & hoàn tác SX**: tắt chế độ kiểm mù, duyệt phiếu kiểm kê và hoàn tác lệnh sản xuất đã hoàn thành (mặc định chỉ Chủ quán & Quản lý).

## Màn hình gồm những gì
Tiêu đề **"Kho Chuyên Nghiệp"**, các nút trên đầu trang: **"Kiểm kê kho"**, **"Ghi hao hụt"** và menu **⋮** (**"Lịch sử kiểm kê"**, **"Chuyển kho chuỗi"**, **"Phương pháp giá vốn"**). Trên Tablet/PC có thêm thanh bên phải tương tác để chuyển tab, thao tác nhanh và xem nhanh cảnh báo. Năm tab:
- **"Tổng quan"** — 4 thẻ KPI (Công thức, SX hôm nay, NL & Bán TP, Sắp hết kho), chip đổi **Phương pháp tính giá vốn** (**Giá nhập gần nhất** hoặc **Bình quân gia quyền — WAC**), dải nhắc **món POS chưa có công thức**, mục **Cảnh báo HSD** (lô nhập & mẻ SX sắp hết hạn / quá hạn kèm nút ghi huỷ), mục **Cần đặt hàng** (tính số ngày còn đủ dùng + đề xuất số đặt theo **Par Level** + nút **Tạo phiếu nhập** 1 chạm), **"Lệnh sản xuất hôm nay"** (đơn vị `mẻ`) và **"Công thức gần đây"**.
- **"Nguyên liệu"** — lọc **Tất cả / Nguyên liệu / Bán TP / Sắp hết / Hết**, kèm tồn (ghi như Kho hàng, vd "88 hộp + 666 ml", không làm tròn) và nhãn **"Còn" / "Sắp hết" / "Hết"**; chạm từng dòng để mở **Thẻ kho (lịch sử xuất nhập)**, danh sách công thức liên quan, **Nhập nhanh** (cảnh báo khi giá tăng ≥ 10%) và **Cài định mức** (Min, Par Level, Hạn dùng).
- **"Công thức"** — tìm kiếm, lọc theo nhóm & **Món chưa có công thức**; xem **Giá vốn**, **Giá bán**, **Lãi gộp**, **Tỉ lệ giá vốn** (food cost, %) khi có quyền xem giá vốn; nút **Nhân bản** công thức nhanh; chạm vào công thức có công tắc **Chế độ Bếp / SOP** (ẩn toàn bộ giá tiền, nhân nhanh định lượng `×1 / ×2 / ×3 / ×5 / ×10` và tích hoàn thành từng bước chế biến).
- **"Sản xuất"** — lệnh sản xuất theo ngày, lọc trạng thái, nút **Prep List (Chuẩn bị NL)** tổng hợp tổng lượng nguyên liệu cần rút cho các lệnh chờ và báo dòng thiếu kho; khi bấm **Hoàn thành** có thể nhập **Sản lượng thực thu**; Chủ quán/Quản lý có nút **Hoàn tác** lệnh đã làm (ghi lý do).
- **"Báo cáo"** — chọn **Từ → Đến** (hoặc nút nhanh 7 ngày / 30 ngày), gồm 4 tab:
  1. **"Đối soát & FC"**: Doanh thu, **Giá vốn lý thuyết** vs **Giá vốn thực tế ước tính**, chênh lệch thất thoát, **% Food Cost lý thuyết vs thực tế**, phân tích hao hụt theo lý do và top nguyên liệu thất thoát.
  2. **"Thực đơn (BCG)"**: Ma trận 4 nhóm F&B — **Ngôi sao (Star)**, **Bò sữa (Plowhorse)**, **Ẩn số (Puzzle)**, **Cần xem lại (Dog)** kèm gợi ý hành động.
  3. **"Tiêu thụ"**: hai mục **"Dùng khi bán"** (ưu tiên giá vốn chụp tại thời điểm bán) và **"Dùng cho lệnh sản xuất"**.
  4. **"Sản lượng"**: thống kê tổng số mẻ và sản lượng theo công thức. Ô tìm nguyên liệu / công thức / mặt hàng (Kiểm kê, Ghi hao hụt) không cần dấu.

## Các việc thường làm

### 1. Chuẩn bị nguyên liệu (ở Kho hàng)
1. Kho hàng → **"Thêm sản phẩm"**, danh mục **"Nguyên liệu"** hoặc **"Bán thành phẩm"**, đơn vị theo cách mua (gói, lon, kg…), giá vốn.
2. Nguyên liệu mua theo gói/lon nhưng công thức dùng g/ml: khai **"Quy cách pha chế"** (vd 1 gói = 500 g, 1 lon = 385 g). Có thể khai thêm tồn tối thiểu, tồn mục tiêu (Par) để gợi ý nhập thêm và thời gian bảo quản (giờ). Nếu thiếu quy cách, form công thức sẽ nhắc lệch đơn vị và giá vốn có thể sai.

### 2. Tạo công thức món
Muốn mỗi ly / phần bán ra tự trừ nguyên liệu (cà phê, sữa, thịt…) trong kho: tạo công thức cho món và gắn với món bán.
1. Tab **"Công thức"** → **"Tạo công thức"**.
2. **"Thông tin món"**: **"Tên món *"**, mô tả, danh mục, **khẩu phần** (số + đơn vị: phần, tô, đĩa, ly, g, kg, ml, lít), **Hạn dùng mẻ (giờ)** (nếu là bán thành phẩm) và **Các bước chế biến (SOP)**.
3. **"Gắn menu POS"** → ô chọn có tìm kiếm để **"Chọn sản phẩm bán hàng tương ứng"** (hoặc bấm **"Tạo nhanh Bán thành phẩm"**). Gắn rồi app ghi "Khi bán "<món>" → tự động trừ kho".
4. **"Định lượng nguyên liệu"** → **"Thêm nguyên liệu"**: chọn từ **Nguyên liệu** hoặc tab **Công thức con (Sub-recipe)**, nhập **"Số lượng"**, **"Đơn vị"** (gram, kg, ml, lít, hộp, lon, chai, gói, chiếc, cái, muỗng, chén, phần, ly). App tính "= <chi phí>" từng dòng.
5. **"Hao phí sơ chế"** (%): phần mất khi rửa, lặt, cắt gọt. Ví dụ công thức cần 200 g rau, hao phí 20% → kho trừ 200 ÷ 0,8 = 250 g. Bấm **"Hao phí sơ chế là gì?"** để xem bảng gợi ý (rau 15–25%, thịt 10–20%, tôm 35–45%…).
6. **"Định lượng Tùy chọn (Size / Extra)"** (khi món gắn POS có Modifier): chỉnh hệ số nhân công thức cho Size (vd Size L = ×1.5, Size S = ×0.75) hoặc gắn thêm nguyên liệu phụ (vd Thêm shot = +18 g cà phê).
7. Xem **"Giá vốn/phần"** → **"Lưu công thức"** (hoặc **"LƯU"** góc trên).

> Mỗi lần **thanh toán** món đã gắn công thức (Bán hàng, Bàn, QR mang đi), máy chủ tự trừ từng nguyên liệu theo định lượng (chia đúng khẩu phần, đệ quy công thức con, nhân hệ số Size & cộng NL phụ Extra, có quy đổi đơn vị và hao phí) và **chụp cố định giá vốn ngay tại thời điểm bán**. Gửi bếp chưa trừ.
> Trên màn Bán hàng & Quản lý Bàn, nếu nguyên liệu của món chỉ còn đủ làm ≤ 5 phần, món hiện nhãn cảnh báo mềm (**`Thiếu NL`** / **`~N`**) mà **không khoá bán hàng**.

### 2a. Bớt phần ăn, sửa công thức
Giảm định lượng món, bớt phần ăn: món đã có công thức thì ở tab **"Công thức"** mở menu ba chấm trên công thức → **"Chỉnh sửa"** (hoặc **"Nhân bản"** để tạo biến thể mới), sửa **"Số lượng"** ở **"Định lượng nguyên liệu"** rồi lưu, giá vốn/phần tính lại. Món chưa có công thức thì việc cân lại phần ăn làm ở bếp, xong sửa ô "Giá vốn (đ)" của món ở Kho hàng.

### 3. Bán thành phẩm: pha cốt, nấu nước dùng (lệnh sản xuất)
Ví dụ minh hoạ: nguyên liệu **Trà đen khô** (gói, 1 gói = 500 g) → pha **"Cốt trà"** (bán thành phẩm, ml): 1 mẻ = 10 lít từ 500 g trà. Món Trà chanh dùng 200 ml cốt.
1. Kho hàng: tạo "Cốt trà", danh mục **Bán thành phẩm** hoặc **Nguyên liệu**, đơn vị ml (hoặc tạo nhanh ngay trong form công thức).
2. Công thức "Cốt trà": khẩu phần **10 lít**, hạn dùng vd **24 giờ**, nguyên liệu 500 g trà, **gắn** với sản phẩm "Cốt trà". Form báo: "Hoàn thành lệnh sản xuất 1 mẻ → nhập 10000 ml "Cốt trà" vào kho."
3. Công thức món Trà chanh: dùng **200 ml Cốt trà** thay vì trà khô.
4. Mỗi lần pha: tab **"Sản xuất"** → xem **Prep List (Chuẩn bị NL)** nếu có nhiều lệnh chờ → **"Tạo lệnh SX"** → chọn **"Công thức *"**, số mẻ → xem "Tổng giá vốn ước tính" → **"Tạo lệnh sản xuất"**.
5. Bấm **"Bắt đầu"**, pha xong bấm **"Hoàn thành"** và nhập **Sản lượng thực thu** (mặc định bằng sản lượng chuẩn của mẻ). Hệ thống trừ trà, **cộng đúng sản lượng thực thu vào kho**, tính lại giá vốn theo thực thu và tự gắn hạn sử dụng (HSD).
6. Thiếu nguyên liệu: hỏi **"⚠️ Thiếu nguyên liệu"** → **"Vẫn hoàn thành"** hoặc **"Huỷ"**.
7. **"Hủy lệnh"**: lệnh chuyển "Đã hủy", **kho không đổi**. Nếu lệnh đã hoàn thành nhầm, Chủ quán / Quản lý bấm **"Hoàn tác"** và ghi lý do để khôi phục kho nguyên tử.

> Bấm "Hoàn thành" hoặc "Hoàn tác" nhiều lần không trừ/cộng thêm. Mọi bước chạy trong một giao dịch ở máy chủ: lỗi giữa chừng thì không thay đổi gì.

### 4. Kiểm kê kho
1. Nút **"Kiểm kê kho"** → màn **"Kiểm kê kho"**. Lọc **Tất cả / Nguyên liệu / Hàng bán**, ô **"Tìm mặt hàng..."**. Món bán theo công thức không có trong danh sách (màn ghi "Ẩn N món bán theo công thức"): bán là trừ nguyên liệu nên đếm nguyên liệu của món là đủ.
2. Bật chế độ **Kiểm mù (Blind Count)** nếu muốn ẩn cột tồn sổ sách để nhân viên đếm trung thực (nhân viên chưa có quyền **Duyệt lệch kiểm kê & hoàn tác SX** sẽ luôn ở chế độ kiểm mù).
3. Mỗi mặt hàng có quy cách pha chế hiện **2 ô nhập tách biệt** (ví dụ `hộp` + `ml` hoặc `lon` + `g`); mặt hàng thường nhập trực tiếp số đếm được vào ô **"Thực tế"** theo đơn vị kho. Có thể bấm **"Lưu nháp"** để đếm dở rồi quay lại làm tiếp sau.
4. Bấm **"Hoàn tất kiểm kê (N đã đếm)"** → xem danh sách lệch kèm **giá trị tiền lệch** (chỉ hiện với người có quyền xem giá vốn) → **"Xác nhận"**.
5. Hệ thống áp **phần chênh lệch** lên tồn hiện tại — bán hàng xen giữa lúc đếm không bị ghi đè. Xem lại các đợt kiểm kê trước tại menu **⋮ → Lịch sử kiểm kê**.

### 5. Ghi hao hụt
1. Nút **"Ghi hao hụt"** → chọn **"Mặt hàng"**.
2. Lý do: **"Đổ bỏ / hao hụt"**, **"Hết hạn"**, **"Hư hỏng"**, **"Đổ vỡ"**, **"Mất / thất thoát"**.
3. **"Số lượng hao hụt"** — chọn đơn vị kho hoặc đơn vị quy cách (vd ml cho lon sữa).
4. **"Ghi chú (tuỳ chọn)"** → **"Ghi hao hụt"**. Xem lại ở **"Hao hụt gần đây"** (mỗi dòng có thời điểm ghi nhận).
5. Hao hụt chỉ trừ tồn, **không** ghi thu chi, nhưng được tổng hợp đầy đủ trong tab **Báo cáo → Đối soát & FC**.

### 6. Xem giá vốn và lợi nhuận món
- Chạm một công thức: xem **"Giá vốn/phần"** (hoặc đơn giá từng đơn vị khẩu phần), **"Tồn kho đủ nấu"**, bảng nguyên liệu – số lượng – chi phí, **"Food Cost Ratio"** và thanh so sánh **Giá vốn / Lãi gộp**. Có công tắc chuyển sang **Chế độ Bếp / SOP** (ẩn tiền, nhân mẻ `×1..×10`, tích từng bước làm).
- Mở tab **"Báo cáo"**: xem **Đối soát & FC** (chênh lệch thực tế vs lý thuyết, % Food Cost) và **Thực đơn (BCG)** (Ngôi sao, Bò sữa, Ẩn số, Cần xem lại).
- Có thể đổi **Phương pháp tính giá vốn** giữa **Giá nhập gần nhất** và **Bình quân gia quyền (WAC)** ngay trên Tổng quan hoặc menu **⋮**.
- Food cost quán F&B thường nhắm 25–35% [tham khảo ngành, tuỳ mô hình quán].

### 7. Hạn sử dụng (HSD) & Gợi ý nhập bổ sung (Par Level)
- Khi tạo **Phiếu nhập hàng**, có thể ghi **HSD** cho từng dòng; nếu đơn giá tăng từ **+10%** trở lên so với lần trước, app báo màu vàng ngay trên dòng đó.
- Ở tab **"Tổng quan"**, danh sách lô sắp hết hạn gom cả lô nhập kho lẫn mẻ sản xuất còn trong vòng 7 ngày (hoặc đã quá ngày).
- Mục gợi ý nhập bổ sung tự tính tốc độ tiêu thụ 7 ngày gần nhất → hiển thị số ngày còn đủ bán và số lượng nên nhập thêm theo **Par Level**; bấm **"Tạo phiếu nhập"** để mở ngay Phiếu nhập hàng đã điền sẵn số lượng.

### 8. Chuyển kho nội bộ giữa các chi nhánh
- Dành cho **Chủ quán** sở hữu từ 2 cửa hàng trở lên: mở menu **⋮ → Chuyển kho chuỗi** (hoặc nút trên thanh bên phải Tablet/PC).
- Chọn chi nhánh nhận, thêm nguyên liệu / bán thành phẩm và số lượng chuyển → xác nhận. Máy chủ tự trừ kho chi nhánh xuất, cộng kho chi nhánh nhận (tự tạo mặt hàng mới nếu chi nhánh nhận chưa có) và lưu lịch sử phiếu chuyển.

## Lỗi thường gặp
| Thấy gì | Vì sao | Làm gì |
|---|---|---|
| Cảnh báo vàng lệch đơn vị trong form công thức | Đơn vị công thức (g/ml) không quy đổi được sang đơn vị kho (gói/lon) | Khai "Quy cách pha chế" cho nguyên liệu ở Kho hàng |
| Giá vốn/phần cao bất thường (gấp ~1.000 lần) | Thiếu quy cách khi kho tính gói/lon | Khai quy cách rồi mở công thức lưu lại |
| Bán món mà nguyên liệu không giảm | Công thức chưa **gắn menu POS** | Sửa công thức, chọn sản phẩm bán hàng (hoặc xem dải "Món POS chưa có công thức" ở Tổng quan) |
| Tồn nguyên liệu âm | Bán nhiều hơn tồn, chưa nhập hàng / kiểm kê | Nhập hàng hoặc kiểm kê |
| Hoàn thành lệnh mà bán thành phẩm không tăng | Công thức không gắn sản phẩm, hoặc sản phẩm gắn không phải Nguyên liệu/Bán thành phẩm | Gắn đúng sản phẩm loại Nguyên liệu hoặc Bán thành phẩm |
| Tab "Đối soát & FC" hoặc "Thực đơn (BCG)" hiện ổ khoá | Vai trò chưa có quyền **Xem giá vốn & Food Cost** | Chủ quán bật quyền này ở Nhân viên → tab Phân quyền |
| Không tắt được "Kiểm mù" hoặc không thấy nút "Hoàn tác" SX | Chỉ Chủ quán / Quản lý (hoặc vai có quyền **Duyệt lệch kiểm kê & hoàn tác SX**) mới thao tác được | Nhờ Quản lý / Chủ quán duyệt hoặc cấp quyền |
| "Công thức của lệnh này không còn tồn tại, không thể hoàn thành." | Công thức đã bị xoá | Hủy lệnh, tạo công thức và lệnh mới |
| Nguyên liệu không hiện ở tab Nguyên liệu | Mặt hàng không thuộc danh mục "Nguyên liệu" hoặc "Bán thành phẩm" | Kho hàng → sửa mặt hàng, đổi danh mục sang Nguyên liệu hoặc Bán thành phẩm |

## Liên quan module khác
- **Kho hàng**: tạo nguyên liệu, bán thành phẩm, quy cách, Par Level, nhập hàng (HSD & cảnh báo tăng giá).
- **Bán hàng / Quản lý Bàn / QR Gọi Món**: thanh toán → trừ nguyên liệu theo công thức + Size/Extra + chụp giá vốn; hiện nhãn cảnh báo mềm `Thiếu NL` / `~N` khi nguyên liệu sắp cạn.
- **Quản lý Bàn**: huỷ món bếp đang làm / đã xong → trừ nguyên liệu như hao hụt (công tắc **"Trừ kho nguyên liệu (hao hụt)"** bật sẵn; người huỷ tắt đi thì kho không đổi). Món mới gửi, bếp chưa làm thì không trừ.
- **Nhân viên & Phân quyền**: cấu hình 4 quyền chi tiết của Kho Chuyên Nghiệp cho từng vai trò.
- **Thu Chi & Báo cáo**: lợi nhuận & Food Cost đồng bộ theo giá vốn chụp tại thời điểm bán; nhập nhanh nguyên liệu ghi chi "Nhập nhanh: …".

## Ghi chú cho Chủ Quán (không đưa cho khách)
1. Từ bản cập nhật 13/12/2026 (`20261213_kho_chuyen_nghiep_nang_cap_v1.sql`), đơn bán đã **tự chụp giá vốn công thức** vào `order_items.cost_price` và `stock_movements.unit_cost_snapshot`, hỗ trợ chuyển đổi phương pháp giá vốn (`latest` vs `wac`) lưu tại `app_settings.kho_cost_method` (mặc định `latest`).
2. Kiểm kê và hao hụt **không ghi thu chi** mà được tổng hợp trong tab **Đối soát & FC** (`kho_pro_variance_report_v1`).
3. Tab Nguyên liệu hiện `product_type` = `ingredient` / `semi_finished` (danh mục "Nguyên liệu" → `ingredient`, "Bán thành phẩm" → `semi_finished`).
4. Chuyển kho chuỗi dùng RPC `kho_pro_transfer_stock_v1` kiểm quyền `qn_is_store_owner` trên cả hai cửa hàng ở máy chủ.
