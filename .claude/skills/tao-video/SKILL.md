---
name: tao-video
description: Làm cảnh video tiếp thị Quán Nhỏ bằng Seedance 2.5 (dọc 9:16, 1080p) rồi nối vào quy trình dựng clip ở marketing/video. Dùng khi Chủ Quán muốn quay cảnh quán/ly nước/món ăn bằng AI, viết câu lệnh (prompt) Seedance, biến ảnh chụp thành video, hoặc làm đoạn mở đầu cho clip giới thiệu tính năng.
---

# Video Quán Nhỏ bằng Seedance

Rút gọn từ bộ skill MIT `lmvision-create/seedance-skills` (bản 12/2026) và hướng dẫn viết câu lệnh Seedance 2.5 của ByteDance, chỉnh cho cách Quán Nhỏ làm clip. Mọi lời nói với Chủ Quán bằng tiếng Việt; câu lệnh gửi Seedance viết bằng tiếng Anh (mô hình theo tiếng Anh ổn định hơn), kèm một dòng tiếng Việt giải thích.

## 1. Seedance làm phần nào

Clip mẫu: `marketing/video/tinh_gio_thu/`. Kịch bản ở `kich_ban.py`, `dung.py` dựng khung 1080×1920 từ ảnh golden của app + lời đọc + phụ đề, `ghep.swift` nối các đoạn mp4.

| Phần clip | Làm bằng |
|---|---|
| Cảnh "đời thật": quầy quán, ly nước, món ăn, sân, không khí | **Seedance** |
| Màn hình app | **Ảnh golden thật** (`quan_nho/test/**/goldens/`), không bao giờ để AI vẽ giao diện |
| Chữ, tiêu đề, phụ đề, logo, nút tải app | **dung.py** (vẽ sau), không bao giờ để AI vẽ chữ: tiếng Việt có dấu ra méo |
| Lời đọc | Ghi âm ở `ghi_am/`, ghép trong dung.py |

Cảnh Seedance là một tệp mp4 riêng, nối vào bằng `swift ghep.swift <ra.mp4> <canh_ai.mp4> <phan_dung.mp4>`; chạy `python3 dung.py <thư mục ra> 0` để bỏ cảnh 0 khi cảnh đó đã do AI làm. Máy không có ffmpeg: dùng ghep.swift / AVFoundation, đừng viết lệnh ffmpeg.

## 2. Thông số cố định

- Khung **9:16**, bản giao **1080p**, mỗi cảnh **5–8 giây**, số giây tròn.
- Thử trước ở **480p**, chỉ cảnh được chọn mới chạy lại 1080p (1080p ≈ 0,37 USD/giây bản 2.0, bản 2.5 đắt hơn; 480p rẻ hơn khoảng 5 lần).
- Màu thương hiệu (lấy từ dung.py), viết đúng mã hex khi cần tả màu: nền kem `#FFF8EE`, xanh đậm `#1F2254`, cam `#FF7029`.
- Tiếng: chỉ tiếng không gian thật (tiếng ly, đá, máy pha, tiếng quán), **không nhạc, không lời nói**, vì nhạc và lời đọc ghép sau.

## 3. Luật nội dung

- Không mặt người thật nhận ra được (khách, nhân viên) trừ khi Chủ Quán có ảnh và người đó đồng ý. Ưu tiên tay, dáng sau lưng, cận đồ vật.
- Không người nổi tiếng, nhân vật phim, logo hãng khác (Seedance chặn và dễ dính bản quyền).
- Không chữ trên hình. Mọi câu lệnh có dòng: `No subtitles, no on-screen text, no logos.`
- Bối cảnh Việt Nam cụ thể, tả bằng thứ máy quay thấy được: phin nhôm nhỏ giọt, ly nhựa có nắp vòm, ống hút, ghế nhựa thấp, quầy gỗ, ánh nắng chiều, máy POS cầm tay đặt trên quầy. Không dùng chữ tiếp thị ("cao cấp", "tiện lợi") — máy quay không thấy được.

## 4. Ngữ pháp câu lệnh Seedance 2.5

Sáu ô, **đúng thứ tự**, chỉ hai ô đầu bắt buộc, 2–4 câu là đủ:
1. Chủ thể (gọi tên cụ thể) · 2. Hành động (một việc) · 3. Bối cảnh + ánh sáng · 4. Phong cách · 5. Máy quay · 6. Tiếng

Ngoặc là kênh riêng: `( )` nhạc/nền, `< >` tiếng động ngắn, `{ }` lời nói, `【 】` phụ đề. Quán Nhỏ chỉ dùng `( )` cho tiếng nền và `< >`.

Ảnh tham chiếu gọi trong câu lệnh theo thứ tự tải lên: `@Image 1`, `@Image 2`. Mỗi ảnh nói rõ **lấy gì và không lấy gì**; một thứ chỉ thuộc một ảnh; đã có ảnh thì không tả lại bằng chữ.

Chế độ:
| Tình huống | Chế độ |
|---|---|
| Không có ảnh | Text to video |
| Ảnh chụp thật làm khung đầu (ảnh ly nước của quán → cho chuyển động) | Reference, ảnh là **first frame**; khung hình khóa theo ảnh nên **ảnh phải dọc 9:16** |
| Giữ cùng một ly/món qua nhiều cảnh | Reference, bảng tham chiếu (mục 5) |

Đặt cảnh theo **sự kiện**, không theo mốc giây; tả điều muốn có bằng câu khẳng định, đừng nêu tên thứ không muốn (trừ dòng cấm chữ và nhạc). Muốn chắc không có nhạc: đặt câu `No music of any kind: no background music, no score, no melody. Only <ambient café sounds>.` ở **cả đầu và cuối** câu lệnh.

Mẫu (ảnh ly cà phê sữa đá của quán làm khung đầu):
```
No music of any kind: no background music, no score, no melody. Only café ambience.
The iced milk coffee from @Image 1 sits on a wooden counter; condensed milk swirls slowly into the coffee as ice settles.
Small Vietnamese café, warm late-afternoon sunlight from frame left, cream walls (#FFF8EE).
Natural, realistic, shallow depth of field.
Slow push in, eye level.
(soft café room tone) <ice clinking in glass>
Use the cup, the drink and the counter from @Image 1. Do not add people.
No subtitles, no on-screen text, no logos. No music of any kind; only café ambience.
```

Những điểm trên do người viết bộ gốc tự dựng lại từ bài viết về hướng dẫn của ByteDance; phần ngoặc `【 】` và thứ tự ô chưa được kiểm hết. Lần đầu thấy điều gì không đúng thì ghi lại vào mục 8.

## 5. Giữ cùng một món qua nhiều cảnh

Trước khi viết câu lệnh, lập bảng và lưu thành `refs.md` cạnh các cảnh:

| Ảnh | Tệp | Lấy | KHÔNG lấy |
|---|---|---|---|
| @Image 1 | `ref/ly_ca_phe.png` | ly, đồ uống, nắp | nền, ánh sáng, bàn tay |
| @Image 2 | `ref/quay_quan.png` | quầy, tường, cửa sổ | người, biển hiệu, chữ |

Mọi dòng phải có ô "KHÔNG lấy". Gọi món bằng một tên duy nhất ("the iced milk coffee") ở mọi câu lệnh. Cảnh 1 đạt rồi mới chép nguyên khối tham chiếu sang các cảnh sau, chỉ đổi hành động, máy quay, tiếng.

## 6. Quy trình mỗi cảnh

1. **Xem tận mắt mọi ảnh** Chủ Quán đưa (Read ảnh), nói lại một câu ảnh có gì. Ảnh không dọc 9:16 mà dùng làm khung đầu thì báo trước.
2. Chọn chế độ (mục 4), lập bảng tham chiếu nếu có ảnh.
3. Viết **3 phương án chỉ khác nhau đúng một ô** (thường là máy quay: đẩy vào chậm / đứng yên / cầm tay trôi nhẹ); các ô khác giống y nhau từng chữ.
4. Đưa cả 3 cho Chủ Quán kèm giá ước tính. **Không tạo video khi chưa có lời đồng ý rõ ràng** — mỗi lần tạo là tốn tiền.
5. Chủ Quán tự tạo trên Dreamina (lượt miễn phí / gói tháng) hoặc bảo dùng API. Chạy 3 bản ở 480p, cùng thời lượng.
6. Xem 3 bản **đặt cạnh nhau**, không mở từng cái rồi nhớ.
7. Bản được chọn: chạy lại 1080p, cùng câu lệnh, cùng ảnh.
8. Lưu vào `marketing/video/<tên clip>/seedance/<yyyy-mm-dd>/`: video, ảnh tham chiếu, `prompt.md` (câu lệnh, chế độ, độ phân giải, thời lượng, mã job nếu có). Seed ngẫu nhiên nên phải giữ video, không chỉ giữ câu lệnh.

Gửi trả lại bước trước khi: ảnh chụp lúc đang chuyển động (mờ) → chụp lại ảnh đứng yên; cả 3 bản hỏng giống nhau → lỗi ở ảnh, không phải câu lệnh.

## 7. Lỗi hay gặp

| Lỗi | Sửa |
|---|---|
| Hiện chữ/phụ đề lạ | "No subtitles, no on-screen text"; chữ thật thêm ở dung.py |
| Vẫn có nhạc | Câu cấm nhạc ở cả đầu và cuối |
| Ly/món đổi hình giữa các cảnh | Một thứ đang được hai ảnh cùng cấp, hoặc vừa có ảnh vừa tả bằng chữ — bỏ một nguồn |
| Khung ra không phải 9:16 | Chế độ first frame khóa theo ảnh — cắt ảnh về 9:16 trước |
| Ảnh HEIC từ iPhone bị từ chối | Lưu lại thành PNG/JPG (`sips -s format png in.heic --out out.png`) |
| Mắt phát sáng, mặt lạ | "normal human eyes"; tốt hơn là tránh mặt người |

## 8. Ghi chép đã kiểm

(Thêm dòng sau mỗi lần thử thật: ngày, cảnh, điều gì đúng/sai so với mục 4.)

- 04/12/2026, xem trên Dreamina (tài khoản miễn phí, 540 điểm): có Seedance 2.5 (4–30 giây, 480p–4K), 2.5 Draft (bản nháp 480p rồi nâng lên chất lượng đầy đủ — đúng bước 5→7 ở mục 6), 2.5 Flash (480p–720p), 2.0, 2.0 Fast, 2.0 Mini. Giá Seedance 2.5, 9:16, 5 giây: 480p 195 điểm, 720p 425, 1080p 1040. Gói điểm "Trải nghiệm" 2.790 điểm = 155.405đ (giảm giá Black Friday, cần gói Cơ bản trở lên) ≈ 56đ/điểm ⇒ 5 giây 1080p ≈ 58.000đ, 480p ≈ 11.000đ.
- 05/12/2026, thử lần đầu: tài khoản miễn phí bấm tạo Seedance 2.5 bị chặn (bảng mời nâng cấp, không trừ điểm); chỉ 2.0 Mini có 1 lượt miễn phí (720p, 8 giây, giá gốc 248 điểm). Lần đầu tạo phải đồng ý điều khoản (Chủ Quán đã đồng ý). Chờ khoảng 3 phút. Câu lệnh phin cà phê sữa đá (mục 4, dạng Stage 1/2 + Maintain): đúng hai giai đoạn, phin nhỏ giọt rồi nhấc phin, đổ sữa; ánh nắng, nền mờ, khung dọc đều đúng; không chữ phụ đề. Lỗi: sữa đặc đổ quá nhiều thành ly gần trắng (nên tả "a small amount of condensed milk, a thin ribbon"), lon sữa có hoa văn đỏ xanh giống nhãn hàng thật (thêm "plain unlabeled can" hoặc rót từ chén nhỏ), góc trái có dấu "AI" nhỏ. Khi câu lệnh dài, ô nhập giãn ra và nút tạo dời xuống: chụp màn hình lại trước khi bấm.
