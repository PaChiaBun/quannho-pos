# Nhật Ký Phát Triển — Quán Nhỏ POS

> Quy ước (từ 09/12/2026): File `.agents/workflows/qn.md` chỉ lưu **tổng quan dự án, quy chuẩn cố định và quy trình `/qn`**. Toàn bộ nhật ký công việc, mốc phát hành và log triển khai được tách riêng theo tháng trong thư mục `.docs/nhat-ky/`.
>
> Format trong từng tháng: ✅ Hoàn thành | 🔲 Cần làm | ⚠️ Vấn đề | ➡️ Tiếp theo

## Mục lục nhật ký theo tháng

- **Tháng 12/2026 (hiện tại):** [`.docs/nhat-ky/2026-12.md`](.docs/nhat-ky/2026-12.md) — Phát hành 1.0.9+39 → **1.0.10+40 trọn bộ đa nền tảng (App Store, Google Play, APK, Windows, Web `/pos`)**, Kho Chuyên Nghiệp v2, báo cáo tiền công & sửa ca minh bạch, cấu hình lương thống nhất & chia ca F&B, chấm công tự cắt ca, nâng cấp `/admin`, in tiền thối & VAT, tối ưu tốc độ Order/Bếp, Boom lần 267–269.
- **Tháng 11/2026:** [`.docs/nhat-ky/2026-11.md`](.docs/nhat-ky/2026-11.md) — Module Các hoạt động tính giờ (đợt 1–8), dải báo mất mạng, Phiếu bếp, Boom 214–256, `/admin` tăng trưởng đợt 1–2, phát hành 1.0.6–1.0.8.
- **Tháng 10/2026:** [`.docs/nhat-ky/2026-10.md`](.docs/nhat-ky/2026-10.md) — `/admin` v1–v2, cổng thu phí đợt A, hỗ trợ chủ quán, đổi tên AI Boom, QR đơn giản & chống phá 3 lớp, chuỗi cửa hàng, Sunmi V3.
- **Tháng 09/2026:** [`.docs/nhat-ky/2026-09.md`](.docs/nhat-ky/2026-09.md) — Lớp học AI Boom trên BunServer, kiểm duyệt dataset, phân quyền & QC đối kháng.
- **Tháng 08/2026:** [`.docs/nhat-ky/2026-08.md`](.docs/nhat-ky/2026-08.md) — AI Boom Pilot quán KAY, QR Order V3/V4, Print Server & multi-store hardening.
- **Tháng 07/2026:** [`.docs/nhat-ky/2026-07.md`](.docs/nhat-ky/2026-07.md)
- **Tháng 06/2026:** [`.docs/nhat-ky/2026-06.md`](.docs/nhat-ky/2026-06.md)
- **Tháng 05/2026:** [`.docs/nhat-ky/2026-05.md`](.docs/nhat-ky/2026-05.md)
- **Tháng 04/2026:** [`.docs/nhat-ky/2026-04.md`](.docs/nhat-ky/2026-04.md)

## Quy tắc ghi nhật ký mới

1. Ghi vào file của tháng hiện tại trong `.docs/nhat-ky/YYYY-MM.md` (mới nhất ở trên cùng).
2. Khi sang tháng mới, tạo `.docs/nhat-ky/YYYY-MM.md` và thêm một dòng vào mục lục trên.
3. Không ghi log ngày giờ triển khai, tên script chạy một lần hay biên bản đợt phát hành vào `.agents/workflows/qn.md`.
