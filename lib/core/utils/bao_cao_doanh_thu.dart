// Phần tính thuần của tab Doanh thu (05/12/2026, Chủ Quán "Làm hết"): kỳ trước để so, chia nguồn đơn,
// câu nhận xét tự động, nội dung tệp CSV. Không gọi mạng để test được.
import 'package:intl/intl.dart';

/// Loại kỳ đang xem: 'ngay' | 'tuan' | 'thang' | 'nam' (năm nay) | 'tuy' (30 ngày qua, từ–đến).
typedef KyBaoCao = ({DateTime tu, DateTime den});

const _kThu = ['', 'thứ Hai', 'thứ Ba', 'thứ Tư', 'thứ Năm', 'thứ Sáu', 'thứ Bảy', 'Chủ nhật'];

/// Kỳ trước để so với kỳ [tu, den) (den không tính). Kỳ đang chạy (chứa [now]) chỉ so đúng phần đã qua:
/// hôm nay tới 14:30 so với cùng thứ tuần trước tới 14:30, không so cả ngày với nửa ngày.
({KyBaoCao ky, String nhan}) kyTruoc({
  required DateTime tu,
  required DateTime den,
  required String loai,
  required DateTime now,
}) {
  final dangChay = !now.isBefore(tu) && now.isBefore(den);
  final daQua = (dangChay ? now : den).difference(tu);
  final cungGio = dangChay ? ' (cùng giờ)' : '';
  switch (loai) {
    case 'ngay':
      final t = DateTime(tu.year, tu.month, tu.day - 7);
      return (ky: (tu: t, den: t.add(daQua)), nhan: 'so với ${_kThu[t.weekday]} tuần trước$cungGio');
    case 'tuan':
      final t = DateTime(tu.year, tu.month, tu.day - 7);
      return (ky: (tu: t, den: t.add(daQua)), nhan: 'so với tuần trước${dangChay ? ' (cùng ngày giờ)' : ''}');
    // Tháng, năm lùi theo lịch, không cộng số ngày: tháng 11 (30 ngày) đã hết phải so trọn tháng 10 (31 ngày)
    // (Demo 05/12 bản đầu bỏ sót 31/10: ghi giảm 64% thay vì 65%).
    case 'thang':
      final e = dangChay ? now : den;
      final d = DateTime(e.year, e.month - 1, e.day, e.hour, e.minute, e.second);
      return (
        ky: (tu: DateTime(tu.year, tu.month - 1, 1), den: d.isAfter(tu) ? tu : d),
        nhan: 'so với tháng trước${dangChay ? ' (cùng số ngày)' : ''}',
      );
    case 'nam':
      final e = dangChay ? now : den;
      return (
        ky: (tu: DateTime(tu.year - 1, tu.month, tu.day), den: DateTime(e.year - 1, e.month, e.day, e.hour, e.minute, e.second)),
        nhan: 'so với cùng kỳ năm ${tu.year - 1}',
      );
    default:
      // Lùi nguyên số ngày của kỳ rồi lấy đúng phần đã qua: 05/12–05/12 lúc 10:00 so 0h–10h ngày 04/12,
      // không so 14h–24h hôm qua (bản đầu lấy [tu − phần đã qua, tu)).
      final soNgay = (den.difference(tu).inHours / 24).round();
      final t = DateTime(tu.year, tu.month, tu.day - soNgay);
      return (ky: (tu: t, den: t.add(daQua)), nhan: 'so với $soNgay ngày liền trước');
  }
}

/// Tên app tự đặt cho món giá giờ: "Tiền giờ 60.000 đ" (cũ), "Giờ chơi 60.000 đ/giờ" (từ 26/11).
/// Dùng khi danh sách món chưa tải để biết danh mục.
bool laTenMonGio(String ten) => ten.startsWith('Tiền giờ ') || ten.startsWith('Giờ chơi ');

/// "tăng 12%" / "giảm 5,0%" / "bằng"; null khi kỳ trước không có số (không so được).
/// Viết bằng chữ, không dùng ▲▼: phông của app không có hai ký hiệu này (ảnh thử 05/12 ra ô vuông).
String? doiPhanTram(double nay, double truoc) {
  if (truoc <= 0) return null;
  final p = (nay - truoc) / truoc * 100;
  if (p.abs() < 0.5) return 'bằng';
  final so = p.abs() >= 10 ? p.abs().toStringAsFixed(0) : p.abs().toStringAsFixed(1).replaceAll('.', ',');
  return '${p > 0 ? 'tăng' : 'giảm'} $so%';
}

/// Nguồn đơn theo cột orders.source_type. Đơn QR tại bàn được nhân viên duyệt vào bàn nên tính "Tại bàn".
String nhanNguonDon(String? sourceType) => switch (sourceType) {
      'ban' || 'ban_manual' || 'qr_table' => 'Tại bàn',
      'pos' => 'Bán ở quầy',
      'qr_counter' => 'QR mang đi',
      _ => 'Khác',
    };

class NguonVaGiam {
  /// Nguồn → (tiền, số đơn), xếp tiền giảm dần.
  final List<({String nguon, double tien, int don})> nguon;
  final double giamGia;
  final int donGiam;
  const NguonVaGiam({this.nguon = const [], this.giamGia = 0, this.donGiam = 0});
  static const empty = NguonVaGiam();
  double get tong => nguon.fold(0.0, (s, n) => s + n.tien);
}

/// Gom đơn đã thanh toán (các cột source_type, total_amount|total, discount|discount_amount).
NguonVaGiam gomNguonVaGiam(Iterable<Map<String, dynamic>> donHang) {
  final m = <String, ({double tien, int don})>{};
  var giam = 0.0;
  var donGiam = 0;
  double so(Object? v) => (v as num?)?.toDouble() ?? 0;
  for (final o in donHang) {
    final tien = so(o['total_amount'] ?? o['total']);
    final n = nhanNguonDon(o['source_type'] as String?);
    final cu = m[n];
    m[n] = (tien: (cu?.tien ?? 0) + tien, don: (cu?.don ?? 0) + 1);
    final g = so(o['discount']) > 0 ? so(o['discount']) : so(o['discount_amount']);
    if (g > 0) {
      giam += g;
      donGiam++;
    }
  }
  final ds = [for (final e in m.entries) (nguon: e.key, tien: e.value.tien, don: e.value.don)]
    ..sort((a, b) => b.tien.compareTo(a.tien));
  return NguonVaGiam(nguon: ds, giamGia: giam, donGiam: donGiam);
}

String _tienGon(double v) {
  if (v >= 1e6) {
    final t = v / 1e6;
    return '${(t >= 10 ? t.toStringAsFixed(0) : t.toStringAsFixed(1)).replaceAll('.', ',')} triệu';
  }
  if (v >= 1000) return '${(v / 1000).round()}k';
  return '${v.round()} đ';
}

/// 2–4 câu ngắn đọc là hiểu, không cần nhìn biểu đồ. Chỉ nói điều có số.
List<String> nhanXetDoanhThu({
  required String tenKy,
  required double doanhThu,
  required int soDon,
  double? doanhThuTruoc,
  String? nhanSo,
  ({String nhan, double tien})? dinh,
  ({String ten, double sl})? monChay,
  double tienMat = 0,
  double chuyenKhoan = 0,
  double the = 0,
  NguonVaGiam nguon = NguonVaGiam.empty,
}) {
  if (doanhThu <= 0 || soDon <= 0) return ['Chưa có đơn nào $tenKy.'];
  final out = <String>[];
  final doi = doanhThuTruoc == null ? null : doiPhanTram(doanhThu, doanhThuTruoc);
  final dau = '${tenKy[0].toUpperCase()}${tenKy.substring(1)} bán ${_tienGon(doanhThu)}, $soDon đơn';
  if (doi == null || nhanSo == null) {
    out.add('$dau.');
  } else if (doi == 'bằng') {
    out.add('$dau, bằng ${nhanSo.replaceFirst('so với ', '')}.');
  } else {
    out.add('$dau, ${doi.startsWith('tăng') ? 'cao hơn' : 'thấp hơn'} ${doi.split(' ').last} $nhanSo.');
  }
  if (dinh != null && dinh.tien > 0) out.add('Đông nhất ${dinh.nhan}: ${_tienGon(dinh.tien)}.');
  if (monChay != null && monChay.sl > 0) {
    final sl = monChay.sl == monChay.sl.roundToDouble() ? monChay.sl.toStringAsFixed(0) : monChay.sl.toString();
    out.add('Món bán chạy nhất: ${monChay.ten} ($sl phần).');
  }
  // Chia cho doanh thu như khối "Theo phương thức thanh toán" để hai chỗ ghi cùng một số (Demo 05/12: 61% vs 60,2%).
  final tongTt = tienMat + chuyenKhoan + the;
  final mau = doanhThu > tongTt ? doanhThu : tongTt;
  if (tongTt > 0) {
    final pm = (tienMat / mau * 100).round();
    out.add(tienMat >= chuyenKhoan + the
        ? 'Tiền mặt chiếm $pm%.'
        : 'Chuyển khoản, thẻ chiếm ${((chuyenKhoan + the) / mau * 100).round()}%.');
  }
  // Nguồn đứng đầu là "Khác" (đơn mẫu của quán Demo) thì câu này không giúp gì, bỏ.
  if (nguon.nguon.length > 1 && nguon.tong > 0 && nguon.nguon.first.nguon != 'Khác') {
    final n = nguon.nguon.first;
    out.add('${n.nguon} chiếm ${(n.tien / nguon.tong * 100).round()}% tiền đơn.');
  }
  return out;
}

/// Bọc ô CSV: có dấu phẩy, ngoặc kép hoặc xuống dòng thì đặt trong "…".
/// Ô chữ (tên món…) bắt đầu bằng = + - @ thêm dấu ' để Excel không chạy như công thức (như csvCell của Thu Chi).
String _o(Object? v) {
  var s = '$v';
  if (v is String && s.isNotEmpty && '=+-@'.contains(s[0])) s = "'$s";
  return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

/// Tệp CSV mở được bằng Excel (có BOM để Excel đọc đúng tiếng Việt). Tiền ghi số nguyên, không dấu chấm.
String csvBaoCaoDoanhThu({
  required String tenKy,
  required DateTime xuatLuc,
  required double doanhThu,
  required int soDon,
  required double tienMat,
  required double chuyenKhoan,
  required double the,
  double giamGia = 0,
  double tienHuy = 0,
  int luotHuy = 0,
  String? soVoiKyTruoc,
  required String tenCot,
  required List<({String nhan, int don, double tien})> dong,
  List<({String ten, double sl, double tien})> monChay = const [],
  NguonVaGiam nguon = NguonVaGiam.empty,
}) {
  final b = StringBuffer('﻿');
  void hang(List<Object?> o) => b.writeln(o.map(_o).join(','));
  String t(double v) => v.round().toString();
  hang(['BÁO CÁO DOANH THU', tenKy]);
  hang(['Xuất lúc', DateFormat('dd/MM/yyyy HH:mm').format(xuatLuc)]);
  b.writeln();
  hang(['Tóm tắt', 'Giá trị']);
  hang(['Doanh thu (đ)', t(doanhThu)]);
  hang(['Số đơn', soDon]);
  hang(['Trung bình mỗi đơn (đ)', soDon > 0 ? t(doanhThu / soDon) : '0']);
  if (soVoiKyTruoc != null) hang(['So với kỳ trước', soVoiKyTruoc]);
  hang(['Tiền mặt (đ)', t(tienMat)]);
  hang(['Chuyển khoản (đ)', t(chuyenKhoan)]);
  hang(['Thẻ (đ)', t(the)]);
  hang(['Giảm giá, voucher (đ)', t(giamGia)]);
  hang(['Huỷ món, huỷ bàn (đ)', t(tienHuy)]);
  hang(['Số lượt huỷ', luotHuy]);
  b.writeln();
  hang([tenCot, 'Số đơn', 'Doanh thu (đ)']);
  for (final d in dong) {
    hang([d.nhan, d.don, t(d.tien)]);
  }
  if (monChay.isNotEmpty) {
    b.writeln();
    hang(['Món bán chạy', 'Số lượng', 'Doanh thu (đ)']);
    for (final m in monChay) {
      hang([m.ten, m.sl == m.sl.roundToDouble() ? m.sl.toStringAsFixed(0) : m.sl, t(m.tien)]);
    }
  }
  if (nguon.nguon.isNotEmpty) {
    b.writeln();
    hang(['Nguồn đơn', 'Số đơn', 'Tiền đơn (đ)']);
    for (final n in nguon.nguon) {
      hang([n.nguon, n.don, t(n.tien)]);
    }
  }
  return b.toString();
}
