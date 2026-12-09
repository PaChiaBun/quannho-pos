// Giao diện khung giá theo giờ + làm tròn (đợt 1 lộ trình tính giờ). Nằm trong hộp "Đặt giá giờ"
// (TinhGioGiaGioSheet); trạng thái do hộp đó giữ và lưu một lần cùng giá một giờ.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/utils/money_formatter.dart';
import 'gia_gio.dart';
import 'goi_gio_ui.dart';
import 'ngay_le_ui.dart';
import 'tinh_gio_widgets.dart' show ngayLeProvider;

const _kNavy = Color(0xFF1C2151);
const _kCream = Color(0xFFFFF8F0);
const _kTeal = Color(0xFF0D9488);
const _kRed = Color(0xFFEF4444);

TextStyle _chu(double size, FontWeight w, [Color? c]) =>
    GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: w, color: c ?? _kNavy);
Color _nhat(double a) => _kNavy.withValues(alpha: a);

String _phutChu(int p) => p == 0
    ? 'Không'
    : p < 60
        ? '$p phút'
        : p % 60 == 0
            ? '${p ~/ 60} giờ'
            : '${p ~/ 60} giờ ${p % 60}';

/// Tóm tắt một dòng: "Tính theo từng phút", "2 khung giá · làm tròn 30 phút · tối thiểu 1 giờ".
String tomTatGiaGio(GiaGioCaiDat c) {
  if (c.laMacDinh && c.goi.isEmpty) return 'Chưa cài · tính theo từng phút, một giá';
  return [
    if (c.goi.isNotEmpty) '${c.goi.length} gói giờ',
    if (c.khung.isNotEmpty) '${c.khung.length} khung giá',
    if (c.block > 1) 'làm tròn ${_phutChu(c.block)}${c.anHan > 0 ? ' (ân hạn ${c.anHan} phút)' : ''}',
    if (c.toiThieu > 0) 'tối thiểu ${_phutChu(c.toiThieu)}',
  ].join(' · ');
}

/// Phần "Giá theo giờ & làm tròn" (mở / đóng được).
class GiaGioCaiThem extends StatelessWidget {
  final GiaGioCaiDat caiDat;
  final bool mo;
  final bool khoa;
  final VoidCallback onMo;
  final ValueChanged<GiaGioCaiDat> onDoi;
  /// Giá một giờ đang gõ ở hộp Đặt giá giờ (để so giá khung / gói với giá thường). null = chưa có.
  final double? giaGoc;

  const GiaGioCaiThem({
    super.key,
    required this.caiDat,
    required this.mo,
    required this.khoa,
    required this.onMo,
    required this.onDoi,
    this.giaGoc,
  });

  Future<void> _suaKhung(BuildContext context, int? viTri) async {
    final kq = await showModalBottomSheet<KhungGia>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => KhungGiaSheet(khung: viTri == null ? null : caiDat.khung[viTri], giaGoc: giaGoc),
    );
    if (kq == null) return;
    final ds = [...caiDat.khung];
    if (viTri == null) {
      ds.add(kq);
    } else {
      ds[viTri] = kq;
    }
    onDoi(caiDat.copyWith(khung: ds));
  }

  Future<void> _suaGoi(BuildContext context, int? viTri) async {
    final kq = await showModalBottomSheet<GoiGio>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => GoiGioSheet(
        giaGoc: giaGoc,
        goi: viTri == null ? null : caiDat.goi[viTri],
        daCo: {for (var i = 0; i < caiDat.goi.length; i++) if (i != viTri) caiDat.goi[i].soPhut},
      ),
    );
    if (kq == null) return;
    final ds = [...caiDat.goi];
    if (viTri == null) {
      ds.add(kq);
    } else {
      ds[viTri] = kq;
    }
    ds.sort((a, b) => a.soPhut.compareTo(b.soPhut));
    onDoi(caiDat.copyWith(goi: ds));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _nhat(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onMo,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: _kTeal.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                    child: const Icon(Icons.tune_rounded, size: 20, color: _kTeal),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Giá theo giờ & làm tròn', style: _chu(14.5, FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text(tomTatGiaGio(caiDat), style: _chu(12, FontWeight.w600, _nhat(0.6))),
                      ],
                    ),
                  ),
                  Icon(mo ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: _nhat(0.6)),
                ],
              ),
            ),
          ),
          if (mo) ...[
            Divider(height: 1, color: _nhat(0.08)),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              child: Text('Gói giờ', style: _chu(13.5, FontWeight.w800)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Text(
                'Bán trọn gói, ví dụ 2 giờ 100.000 đ. Về sớm vẫn tính đủ gói; chơi lố tính thêm theo giá giờ.',
                style: _chu(12, FontWeight.w500, _nhat(0.6)),
              ),
            ),
            for (var i = 0; i < caiDat.goi.length; i++)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 8, 8),
                child: Material(
                  color: _kCream,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: khoa ? null : () => _suaGoi(context, i),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 0, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.timer_outlined, size: 20, color: _kTeal),
                          const SizedBox(width: 8),
                          Expanded(child: Text(caiDat.goi[i].ten, style: _chu(13.5, FontWeight.w700))),
                          Text(fmtVnd(caiDat.goi[i].gia), style: _chu(14, FontWeight.w800, _kTeal)),
                          IconButton(
                            tooltip: 'Xoá gói',
                            onPressed: khoa ? null : () => onDoi(caiDat.copyWith(goi: [...caiDat.goi]..removeAt(i))),
                            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: _kRed),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: OutlinedButton.icon(
                onPressed: khoa || caiDat.goi.length >= 6 ? null : () => _suaGoi(context, null),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Thêm gói giờ'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kNavy,
                  minimumSize: const Size(0, 44),
                  side: BorderSide(color: _nhat(0.25)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: _chu(13.5, FontWeight.w700),
                ),
              ),
            ),
            Divider(height: 16, color: _nhat(0.08), indent: 14, endIndent: 14),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Text('Giá theo khung giờ', style: _chu(13.5, FontWeight.w800)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Text(
                'Ngoài các khung này tính giá một giờ ở trên. Khung nằm trên được ưu tiên khi hai khung trùng giờ.'
                '${caiDat.khung.any((k) => k.coNgayLe) ? ' Vào ngày lễ, khung có "ngày lễ" luôn được ưu tiên.' : ''}',
                style: _chu(12, FontWeight.w500, _nhat(0.6)),
              ),
            ),
            for (var i = 0; i < caiDat.khung.length; i++) _dongKhung(context, i),
            if (caiDat.khung.any((k) => k.coNgayLe)) const _DongNgayLe(),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
              child: OutlinedButton.icon(
                onPressed: khoa || caiDat.khung.length >= 12 ? null : () => _suaKhung(context, null),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Thêm khung giá'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _kNavy,
                  minimumSize: const Size(0, 44),
                  side: BorderSide(color: _nhat(0.25)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: _chu(13.5, FontWeight.w700),
                ),
              ),
            ),
            Divider(height: 16, color: _nhat(0.08), indent: 14, endIndent: 14),
            _nhom(
              'Tính tiền theo',
              [
                for (final b in kBlockPhut) (b == 1 ? 'Từng phút' : 'Mỗi ${_phutChu(b)}', b),
              ],
              caiDat.block,
              (b) => onDoi(caiDat.copyWith(block: b, anHan: caiDat.anHan < b ? caiDat.anHan : 0)),
              ghiChu: caiDat.block > 1 ? 'Chơi lố sang block mới thì tính trọn block đó.' : null,
            ),
            if (caiDat.block > 1)
              _nhom(
                'Ân hạn',
                [for (final a in const [0, 2, 3, 5, 10]) if (a < caiDat.block) (_phutChu(a), a)],
                caiDat.anHan,
                (a) => onDoi(caiDat.copyWith(anHan: a)),
                ghiChu: caiDat.anHan > 0
                    ? 'Lố không quá ${caiDat.anHan} phút thì chưa tính sang block mới.'
                    : null,
              ),
            _nhom(
              'Chơi tối thiểu',
              [for (final t in const [0, 15, 30, 60, 120]) (_phutChu(t), t)],
              caiDat.toiThieu,
              (t) => onDoi(caiDat.copyWith(toiThieu: t)),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _dongKhung(BuildContext context, int i) {
    final k = caiDat.khung[i];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 8, 8),
      child: Material(
        color: _kCream,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: khoa ? null : () => _suaKhung(context, i),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${k.thuChu} · ${k.gioChu}${k.quaDem ? ' (qua đêm)' : ''}',
                          style: _chu(13, FontWeight.w700)),
                      Text('${fmtVnd(k.gia)}/giờ', style: _chu(14, FontWeight.w800, _kTeal)),
                    ],
                  ),
                ),
                if (i > 0)
                  IconButton(
                    tooltip: 'Đưa lên (ưu tiên hơn)',
                    onPressed: khoa
                        ? null
                        : () {
                            final ds = [...caiDat.khung];
                            ds.insert(i - 1, ds.removeAt(i));
                            onDoi(caiDat.copyWith(khung: ds));
                          },
                    icon: Icon(Icons.arrow_upward_rounded, size: 20, color: _nhat(0.6)),
                  ),
                IconButton(
                  tooltip: 'Xoá khung',
                  onPressed: khoa ? null : () => onDoi(caiDat.copyWith(khung: [...caiDat.khung]..removeAt(i))),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20, color: _kRed),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _nhom(String ten, List<(String, int)> lua, int dangChon, ValueChanged<int> chon, {String? ghiChu}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(ten, style: _chu(12.5, FontWeight.w800, _nhat(0.65))),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (nhan, gt) in lua)
                ChoiceChip(
                  label: Text(nhan),
                  selected: gt == dangChon,
                  onSelected: khoa ? null : (_) => chon(gt),
                  showCheckmark: false,
                  labelStyle: _chu(12.5, FontWeight.w700, gt == dangChon ? Colors.white : _kNavy),
                  selectedColor: _kNavy,
                  backgroundColor: Colors.white,
                  side: BorderSide(color: gt == dangChon ? _kNavy : _nhat(0.18)),
                  shape: const StadiumBorder(),
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                ),
            ],
          ),
          if (ghiChu != null) ...[
            const SizedBox(height: 4),
            Text(ghiChu, style: _chu(11.5, FontWeight.w500, _nhat(0.6))),
          ],
        ],
      ),
    );
  }
}

/// Hộp thêm / sửa một khung giá. Trả về khung mới (null = huỷ).
class KhungGiaSheet extends ConsumerStatefulWidget {
  final KhungGia? khung;
  /// Giá một giờ thường của bàn (so "khung này +50%"). null = không hiện dòng so.
  final double? giaGoc;
  const KhungGiaSheet({super.key, this.khung, this.giaGoc});

  @override
  ConsumerState<KhungGiaSheet> createState() => _KhungGiaSheetState();
}

class _KhungGiaSheetState extends ConsumerState<KhungGiaSheet> {
  static const _tenThu = {1: 'T2', 2: 'T3', 3: 'T4', 4: 'T5', 5: 'T6', 6: 'T7', 7: 'CN'};
  late Set<int> _thu = {...?widget.khung?.thu};
  late int _tu = widget.khung?.tuPhut ?? 17 * 60;
  late int _den = widget.khung?.denPhut ?? 23 * 60;
  late bool _caNgay = widget.khung?.caNgay ?? false;
  late final _giaCtrl = TextEditingController(
    text: widget.khung == null ? '' : fmtVnd(widget.khung!.gia).replaceAll(' đ', ''),
  );
  String? _loi;

  @override
  void initState() {
    super.initState();
    if (_thu.isEmpty) _thu = {1, 2, 3, 4, 5, 6, 7};
  }

  @override
  void dispose() {
    _giaCtrl.dispose();
    super.dispose();
  }

  int? get _gia => int.tryParse(_giaCtrl.text.replaceAll('.', ''));

  Future<void> _chonGio(bool laTu) async {
    final p = laTu ? _tu : _den;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: p ~/ 60, minute: p % 60),
      helpText: laTu ? 'Khung bắt đầu lúc' : 'Khung kết thúc lúc',
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t == null) return;
    setState(() {
      if (laTu) {
        _tu = t.hour * 60 + t.minute;
      } else {
        _den = t.hour * 60 + t.minute;
      }
      _loi = null;
    });
  }

  void _luu() {
    final gia = _gia;
    if (_thu.isEmpty) return setState(() => _loi = 'Chọn ít nhất một ngày, hoặc bật Ngày lễ.');
    if (gia == null) return setState(() => _loi = 'Nhập giá một giờ của khung này.');
    if (!_caNgay && _tu == _den) return setState(() => _loi = 'Giờ bắt đầu và kết thúc trùng nhau. Muốn cả ngày thì bật "Cả ngày".');
    Navigator.pop(
      context,
      KhungGia(thu: _thu, tuPhut: _caNgay ? 0 : _tu, denPhut: _caNgay ? 0 : _den, gia: gia.toDouble()),
    );
  }

  /// Nút nhanh chỉ đổi các thứ, giữ nguyên Ngày lễ ([thu] rỗng = "Chỉ ngày lễ").
  Widget _nutNhanh(String nhan, Set<int> thu) {
    final thuNay = _thu.where((d) => d != kThuNgayLe).toSet();
    final chon = thu.isEmpty
        ? thuNay.isEmpty && _thu.contains(kThuNgayLe)
        : thuNay.length == thu.length && thuNay.containsAll(thu);
    return ChoiceChip(
      label: Text(nhan),
      selected: chon,
      onSelected: (_) => setState(() {
        _thu = thu.isEmpty ? {kThuNgayLe} : {...thu, if (_thu.contains(kThuNgayLe)) kThuNgayLe};
        _loi = null;
      }),
      showCheckmark: false,
      labelStyle: _chu(12.5, FontWeight.w700, chon ? Colors.white : _kNavy),
      selectedColor: _kNavy,
      backgroundColor: Colors.white,
      side: BorderSide(color: chon ? _kNavy : _nhat(0.18)),
      shape: const StadiumBorder(),
    );
  }

  Widget _oGio(String nhan, int phut, bool laTu) => Expanded(
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: _nhat(0.14))),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _caNgay ? null : () => _chonGio(laTu),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(nhan, style: _chu(12, FontWeight.w600, _nhat(0.6))),
                  Text(gioPhutChu(phut), style: _chu(22, FontWeight.w800, _caNgay ? _nhat(0.3) : _kNavy)),
                ],
              ),
            ),
          ),
        ),
      );

  /// Ô một ngày trong hàng chọn ngày (T2…CN, và ô "Lễ" màu cam).
  Widget _oNgay(int d) {
    final le = d == kThuNgayLe;
    final chon = _thu.contains(d);
    const cam = Color(0xFFE8590C);
    return Semantics(
      button: true,
      selected: chon,
      label: le ? 'Ngày lễ' : _tenThu[d],
      child: GestureDetector(
        onTap: () => setState(() {
          chon ? _thu.remove(d) : _thu.add(d);
          _loi = null;
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: chon ? (le ? cam : _kNavy) : (le ? const Color(0xFFFFF4EE) : Colors.white),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: chon ? (le ? cam : _kNavy) : (le ? const Color(0xFFF4B9A1) : _nhat(0.16)),
              width: 1.5,
            ),
            boxShadow: chon && le ? [BoxShadow(color: cam.withValues(alpha: 0.28), blurRadius: 12, offset: const Offset(0, 5))] : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(le ? 'Lễ' : _tenThu[d]!,
                style: _chu(13.5, FontWeight.w800, chon ? Colors.white : (le ? const Color(0xFFC2410C) : _kNavy))),
          ),
        ),
      ),
    );
  }

  /// Ô lịch nhỏ: ngày to, tháng nhỏ ("31" / "T12").
  Widget _toLich(DateTime d) => Container(
        width: 44,
        height: 48,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF4EE),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: const Color(0xFFF8D3C2)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(d.day.toString().padLeft(2, '0'), style: _chu(16, FontWeight.w800, const Color(0xFFC2410C))),
            Text('T${d.month}', style: _chu(10.5, FontWeight.w700, const Color(0xFF9A3412))),
          ],
        ),
      );

  /// Khi bật Lễ: các ngày lễ sắp tới của quán dạng ô lịch + "Sửa ›".
  Widget _hopNgayLe() {
    final sapToi = ngayLeSapToi(ref.watch(ngayLeProvider).value ?? const [], DateTime.now());
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF8),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: sapToi.isEmpty ? _kRed.withValues(alpha: 0.5) : const Color(0xFFF4B9A1), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(sapToi.isEmpty ? 'Quán chưa có ngày lễ nào' : 'Ngày lễ sắp tới của quán',
                    style: _chu(13, FontWeight.w800, sapToi.isEmpty ? _kRed : const Color(0xFF9A3412))),
              ),
              TextButton(
                onPressed: () => moNgayLeSheet(context),
                style: TextButton.styleFrom(foregroundColor: _kNavy, textStyle: _chu(13, FontWeight.w800), minimumSize: const Size(48, 36)),
                child: Text(sapToi.isEmpty ? 'Thêm ›' : 'Sửa ›'),
              ),
            ],
          ),
          if (sapToi.isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                for (final n in sapToi.take(4)) _toLich(n.ngay),
                if (sapToi.length > 4)
                  Text('+${sapToi.length - 4} ngày', style: _chu(12.5, FontWeight.w700, const Color(0xFF9A3412))),
              ],
            ),
          ],
          const SizedBox(height: 6),
          Text('Vào ngày lễ, khung này luôn được ưu tiên hơn khung thường.',
              style: _chu(12, FontWeight.w500, const Color(0xFF7C5A4A))),
        ],
      ),
    );
  }

  /// "Giá thường 60.000 đ · khung này +50%" (null khi chưa đủ số để so).
  String? _soGiaThuong() {
    final goc = widget.giaGoc, gia = _gia;
    if (goc == null || goc <= 0 || gia == null) return null;
    final pt = ((gia - goc) / goc * 100).round();
    final ten = _thu.length == 1 && _thu.contains(kThuNgayLe) ? 'ngày lễ' : 'khung này';
    return 'Giá thường ${fmtVnd(goc)} · $ten ${pt == 0 ? 'bằng giá thường' : pt > 0 ? '+$pt%' : '$pt%'}';
  }

  @override
  Widget build(BuildContext context) {
    final quaDem = !_caNgay && _den < _tu;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 12),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
        decoration: BoxDecoration(color: _kCream, borderRadius: BorderRadius.circular(26)),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: _nhat(0.15), borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 12),
              Text(widget.khung == null ? 'Thêm khung giá' : 'Sửa khung giá', style: _chu(18, FontWeight.w800)),
              const SizedBox(height: 12),
              Text('ÁP DỤNG', style: _chu(12, FontWeight.w800, _nhat(0.55))),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final d in [..._tenThu.keys, kThuNgayLe])
                    Expanded(
                      flex: d == kThuNgayLe ? 5 : 4,
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2.5), child: _oNgay(d)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  _nutNhanh('Mọi ngày', {1, 2, 3, 4, 5, 6, 7}),
                  _nutNhanh('T2–T6', {1, 2, 3, 4, 5}),
                  _nutNhanh('T7, CN', {6, 7}),
                  _nutNhanh('Chỉ ngày lễ', const {}),
                ],
              ),
              if (_thu.contains(kThuNgayLe)) ...[
                const SizedBox(height: 6),
                _hopNgayLe(),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Text('Giờ', style: _chu(12.5, FontWeight.w800, _nhat(0.65))),
                  const Spacer(),
                  Text('Cả ngày', style: _chu(13, FontWeight.w700)),
                  Switch(
                    value: _caNgay,
                    activeTrackColor: _kTeal,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: _kNavy.withValues(alpha: 0.18),
                    trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
                    onChanged: (v) => setState(() {
                      _caNgay = v;
                      _loi = null;
                    }),
                  ),
                ],
              ),
              Row(
                children: [
                  _oGio('Từ', _caNgay ? 0 : _tu, true),
                  const SizedBox(width: 10),
                  _oGio('Đến', _caNgay ? 0 : _den, false),
                ],
              ),
              if (quaDem) ...[
                const SizedBox(height: 6),
                Text('Qua đêm: từ ${gioPhutChu(_tu)} tới ${gioPhutChu(_den)} hôm sau.',
                    style: _chu(12, FontWeight.w600, _kTeal)),
              ],
              const SizedBox(height: 12),
              Text(_thu.length == 1 && _thu.contains(kThuNgayLe) ? 'GIÁ MỘT GIỜ NGÀY LỄ' : 'GIÁ MỘT GIỜ TRONG KHUNG',
                  style: _chu(12, FontWeight.w800, _nhat(0.55))),
              const SizedBox(height: 6),
              TextField(
                controller: _giaCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [SoChamFormatter()],
                onChanged: (_) => setState(() => _loi = null),
                style: _chu(22, FontWeight.w800),
                decoration: InputDecoration(
                  hintText: '0',
                  suffixText: 'đ / giờ',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: _nhat(0.14))),
                  enabledBorder:
                      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: _nhat(0.14))),
                  focusedBorder:
                      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: _kNavy)),
                ),
              ),
              if (_soGiaThuong() case final so?) ...[
                const SizedBox(height: 6),
                Text(so, style: _chu(12.5, FontWeight.w600, _nhat(0.6))),
              ],
              if (_loi != null) ...[
                const SizedBox(height: 8),
                Text(_loi!, style: _chu(13, FontWeight.w700, _kRed)),
              ],
              const SizedBox(height: 14),
              SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: _luu,
                  style: FilledButton.styleFrom(
                    backgroundColor: _kNavy,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: Text('Xong', style: _chu(15.5, FontWeight.w800, Colors.white)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Ngày lễ của quán: 4 ngày sắp tới · Sửa" dưới danh sách khung khi có khung Lễ.
class _DongNgayLe extends ConsumerWidget {
  const _DongNgayLe();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ngayLeSapToi(ref.watch(ngayLeProvider).value ?? const [], DateTime.now()).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 8, 4),
      child: Row(
        children: [
          Icon(Icons.celebration_rounded, size: 18, color: n == 0 ? _kRed : _kTeal),
          const SizedBox(width: 8),
          Expanded(
            child: Text(n == 0 ? 'Quán chưa có ngày lễ nào: khung ngày lễ chưa áp' : 'Ngày lễ của quán: $n ngày sắp tới',
                style: _chu(12.5, FontWeight.w700, n == 0 ? _kRed : _nhat(0.75))),
          ),
          TextButton(
            onPressed: () => moNgayLeSheet(context),
            style: TextButton.styleFrom(foregroundColor: _kNavy, textStyle: _chu(13, FontWeight.w800)),
            child: Text(n == 0 ? 'Thêm' : 'Sửa'),
          ),
        ],
      ),
    );
  }
}

/// Chỉ nhận chữ số, tự chèn dấu chấm hàng nghìn.
class SoChamFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue cu, TextEditingValue moi) {
    final so = moi.text.replaceAll(RegExp(r'[^0-9]'), '');
    final chu = so.isEmpty ? '' : fmtVnd(int.parse(so.length > 9 ? so.substring(0, 9) : so)).replaceAll(' đ', '');
    return TextEditingValue(text: chu, selection: TextSelection.collapsed(offset: chu.length));
  }
}
