// Tab Doanh thu (05/12): kỳ trước, đổi %, nguồn đơn, nhận xét, CSV.
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:quannho_pos/core/utils/bao_cao_doanh_thu.dart';

void main() {
  setUpAll(() => initializeDateFormatting('vi'));

  group('kỳ trước', () {
    test('hôm nay đang chạy: so cùng thứ tuần trước, cùng giờ', () {
      final r = kyTruoc(
          tu: DateTime(2030, 12, 5), den: DateTime(2030, 12, 6), loai: 'ngay', now: DateTime(2030, 12, 5, 14, 30));
      expect(r.ky.tu, DateTime(2030, 11, 28));
      expect(r.ky.den, DateTime(2030, 11, 28, 14, 30));
      expect(r.nhan, 'so với thứ Năm tuần trước (cùng giờ)');
    });

    test('ngày đã qua: so trọn ngày cùng thứ tuần trước', () {
      final r = kyTruoc(tu: DateTime(2030, 12, 2), den: DateTime(2030, 12, 3), loai: 'ngay', now: DateTime(2030, 12, 5));
      expect((r.ky.tu, r.ky.den), (DateTime(2030, 11, 25), DateTime(2030, 11, 26)));
      expect(r.nhan, 'so với thứ Hai tuần trước');
    });

    test('tháng đang chạy: tháng trước cùng số ngày, không lấn sang tháng này', () {
      final r = kyTruoc(
          tu: DateTime(2030, 3, 1), den: DateTime(2030, 4, 1), loai: 'thang', now: DateTime(2030, 3, 31, 12));
      expect(r.ky.tu, DateTime(2030, 2, 1));
      expect(r.ky.den, DateTime(2030, 3, 1)); // tháng 2 chỉ 28 ngày
    });

    test('tháng đã hết: so trọn tháng trước dù khác số ngày', () {
      final r = kyTruoc(tu: DateTime(2030, 11, 1), den: DateTime(2030, 12, 1), loai: 'thang', now: DateTime(2030, 12, 5));
      expect((r.ky.tu, r.ky.den), (DateTime(2030, 10, 1), DateTime(2030, 11, 1)));
      final m3 = kyTruoc(tu: DateTime(2030, 3, 1), den: DateTime(2030, 4, 1), loai: 'thang', now: DateTime(2030, 5, 2));
      expect((m3.ky.tu, m3.ky.den), (DateTime(2030, 2, 1), DateTime(2030, 3, 1)));
      final dangChay = kyTruoc(tu: DateTime(2030, 3, 1), den: DateTime(2030, 4, 1), loai: 'thang', now: DateTime(2030, 3, 15, 10));
      expect(dangChay.ky.den, DateTime(2030, 2, 15, 10));
    });

    test('năm nay: so cùng kỳ năm trước', () {
      final r = kyTruoc(tu: DateTime(2030, 1, 1), den: DateTime(2030, 12, 6), loai: 'nam', now: DateTime(2030, 12, 5, 10));
      expect((r.ky.tu, r.ky.den), (DateTime(2029, 1, 1), DateTime(2029, 12, 5, 10)));
      expect(r.nhan, 'so với cùng kỳ năm 2029');
    });

    test('từ–đến có hôm nay: lùi nguyên số ngày, so cùng giờ', () {
      final r = kyTruoc(tu: DateTime(2030, 12, 5), den: DateTime(2030, 12, 6), loai: 'tuy', now: DateTime(2030, 12, 5, 10));
      expect((r.ky.tu, r.ky.den), (DateTime(2030, 12, 4), DateTime(2030, 12, 4, 10)));
      expect(r.nhan, 'so với 1 ngày liền trước');
      final n5 = kyTruoc(tu: DateTime(2030, 12, 1), den: DateTime(2030, 12, 6), loai: 'tuy', now: DateTime(2030, 12, 5, 10));
      expect((n5.ky.tu, n5.ky.den), (DateTime(2030, 11, 26), DateTime(2030, 11, 30, 10)));
      expect(n5.nhan, 'so với 5 ngày liền trước');
    });

    test('30 ngày qua: so 30 ngày liền trước', () {
      final r = kyTruoc(tu: DateTime(2030, 11, 6), den: DateTime(2030, 12, 6), loai: 'tuy', now: DateTime(2030, 12, 7));
      expect((r.ky.tu, r.ky.den), (DateTime(2030, 10, 7), DateTime(2030, 11, 6)));
      expect(r.nhan, 'so với 30 ngày liền trước');
    });
  });

  test('tên món giá giờ', () {
    expect(laTenMonGio('Tiền giờ 60.000 đ'), isTrue);
    expect(laTenMonGio('Giờ chơi 60.000 đ/giờ'), isTrue);
    expect(laTenMonGio('Trà đào cam sả'), isFalse);
    expect(laTenMonGio('Combo 2 giờ'), isFalse);
  });

  test('đổi phần trăm', () {
    expect(doiPhanTram(112, 100), 'tăng 12%');
    expect(doiPhanTram(95, 100), 'giảm 5,0%');
    expect(doiPhanTram(100.2, 100), 'bằng');
    expect(doiPhanTram(50, 0), isNull);
  });

  test('nguồn đơn và giảm giá', () {
    final g = gomNguonVaGiam([
      {'source_type': 'ban', 'total_amount': 300000, 'discount': 20000},
      {'source_type': 'qr_table', 'total_amount': 100000, 'discount': 0},
      {'source_type': 'pos', 'total': 50000, 'discount_amount': 5000},
      {'source_type': 'qr_counter', 'total_amount': 40000},
      {'source_type': null, 'total_amount': 10000},
    ]);
    expect(g.nguon.first, (nguon: 'Tại bàn', tien: 400000.0, don: 2));
    expect([for (final n in g.nguon) n.nguon], ['Tại bàn', 'Bán ở quầy', 'QR mang đi', 'Khác']);
    expect((g.giamGia, g.donGiam, g.tong), (25000.0, 2, 500000.0));
  });

  test('nhận xét: có so sánh, giờ đông, món chạy, tiền mặt, nguồn', () {
    final s = nhanXetDoanhThu(
      tenKy: 'hôm nay',
      doanhThu: 9172300,
      soDon: 52,
      doanhThuTruoc: 8190000,
      nhanSo: 'so với thứ Năm tuần trước (cùng giờ)',
      dinh: (nhan: '12h–13h', tien: 2400000),
      monChay: (ten: 'Cơm sườn', sl: 18),
      tienMat: 6000000,
      chuyenKhoan: 3172300,
      nguon: gomNguonVaGiam([
        {'source_type': 'ban', 'total_amount': 7000000},
        {'source_type': 'pos', 'total_amount': 2172300},
      ]),
    );
    expect(s, [
      'Hôm nay bán 9,2 triệu, 52 đơn, cao hơn 12% so với thứ Năm tuần trước (cùng giờ).',
      'Đông nhất 12h–13h: 2,4 triệu.',
      'Món bán chạy nhất: Cơm sườn (18 phần).',
      'Tiền mặt chiếm 65%.',
      'Tại bàn chiếm 76% tiền đơn.',
    ]);
    expect(nhanXetDoanhThu(tenKy: 'hôm nay', doanhThu: 0, soDon: 0), ['Chưa có đơn nào hôm nay.']);
    // Tiền mặt tính trên doanh thu như khối thanh toán (phần còn lại là ví, nguồn khác).
    expect(nhanXetDoanhThu(tenKy: 'năm 2026', doanhThu: 272269000, soDon: 3149, tienMat: 164010000, chuyenKhoan: 96258000, the: 8052000),
        contains('Tiền mặt chiếm 60%.'));
  });

  test('CSV: có BOM, ô có dấu phẩy được bọc ngoặc kép, tiền số nguyên', () {
    final c = csvBaoCaoDoanhThu(
      tenKy: 'Tháng 11/2030',
      xuatLuc: DateTime(2030, 12, 5, 9, 30),
      doanhThu: 7719000,
      soDon: 20,
      tienMat: 5000000,
      chuyenKhoan: 2719000,
      the: 0,
      giamGia: 15000.4,
      tenCot: 'Ngày',
      dong: [(nhan: '01/11/2030', don: 3, tien: 450000)],
      monChay: [(ten: 'Trà đá, đá nhiều', sl: 12, tien: 60000), (ten: '=HYPERLINK("x")', sl: 1, tien: 0)],
    );
    expect(c.startsWith('﻿BÁO CÁO DOANH THU,Tháng 11/2030'), isTrue);
    expect(c, contains('Doanh thu (đ),7719000'));
    expect(c, contains('Giảm giá, voucher (đ)'.contains(',') ? '"Giảm giá, voucher (đ)",15000' : ''));
    expect(c, contains('01/11/2030,3,450000'));
    expect(c, contains('"Trà đá, đá nhiều",12,60000'));
    expect(c, contains('"\'=HYPERLINK(""x"")",1,0'));
  });
}
