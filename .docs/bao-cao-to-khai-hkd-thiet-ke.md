# Thiết kế: Báo cáo tờ khai thuế hộ kinh doanh

Trạng thái: **bản thiết kế, chưa viết mã**. Cập nhật 27/10/2026.
Quyết định của Chủ Quán: chưa tích hợp hóa đơn điện tử; chỉ làm báo cáo phục vụ kê khai thuế, từ dữ liệu bill của Quán Nhỏ (xem `tich-hop-misa.md` mục 0).

## 0. Nguồn chính thức từ Cổng Dịch vụ công quốc gia (đọc 27/10/2026)

Thủ tục **"Khai thuế/Thông báo doanh thu đối với hộ kinh doanh, cá nhân kinh doanh"**, mã 1.011022, quyết định 1934/QĐ-BTC, cơ quan tiếp nhận là thuế cơ sở. Đây là nguồn chính thức, thay thế các bài hướng dẫn của bên bán phần mềm khi có mâu thuẫn.

**Ba nhóm và hồ sơ của từng nhóm:**

| Nhóm | Biểu mẫu | Đính kèm |
|---|---|---|
| (i) Không chịu GTGT, không nộp TNCN (doanh thu năm từ 1 tỷ trở xuống, gồm hộ mới ra kinh doanh) | **01/TKN-CNKD** ban hành kèm **TT 89/2026/TT-BTC ngày 30/6/2026** | **01/BK-STK** (thông báo số tài khoản, số hiệu ví điện tử) |
| (ii) Nộp TNCN theo doanh thu tính thuế | **01/CNKD** (TT 50/2026/TT-BTC) | 01/BK-STK |
| (iii) Nộp TNCN theo thu nhập tính thuế | 01/CNKD (TT 50/2026) | 01/BK-STK và **01/BK-HTK** (bảng kê hàng tồn kho, máy móc, thiết bị) |

- 01/BK-STK nộp kèm thông báo đầu tiên của năm đối với hộ mới; hộ đã nộp thuế năm 2025, doanh thu từ 1 tỷ trở xuống, chưa gửi thì hạn chậm nhất 31/7/2026.
- **Cách nộp:** trực tuyến qua Cổng Dịch vụ công quốc gia, Hệ thống thông tin quản lý thuế hoặc tổ chức cung cấp dịch vụ truyền nhận dữ liệu (T-VAN); hoặc qua bưu chính; hoặc trực tiếp tại Trung tâm phục vụ hành chính công. Hồ sơ gửi đến cơ quan thuế **không có kết quả giải quyết** (nộp là xong).
- **Căn cứ:** Luật Quản lý thuế 108/2025/QH15; Luật Thuế TNCN 109/2025/QH15; NĐ 68/2026/NĐ-CP (chính sách thuế hộ kinh doanh) được sửa bởi NĐ 141/2026/NĐ-CP; NĐ 252/2026/NĐ-CP (hướng dẫn Luật Quản lý thuế); NĐ 253/2026/NĐ-CP (hướng dẫn Luật Thuế TNCN); TT 18/2026/TT-BTC (hồ sơ quản lý thuế hộ kinh doanh) được sửa bởi TT 50/2026/TT-BTC; TT 89/2026/TT-BTC.
- Cổng đính kèm bản **Word** của 01/TKN-CNKD (TT 89), 01/CNKD (TT 50) và 01/BK-STK. Chưa tải về; cần Chủ Quán cho phép tải (xem mục 8).

**Hóa đơn điện tử theo cổng này (NĐ 254/2026/NĐ-CP, TT 91/2026/TT-BTC):**
- Thủ tục "cấp hóa đơn có mã theo từng lần phát sinh" (1.010339) **chỉ dành cho một số trường hợp riêng**: tổ chức không kinh doanh có bán hàng; hộ kinh doanh nộp GTGT theo phương pháp trực tiếp trong tình huống ngừng hoạt động chưa đóng mã số thuế, tạm ngừng, bị cưỡng chế ngừng sử dụng hóa đơn, đang giải trình. **Quán đang hoạt động bình thường không thuộc diện này.** Vì vậy cách "xin hóa đơn từng lần khi khách đòi" không dùng được cho quán dưới ngưỡng đang kinh doanh. Cổng không hề nhắc đến hóa đơn viết tay.
- Đăng ký sử dụng hóa đơn điện tử dùng **mẫu 01/ĐKTĐ-HĐĐT**, nộp qua tổ chức cung cấp dịch vụ hóa đơn điện tử hoặc cổng thuế, xử lý trong 1 ngày làm việc, miễn phí. Mục trình tự nhắc "hóa đơn có mã của cơ quan thuế được miễn phí dịch vụ" qua tổ chức được Cục Thuế ủy thác; **chưa xác nhận** có phương án miễn phí nào dùng được cho hóa đơn máy tính tiền.
- Hóa đơn sai xử lý bằng thủ tục riêng "Xử lý hóa đơn điện tử đã lập sai"; chưa đọc chi tiết.

## 1. Ranh giới

- Quán Nhỏ **chuẩn bị số liệu và trình bày giống tờ khai**. Chủ hộ hoặc kế toán tự nộp trên Cổng thuế điện tử hoặc ứng dụng thuế. Quán Nhỏ không nộp thay, không ký thay.
- Mọi số liệu ghi nhãn: "Số liệu hỗ trợ tham khảo, chủ hộ chịu trách nhiệm kê khai."
- Không cố định tỷ lệ thuế hay tên dòng trong mã: mẫu biểu là **dữ liệu có phiên bản** (mục 7), vì quy định đang đổi.

## 2. Hai chế độ theo doanh thu năm

| Doanh thu năm | Biểu mẫu | Nguồn cấu trúc | Độ tin cậy |
|---|---|---|---|
| Từ 1 tỷ trở xuống | **01/TKN-CNKD** (thông báo doanh thu, không kê khai số thuế) | Bài hướng dẫn của Sapo và MISA, mô tả bản theo TT 50/2026 | **Thấp**: theo MISA, mẫu này đã bị thay theo TT 89/2026 (hiệu lực 01/7/2026). Phải lấy tệp mẫu gốc trước khi làm |
| Trên 1 tỷ | **01/CNKD** | Tệp mẫu gốc kèm TT 50/2026 (ngày 13/5/2026), đọc bằng nhận dạng chữ trên bản ảnh quét | **Cao** cho cấu trúc, nhưng chữ nhận dạng có chỗ lỗi nên số hiệu cột phải đối chiếu lại bằng mắt |

Hiện cả ba quán đang chạy (KAY, Mộc Sâm, Bò Đen) khả năng cao nằm dưới 1 tỷ, nên **chế độ thông báo doanh thu là chế độ cần trước**. Phải có tệp 01/TKN-CNKD gốc thì mới chốt được.

## 3. Cấu trúc mẫu 01/CNKD (trên 1 tỷ) và nguồn số liệu

Ký hiệu nguồn: **POS** = Quán Nhỏ tự tính từ bill; **Hồ sơ** = lấy từ hồ sơ thuế của quán (mục 5); **Tay** = chủ hộ tự điền, để trống trên báo cáo.

| Chỉ tiêu | Nội dung | Nguồn |
|---|---|---|
| [01a] Tháng | Doanh thu năm trên 50 tỷ | Hồ sơ (kỳ khai) |
| [01b] Quý | Doanh thu năm trên 1 tỷ đến 50 tỷ | Hồ sơ (kỳ khai) |
| [01c] Lần phát sinh | Khai trước khi được cấp hóa đơn có mã theo từng lần | Không hỗ trợ ở bản đầu |
| [02], [03] | Lần đầu hoặc bổ sung lần thứ mấy | Người dùng chọn khi tạo báo cáo |
| [04], [05] | Người nộp thuế, mã số thuế | Hồ sơ |
| [06], [06.1], [06.2] | Người khai thay theo ủy quyền, MST, văn bản ủy quyền | Tay |
| [07], [07.1] | Đại lý thuế, MST | Tay |
| **Phần A** | Kê khai thuế GTGT, TNCN theo từng địa điểm kinh doanh và nhóm ngành | xem dưới |
| [18] Tổng cộng | Cộng các dòng ngành | POS |
| [19] Số thuế được miễn | Theo mức Chính phủ quy định | Tay |
| [20] Số thuế còn phải nộp | | Tay |
| Phần B (thuế TTĐB) [21a]–[24] | Chỉ khi có hàng hóa chịu thuế tiêu thụ đặc biệt | Tay |
| Phần C (tài nguyên, môi trường) [25a]–[36] | Gần như không áp dụng với quán ăn | Tay |
| Phần D [37]–[47] | Thông tin nộp thuế, hỗ trợ tự động trên Cổng thuế | Bỏ, do hệ thống thuế tự điền |

**Phần A** gồm các dòng theo **nhóm ngành** (hoạt động có địa điểm kinh doanh cố định: phân phối, cung cấp hàng hóa; dịch vụ, xây dựng không bao thầu nguyên vật liệu; sản xuất, vận tải, dịch vụ có gắn với hàng hóa, xây dựng có bao thầu nguyên vật liệu; hoạt động khác; và riêng dòng nền tảng thương mại điện tử). Mỗi dòng có các cột: tổng doanh thu; GTGT gồm doanh thu không chịu thuế, doanh thu thuế suất 0%, doanh thu tính thuế, số thuế phải nộp; TNCN gồm doanh thu tính thuế, doanh thu được trừ, số thuế phải nộp. Mã cột là [08]–[17]; **chỉ tiêu [14]** là doanh thu được trừ.

Điểm đáng chú ý trong bản gốc (ghi chú cuối mẫu):
- Doanh thu **được trừ 1 tỷ đồng** trước khi tính TNCN (chọn một ngành hoặc một địa điểm có lợi nhất; chưa trừ đủ thì được trừ tiếp ở ngành khác). Trang MISA cũ ghi mức 500 triệu là **lỗi thời**; theo bản gốc là 1 tỷ.
- Cuối mẫu có dòng "Bạn còn được tiếp tục trừ ... đồng vào doanh thu tính thuế TNCN của kỳ tiếp theo".
- Hộ nộp TNCN theo doanh thu thì kê khai doanh thu và số thuế **theo từng địa điểm kinh doanh**; theo thu nhập thì doanh thu theo địa điểm, thuế GTGT theo địa điểm, tạm nộp TNCN tại trụ sở chính.

**Quán ăn:** dịch vụ ăn uống theo bảng tỷ lệ MISA dẫn thuộc nhóm "sản xuất, vận tải, dịch vụ có gắn với hàng hóa" (GTGT 3%, TNCN 1,5%). Hàng đóng gói bán nguyên (nước đóng chai) có thể thuộc nhóm phân phối hàng hóa. Mỗi sản phẩm cần **nhóm ngành thuế**, mặc định "ăn uống", đổi được. Tỷ lệ nằm trong bảng cấu hình, không nằm trong mã.

## 4. Doanh thu lấy từ đâu và tính thế nào

- Dùng **cùng nguồn với màn hình Doanh thu** đang có (`DashboardRepository.getStatsForRange`) để hai báo cáo không bao giờ lệch nhau.
- Doanh thu kê khai (đề xuất, **cần kế toán thuế xác nhận**): tiền bán hàng của các bill đã thanh toán xong, tính theo **ngày thanh toán**, sau giảm giá, mọi phương thức thanh toán.
  - **Không tính:** nạp tiền vào ví khách (chưa phải doanh thu), tiền đặt cọc chưa bán, tiền thu hộ.
  - **Trừ:** bill hoàn, bill hủy sau thanh toán.
  - **Cần chốt:** phụ thu, tiền boa, voucher, điểm thưởng, thanh toán bằng ví (đã tính doanh thu lúc dùng ví hay lúc nạp).
- Tách theo: quán (địa điểm kinh doanh), nhóm ngành thuế, kênh (tại quán / nền tảng giao hàng nếu hệ thống có phân biệt; **chưa rõ**).
- Cột "không chịu thuế" và "thuế suất 0%": nhập tay theo kỳ (quán ăn thường không có), mặc định 0.

## 5. Hồ sơ thuế của quán (cấu hình mới)

Họ tên chủ hộ, mã số thuế, tên cửa hàng, mã và tên địa điểm kinh doanh, địa chỉ, nhóm ngành mặc định, phương pháp nộp thuế (doanh thu hay thu nhập), kỳ khai (tháng, quý hay thông báo năm), ngày bắt đầu kinh doanh. **Không lưu ảnh CCCD.** Chỉ Chủ quán sửa được, có nhật ký thay đổi.

## 6. Đầu ra

1. Màn hình báo cáo trình bày **theo bố cục của tờ khai** (đúng thứ tự dòng và tên cột), lọc theo kỳ.
2. Xuất **Excel** bố cục giống mẫu, để chủ hộ nhìn và gõ lại sang Cổng thuế.
3. Xuất **PDF** để lưu, có ngày giờ tạo, phiên bản mẫu, tên người tạo, nhãn tham khảo.
4. Có chức năng **đóng kỳ** (khóa số liệu, ghi nhật ký). Sau khi đóng nếu có bill đổi trong kỳ thì hiển thị cảnh báo lệch để chủ hộ khai bổ sung.

## 7. Mẫu biểu có phiên bản

Lưu mẫu thành dữ liệu: tên mẫu, mã văn bản căn cứ, ngày hiệu lực, danh sách dòng, danh sách cột, công thức hiển thị. Khi quy định đổi chỉ thêm phiên bản mới, báo cáo cũ giữ nguyên phiên bản đã dùng.

## 8. Việc phải xác minh trước khi viết mã

1. **Tệp mẫu gốc 01/TKN-CNKD theo TT 89/2026** (hoặc bản đang hiệu lực) để chốt chế độ dưới 1 tỷ. Chủ Quán tải từ Cổng thuế hoặc Bộ Tài chính, hoặc gửi cho tôi.
2. **Văn bản gốc TT 89/2026, NĐ 252/2026** và quan hệ với TT 50, TT 18: văn bản nào áp dụng cho kỳ nào.
3. **Dòng nhóm ngành** của ăn uống và bán hàng đóng gói trên bản gốc (bản OCR bị lỗi ở phần tên dòng).
4. **Định nghĩa doanh thu** ở mục 4 với kế toán thuế.
5. Hệ thống có phân biệt **kênh bán** (tại quán, nền tảng giao hàng) không.
6. Quy định về thuế do sàn thương mại điện tử và nền tảng giao hàng khấu trừ nộp thay, nếu quán bán qua các nền tảng này.

## 9. Thứ tự làm

1. Hồ sơ thuế quán (có thể gom vào màn hình Cài đặt hiện có).
2. Truy vấn doanh thu theo kỳ, quán, nhóm ngành, phương thức (chung nguồn với báo cáo doanh thu).
3. Màn hình và Excel cho chế độ **thông báo doanh thu** (sau khi có tệp mẫu gốc).
4. Màn hình và Excel cho **01/CNKD**.
5. PDF, đóng kỳ, mẫu biểu có phiên bản.
