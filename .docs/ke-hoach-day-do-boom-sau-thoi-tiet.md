# Kế hoạch dạy + đo AI Boom sau đợt thời tiết (lập 09/11/2026)

Lập sau khi kiểm tổng 09/11: loạt 169–199 làm Boom khá hơn **+0,59 ± 0,57 / 16** trên bộ kín độc lập (dùng được 36 → 46 / 80), trong khi các số đo trên bộ tự viết lớn hơn nhiều (+1,3 … +4,6). Sổ thật: **0 lượt hỏi thật từ 06/11**. Kế hoạch này sửa CÁCH ĐO trước, rồi mới dạy, và đặt việc lấy câu hỏi thật lên ngang hàng với dạy.

Bản đang chạy khi lập: Boom máy chủ lần 199 (commit `4456b60`, TS `20261109_202635`); app có lối vào Boom theo thời tiết ở commit `d42ca0a`, CHƯA phát hành.

## Nguyên tắc (rút từ 09/11)

1. **Chỉ tin bộ kín độc lập.** Bộ do Claude viết chỉ dùng để thử nhanh khi đang làm, KHÔNG dùng để quyết áp. Mỗi bộ kín dùng để quyết đúng MỘT lần; đã xem lỗi của bộ nào thì bộ đó hết kín.
2. **Đếm trước khi viết mã.** Lời người chấm là gợi ý; mỗi lỗi định sửa phải đếm trên câu trả lời thật đã sinh (kho ~2.000 câu ở scratchpad + bộ mới) — dưới ~2% thì chỉ làm khi sửa được bằng mã kiểm số rẻ, có độ chính xác ≥ 90%.
3. **Mã trước lời dặn; thay vế, không cộng vế.** Lần 188–189: thêm vế vào dòng tính sẵn thì mất điểm gọn; lần 190: thay vế thì được.
4. **Đo gộp theo lô** (≤ 5 lần dạy / lô), không đo từng lần trừ mã kiểm số (đo độ chính xác trên kho câu).
5. Mọi lần áp production: Chủ Quán duyệt ("Cho phép áp"), kịch bản `db-fix/boom_lNNN_ap_dung.sh` chạy `KHO=1` trước, ghi `boom_changelog`.

## Giai đoạn 0 — hạ tầng đo (làm 1 lần, trước lô 1)

- **Kho bộ kín:** nhờ 3 trợ lý độc lập (mỗi người không đọc bộ của người khác, không đọc mã Boom) viết sẵn `de_kin5`, `de_kin6`, `de_kin7` — mỗi bộ 24 câu, trộn: 12 câu thời tiết, 12 câu tư vấn chung (doanh thu, món, giá vốn, khuyến mãi, người làm, kho), một nửa không dấu / viết tắt, 4 câu bẫy. Bộ nào dùng để quyết lô nào ghi vào bảng ở cuối tệp này.
- **Công cụ đo chung** `tool/boom_do/do_09_11/do_thoi_tiet.ts` đã nhận `KIN=` / `CHI_KIN=1`; thêm câu không thời tiết dùng chung đường (`thoiTiet` rỗng). Chấm: 3–4 người chấm mù (Claude), 8 tiêu chí, `tron.py` / `tron_gop.py` + `tong.py`.
- ~~Mốc riêng~~ bỏ (09/11): mỗi lô đã đo A/B bản đang chạy vs bản mới trên cùng bộ kín, không cần điểm gốc riêng.
- Chi phí ước: ~3 lượt viết đề + 1 lượt đo (≈ 100 lần gọi Boom) + 3 người chấm.

## Giai đoạn song song — lấy câu hỏi thật (không phải dạy)

- Phát hành bản có lối vào Boom (build 32: web `/pos`, APK, Windows; `app_versions` hỏi trước) — Chủ Quán quyết thời điểm.
- Nhờ 2–3 quán quen dùng Boom 1 tuần.
- Mỗi tuần (Chủ Quán cho phép từng lần) đọc `boom_qa_full` ngoài Demo: đếm lượt, loại câu, câu Boom trả lời sai → thành **bộ câu thật** (viết lại không tên quán, không nguyên văn) — bộ này đứng trên mọi bộ giả khi quyết.

## Lô 1 — đọc đúng câu hỏi (lần 201–203)

Lỗi đếm được trên bộ độc lập: câu không dấu "mua sang ca tuan", "mua sang hoai" không nhận là mưa (2 / 20 câu de_kin2, 1 / 20 de_kin4); "dông" đọc thành "đông khách"; "t5", "cn" chưa hiểu ở mọi chỗ.
- 201: nhận "mưa" không dấu (phần 1 của bản thử 198, `l198_bo.patch`) — mã + test nhận diện, đo độ chính xác trên mọi câu đã có (câu thời tiết nhận được / câu mua hàng bắt nhầm).
- 202: "dông / giông" và "đông khách" — chuẩn hoá trước khi gửi Boom một dòng "câu hỏi nói về trời dông" khi có `\bdong\b` + từ trời; test.
- 203: thứ / ngày viết tắt dùng chung một hàm cho `thoiTietVoiSoQuan`, `ky.ts`.
- Đo cuối lô: bản 199 vs lô 1 trên `de_kin6`. Áp nếu không âm (đây là sửa đọc sai, không kỳ vọng tăng lớn) và không bắt nhầm câu mua hàng nào trong kho câu.

## Lô 2 — số mỗi ngày đúng (lần 204–206)

Lỗi: tự chia số cả kỳ sai số ngày (420 ÷ 4, 21.873.000 ÷ 6), gán số cả kỳ là "toàn tuần", không tự quy ra mỗi ngày khi hỏi lượng.
- 204: đưa "Mốc số phần / ngày" (lần 193) ra khỏi nhánh thời tiết: câu hỏi lượng (nấu / nhập / pha / đặt bao nhiêu) ở mọi chế độ đều có mốc theo thứ được hỏi.
- 205: kiểm bằng mã "phép chia tự làm": số trong câu = số cả kỳ ÷ k mà k ≠ số ngày mở bán / số ngày của thứ đó → viết lại.
- 206: "cả kỳ" gọi là "tuần / tháng" sai — kiểm bằng mã theo nhãn kỳ trong khối.
- Đo cuối lô trên `de_kin7`; áp nếu ≥ +0,3 và cận dưới khoảng tin cậy > −0,2.

## Lô 3 — đúng trọng tâm, gọn (lần 207–209)

Lỗi: chen chuyện kho / giá vốn không liên quan câu hỏi làm dài; câu "đóng / nghỉ ca" không tính tiền khung (phần 2 bản thử 198).
- 207: dòng "Kho trước …" chỉ giữ mặt hàng dùng cho món được hỏi / buổi được hỏi (khớp tên món ↔ công thức nếu có; không có công thức thì giữ hàng ĐÃ HẾT).
- 208: thử lại "Đóng / nghỉ (tính sẵn)" — chỉ khi câu ghi giờ hoặc "ca …".
- 209: dồn: một dòng tính sẵn mới phải THAY một vế cũ cùng chủ đề.
- Đo trên bộ câu thật nếu đã có ≥ 20 câu; không thì xin trợ lý viết `de_kin8`.

## Sau lô 3

- Kiểm tổng: bản 199 vs bản sau lô 3 trên một bộ kín mới hoàn toàn + bộ câu thật. Ghi vào tài liệu này và bộ nhớ.
- Nếu kiểm tổng < +0,3 hoặc bộ câu thật vẫn trống: dừng dạy, chuyển sức sang việc có người dùng (lối vào, gợi ý câu, hướng dẫn trong app).

## Bảng dùng bộ kín (điền khi dùng)

| Bộ | Người viết | Dùng để quyết | Ngày | Ghi chú |
|---|---|---|---|---|
| de_kin | trợ lý độc lập | lô A–D, 166–197 | 09/11 | K13 / K17 / K20 ý chính lệch dự báo |
| de_kin2 | trợ lý độc lập | QC 182 → 197 | 09/11 | đã xem 4 câu (N02, N14, N18, N19) — hết kín |
| de_kin3 | trợ lý độc lập | lần 198; kiểm tổng 168 → 199 | 09/11 | đã đọc nhận xét lỗi — hết kín |
| de_kin4 | trợ lý độc lập | kiểm tổng 168 → 199 | 09/11 | đã đọc nhận xét lỗi — hết kín |
| de_kin5 | trợ lý độc lập (09/11) | lô 1 | 09/11 | chỉ Q07 đổi khối; đã đọc nhận xét Q07 |
| de_kin6 | trợ lý độc lập (09/11) | lô 2 | 09/11 | chỉ R01 đổi khối; đã đọc nhận xét R01 (dùng để sửa 205) |
| de_kin7 | trợ lý độc lập (09/11) | kiểm tổng 199 → 207 | 09/11 | lô 3 không đổi câu nào; kiểm tổng: S01, S22 đổi khối, đã đọc nhận xét — hết kín |
| de_kin8 | trợ lý độc lập (09/11) | lần 210 (sàn) | 09/11 | 10 câu sàn quán D; đã đọc nhận xét — hết kín |

## Kết quả

- **Lô 1 (ĐÃ ÁP 09/11, TS `20261109_221036`):** 201 nhận "mưa" không dấu (+14 câu trên 2.412, 0 bắt nhầm "mua hàng"); 202 BỎ ("dông" → "đông khách" đếm 0 câu); 203 thứ viết tắt t2–t7 trong dòng THỜI TIẾT × SỐ QUÁN (bỏ sót ngày 8 / 13 → 0 / 13). de_kin5: 1 / 24 câu đổi khối (Q07), chạy riêng 6 lượt chấm mù **+4,00 ± 1,01**. Demo "t7 mua chieu…": hiểu Thứ Bảy, vẫn "chưa có số bán riêng Thứ Bảy" (lô 2). Người chấm thấy: gọi Thứ Bảy "cao nhất tuần" sai (cả hai bản); một câu bản 199 lẫn chữ Do Thái.
- **Lô 2 (ĐÃ ÁP 09/11, TS `20261109_222548`):** 204 tách `mocSoPhan` dùng chung; câu hỏi lượng KHÔNG nói trời cũng có mốc số phần / ngày theo mai / hôm nay / tối nay / thứ / t7 / cn, báo ngày quán nghỉ; mẫu câu hỏi lượng thêm đặt, lấy, mấy ổ. 205 (thay việc cũ): câu nhắc tên nhóm món ≥ 2 món → cộng cả nhóm ("bánh mì" ~30 ổ / ngày). Kiểm phép chia sai số ngày (~3 / 2.110 câu) và gọi số cả kỳ là "tuần" (~1) BỎ vì quá hiếm. de_kin6: 1 / 24 câu đổi khối (R01); 204 riêng +0,50 ± 0,84; thêm 205 theo nhận xét người chấm rồi đo lại R01: +3,33 ± 0,83 (ưu ái — cùng câu). Demo "t7 pha bao nhiêu ly cà phê sữa đá": "~40 ly" (đúng trung bình 359 / 9 ngày) nhưng mở đầu "thứ 7 quán bán" khi kỳ mới có 1 Thứ Bảy (bán 30).
- **Lô 3 (ĐÃ ÁP 09/11, TS `20261109_223609`):** 207 mốc số phần ghi "Thứ Bảy (kỳ mới có 1 Thứ Bảy — chưa đủ để tính riêng, dùng trung bình mọi ngày)" (cả nhánh thời tiết và câu chung); Demo nói đúng "kỳ này mới có 1 ngày Thứ 7 nên chưa đủ dữ liệu riêng". 208 (tiền khung khi hỏi đóng / nghỉ ca) KHÔNG áp — chưa có bằng chứng (scratchpad `l208_bo.ts`). 209 bỏ — không có công thức món để biết hàng kho nào liên quan. de_kin7: 0 / 24 câu đổi khối so với lô 2 → không đo được, bộ vẫn kín.
- **Kiểm tổng 09/11 (bản 199 → 207, de_kin7, trợ lý độc lập viết, chưa dùng):** chỉ **2 / 24 câu** đổi khối số liệu (S01 nhập bánh mì khi mưa, S22 câu bẫy về sàn giao hàng). Chạy riêng mỗi câu 6 lượt, chấm mù 12 cặp: **+2,42 ± 1,52**; S01 **+4,5** (cộng cả nhóm bánh mì của lần 205 đúng trên câu lạ — bằng chứng thật cho 205, khác R01), S22 +0,33 (ngang). 22 câu còn lại hai bản nhận khối giống hệt → mức chung trên cả bộ ≈ 2 / 24 × 2,42 ≈ **+0,2 / câu**.
- Theo tiêu chí "Sau lô 3": kiểm tổng < +0,3 và bộ câu thật vẫn trống (0 lượt hỏi thật từ 06/11) → **dừng dạy**, chuyển sức sang việc có người dùng thật (phát hành bản có lối vào Boom `d42ca0a`, quán quen thử, đọc sổ hằng tuần). Lỗi còn lại người chấm thấy: vẫn có câu mở đầu bằng chuyện kho không liên quan rồi nói "chưa có số" dù khối có mốc; gán mốc cả ngày cho "buổi sáng".
- **Lần 210 (Chủ Quán "Dạy tiếp đi" sau khi dừng; KHÔNG ÁP):** dòng "TIỀN CHO KÊNH GIAO / SÀN" nối chiết khấu sàn (Thu Chi, so kỳ trước) với tiền mã giao hàng → tổng, % doanh thu. Bộ kín riêng `de_kin8` (10 câu sàn, quán D, trợ lý độc lập): 9 / 10 câu đổi khối, 3 lượt, 2 người chấm: **+0,10 ± 0,86**, hỏng 1 → 4. Bỏ (scratchpad `l210_bo.patch`). Kết luận: thêm dòng tính sẵn đã hết tác dụng; lỗi còn lại là Boom tự tính / tự suy sai (gán 68% của 6–12h cho 6–9h, nhân 24 ngày mở bán với 14 ngày lịch, tính sai lời qua sàn) → thử hướng khác: mức suy nghĩ của mô hình.
- **Lần 211 (ĐÃ ÁP 09/11 23:04, TS `20261109_230425`, Chủ Quán "Giữ"):** lần trả lời đầu của câu tư vấn dùng `reasoning_effort` low (`BOOM_REASONING_ADVICE`, mặc định low); viết lại sau kiểm số, hỏi lại phạm vi, rút ghi nhớ, chế độ hướng dẫn giữ `BOOM_REASONING` (none); câu tư vấn chờ mô hình 16 giây (trước 12). Chấm mù 72 cặp trên de_kin5–7 (cùng mã 207, chỉ khác mức suy nghĩ): **+0,65 ± 0,45** (k5 +0,58, k6 +0,12, k7 +1,25), gọn 1,54 → 1,82, hỏng 4 → 1 — lần đầu một thay đổi chạm MỌI câu. Giá: token ra ×1,7 (~0,0003 USD / câu); độ trễ đo thẳng 10 câu none 3,8 s / low 6,7 s; trên Demo (máy chủ ghi `latency_ms`) 4 lượt sau áp 15,9 / 7,3 / 5,3 / 12,3 s (TB ~10 s, trước ~4 s) — có lượt sát giới hạn 16 s → theo dõi lượt báo lỗi quá giờ.
- Bài học: khi thêm dòng tính sẵn hết tác dụng (210), lỗi còn lại là mô hình tự tính / tự suy sai → đòn bẩy là mức suy nghĩ của mô hình, đo được trên bộ đã dùng vì không chỉnh theo câu.
- **Lần 212 (Chủ Quán "Dạy tiếp đi"; KHÔNG ÁP):** thêm 1 câu lời dặn "số tính sẵn là để dùng, không nói chưa có số cho điều dòng tính sẵn đã có". Đo trên de_kin5–7, CẢ HAI bản mức low (như máy chủ sau 211): **+0,12 ± 0,47** → bỏ (scratchpad `l212_bo.patch`). Mức nền sau 211 đã **14,28 / 16**, dùng được 61 / 72 → bộ giả gần chạm trần; lỗi còn lại người chấm nêu là phán đoán theo từng câu (quên hàng kho ngoài câu hỏi, khuyên chi tiền sàn, không tự ước mốc khi câu không hỏi thẳng lượng).
- Công cụ đo: `NL_A` / `NL_B` chọn mức suy nghĩ lần trả lời đầu của từng bản; lần viết lại dùng none như máy chủ.
- **Lần 213 (ĐÃ ÁP rồi HOÀN TÁC cùng 211, 09/11 23:33):** ghép cặp 59 câu (câu gốc vs chính nó sau viết lại, mức low): câu GỐC +0,31 ± 0,32 → câu tư vấn mức low bỏ viết lại. Áp 23:28 (TS `20261109_232836`); thử Demo 4 câu: **4 / 8 lượt lỗi quá giờ 16 giây** (status error), câu "doanh thu giảm vì sao", "tối nay cần mấy người" — mức low có lúc vượt 16 giây ngay lần gọi đầu (cùng câu lúc 23:06 chỉ 7–12 giây). Chủ Quán "Hoàn tác ngay": ROLLBACK 213 rồi 211 → máy chủ về bản 207 (none, chờ 12 giây, viết lại sau kiểm số); thử lại 4 câu: đều ok, 3,3–4,7 giây. Dòng `boom_changelog` "hoàn tác 211–213". Mã 211 + 213 cất ở scratchpad `l211_213_suy_nghi_low.patch`; repo `index.ts` về bản 207.
- Bài học: đổi mức suy nghĩ phải đo **độ trễ đuôi trên máy chủ thật nhiều lượt** (không chỉ 10 lần gọi thẳng), so với giới hạn chờ, trước khi áp. Muốn thử lại low: cần giới hạn chờ đủ (app chờ 20 giây) hoặc chạy nền / trả lời dần (stream), và đo ≥ 30 lượt trên Demo.
- **Lần 214 (ĐÃ ÁP 09/11 23:44, TS `20261109_234444`, Chủ Quán "Giữ để xem"):** câu tư vấn gọi song song none + low, dùng low nếu xong trong `BOOM_LOW_CHO_MS` (9000), không thì none + viết lại; giới hạn chờ giữ 12 giây; `model` ghi "+low" khi dùng low. Gọi thẳng 72 câu: low xong trong 9 giây 55 / 72. Trên Demo 16 lượt có trả lời: 0 lỗi quá giờ nhưng chỉ **1 / 16 dùng low**; 15 lượt chờ ~9 giây rồi dùng none (trước ~4 giây) → chậm hơn mà không tốt hơn. 10 lượt sau đó app ghi `no_context` ("chưa xem được số liệu … chưa đọc được lúc này", app không gọi máy chủ) — phía app đọc số liệu, chưa rõ nguyên nhân (có thể do hỏi dồn > 100 lượt Demo). Hoàn tác: `ROLLBACK=1 bash db-fix/boom_l214_ap_dung.sh 20261109_234444`, hoặc tắt nhanh bằng `BOOM_LOW_CHO_MS=0`. Theo dõi: tỉ lệ `model like '%+low%'` và `latency_ms` trong `boom_qa_log`.
- Kết luận về mức low: trên máy chủ thật quá chậm để chờ (211 lỗi quá giờ, 214 hầu như không kịp); muốn có +0,65 cần app hiện câu trả lời dần (stream) — việc app, không phải dạy Boom.

