import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';

import '../core/providers/app_providers.dart';
import '../core/providers/permission_provider.dart';
import '../core/services/staff_service.dart'
    show ShiftAdjustmentLog, ShiftRecord, StaffService, accountNamesFor;
import '../core/providers/dashboard_providers.dart';
import '../core/repositories/dashboard_repository.dart';
import '../core/utils/bao_cao_doanh_thu.dart';
import '../core/services/store_auth_service.dart';
import '../modules/finance/providers/finance_providers.dart';
import '../modules/finance/repository/finance_repository.dart';
import '../modules/bill_printer/providers/printer_settings_provider.dart';
import '../modules/bill_printer/screens/bill_preview_screen.dart';
import '../core/repositories/module_repository.dart';
import '../core/widgets/order_detail_dialog.dart';
import '../core/utils/app_logger.dart';
import 'einvoice_report_tab.dart';
import 'shift_adjustment_sheets.dart';
import '../modules/tinhluong/repository/staff_salary_config_repository.dart';
import '../modules/tinhluong/repository/tinhluong_repository.dart';
import '../modules/tinhluong/screens/payroll_report_screen.dart';
import '../modules/tinhluong/screens/payroll_report_summary_tab.dart';
import '../modules/tinhluong/screens/staff_salary_config_screen.dart';
import '../modules/tinh_gio/bao_cao_tinh_gio.dart' show BaoCaoTinhGioKhoi, khoangTuKy;
import '../modules/tinh_gio/tinh_gio.dart' show kDanhMucTienGio;
import '../modules/tinh_gio/tinh_gio_widgets.dart' show tinhGioModuleActiveProvider;
import '../core/utils/stagger.dart';
import 'chain_report_screen.dart';
import '../core/providers/session_provider.dart';
import '../core/utils/money_formatter.dart' show fmtVnd;
import '../core/utils/chain_compare.dart' show fmtPct;

// ─── Design Tokens (nhất quán với toàn app) ───────────────────────────────────
const _kNavy   = Color(0xFF1C2151);  // Đồng bộ với toàn app
const _kNavyL  = Color(0xFF2A3A8F);  // Navy nhạt hơn (gradient)
const _kOrange = Color(0xFFFF6B35);  // Accent cam
const _kGreen  = Color(0xFF2E7D32);  // Thu nhập
const _kRed    = Color(0xFFC62828);  // Chi phí
const _kGold   = Color(0xFFF9A825);  // Lợi nhuận
const _kInk    = Color(0xFF1A1207);  // Text chính
const _kMuted  = Color(0xFF9E9085);  // Text phụ
const _kBg     = Color(0xFFFFF8F0);  // Nền app — đồng bộ Cream
const _kCard   = Color(0xFFFFFFFF);  // Nền card
const _kBorder = Color(0xFFE8E2DA);  // Viền nhẹ

// ─── Period Enum ──────────────────────────────────────────────────────────────
enum ReportPeriod { today, week, month }
extension ReportPeriodX on ReportPeriod {
  String get label => switch (this) {
    ReportPeriod.today => 'Hôm nay',
    ReportPeriod.week  => 'Tuần này',
    ReportPeriod.month => 'Tháng này',
  };

  // Dynamic range — dùng weekStart / navYear+navMonth khi được truyền vào
  (int, int) rangeFor({DateTime? weekStart, int? navYear, int? navMonth, DateTime? selectedDay}) {
    final now = DateTime.now();
    switch (this) {
      case ReportPeriod.today:
        // Midnight ngày kế (exclusive)
        final d = selectedDay ?? now;
        final start   = DateTime(d.year, d.month, d.day);
        final endExcl = DateTime(d.year, d.month, d.day + 1);
        return (start.millisecondsSinceEpoch, endExcl.millisecondsSinceEpoch);
      case ReportPeriod.week:
        final mon    = weekStart ?? now.subtract(Duration(days: now.weekday - 1));
        final monDay = DateTime(mon.year, mon.month, mon.day);
        // Midnight tuần kế (exclusive) — phản ánh trọn vẹn chu kỳ 7 ngày lịch sử
        final endDay = DateTime(monDay.year, monDay.month, monDay.day + 7);
        return (monDay.millisecondsSinceEpoch, endDay.millisecondsSinceEpoch);
      case ReportPeriod.month:
        final y     = navYear  ?? now.year;
        final m     = navMonth ?? now.month;
        final start = DateTime(y, m, 1);
        // Midnight ngày 1 tháng kế (exclusive) — phản ánh trọn vẹn chu kỳ tháng lịch sử
        final endExcl = DateTime(y, m + 1, 1);
        return (start.millisecondsSinceEpoch, endExcl.millisecondsSinceEpoch);
    }
  }

  // Compat getter (tuần/tháng hiện tại)
  (int, int) get range => rangeFor();
}

/// Cụm chữ chỉ kỳ đang xem ("Tổng doanh thu …", "thất thoát do huỷ …") theo đúng ngày/tuần/tháng đang
/// chọn — trước đây luôn ghi "hôm nay"/"tháng này" kể cả khi đã lùi về hôm qua, tháng trước.
String reportPeriodPhrase(ReportPeriod p,
    {required DateTime day, required DateTime weekStart, required int year, required int month, DateTime? now}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  switch (p) {
    case ReportPeriod.today:
      final d = DateTime(day.year, day.month, day.day);
      if (d == today) return 'hôm nay';
      if (d == DateTime(n.year, n.month, n.day - 1)) return 'hôm qua';
      return 'ngày ${DateFormat('dd/MM').format(d)}';
    case ReportPeriod.week:
      final start = DateTime(weekStart.year, weekStart.month, weekStart.day);
      final end = DateTime(start.year, start.month, start.day + 6);
      if (!today.isBefore(start) && !today.isAfter(end)) return 'tuần này';
      return 'tuần ${DateFormat('dd/MM').format(start)}–${DateFormat('dd/MM').format(end)}';
    case ReportPeriod.month:
      if (year == n.year && month == n.month) return 'tháng này';
      return 'tháng $month/$year';
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// REPORT SCREEN
// ═══════════════════════════════════════════════════════════════════════════════
class ReportScreen extends ConsumerStatefulWidget {
  const ReportScreen({super.key});
  @override
  ConsumerState<ReportScreen> createState() => _ReportScreenState();
}

class _ReportBillsDay extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;
  void open(DateTime? day) => state = day;
}

/// Bán hàng › Đơn gần đây (hôm nay chưa có đơn) mở thẳng thẻ Hóa đơn ở ngày này; Báo cáo đọc khi mở rồi xoá.
final reportBillsDayProvider = NotifierProvider<_ReportBillsDay, DateTime?>(_ReportBillsDay.new);

class _ReportScreenState extends ConsumerState<ReportScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tab;
  DateTime? _billsDay;

  @override
  void initState() {
    super.initState();
    _billsDay = ref.read(reportBillsDayProvider);
    _tab = TabController(length: 9, vsync: this, initialIndex: _billsDay == null ? 0 : 8); // 8 = Hóa đơn
    if (_billsDay != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(reportBillsDayProvider.notifier).open(null);
      });
    }
  }
  @override
  void dispose() { _tab.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final todayStats = ref.watch(todayStatsProvider);
    final todayFin   = ref.watch(todayFinanceStatsProvider);
    final monthRev   = ref.watch(_monthRevProvider);

    Widget buildMainContent(bool isMobile, double contentWidth) {
      final scrollableTabs = isMobile || contentWidth < 860;
      // Cả khung cuộn nằm dưới thanh trạng thái: tab dính (pinned) từng chạy lên đè dưới
      // đồng hồ/pin (Sunmi 29/10/2026). Chỉ dải thanh trạng thái tô xanh, thân giữ nền kem.
      return Column(children: [
        Container(color: _kNavy, height: MediaQuery.paddingOf(context).top),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: NestedScrollView(
        headerSliverBuilder: (context, innerBoxIsScrolled) => [
          SliverToBoxAdapter(
            child: _buildHeaderTop(todayStats, todayFin, monthRev, isMobile),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _SliverTabBarDelegate(
              child: TabBar(
                controller: _tab,
                isScrollable: scrollableTabs,
                tabAlignment: scrollableTabs ? TabAlignment.start : TabAlignment.fill,
                indicatorColor: _kOrange,
                indicatorWeight: 3,
                dividerColor: Colors.transparent,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white38,
                labelStyle: TextStyle(fontWeight: FontWeight.w900, fontSize: isMobile ? 12.5 : 13),
                unselectedLabelStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: isMobile ? 11.5 : 12),
                padding: scrollableTabs ? const EdgeInsets.symmetric(horizontal: 8) : EdgeInsets.zero,
                tabs: const [
                  Tab(text: 'Doanh thu'),
                  Tab(text: 'Sản phẩm'),
                  Tab(text: 'Tài chính'),
                  Tab(text: 'Kho'),
                  Tab(text: 'Huỷ/Duyệt'),
                  Tab(text: 'Nhân viên'),
                  Tab(text: 'Lương'),
                  Tab(text: 'Voucher'),
                  Tab(text: 'Hóa đơn'),
                ],
              ),
            ),
          ),
        ],
        body: TabBarView(
          controller: _tab,
          children: [
            const _RevenueTab(),
            const _ProductTab(),
            const _FinanceTab(),
            const _KhoTab(),
            const _VoidAuditTab(),
            const _StaffAttendanceTab(),
            const PayrollReportSummaryTab(),
            const _VoucherTab(),
            EinvoiceReportTab(initialDay: _billsDay),
          ],
        ),
      ))),
      ]);
    }

    return Scaffold(
      backgroundColor: _kBg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth <= 700;
          final contentWidth = isMobile
              ? constraints.maxWidth
              : (constraints.maxWidth - 280).clamp(0.0, double.infinity);
          final mainContent = buildMainContent(isMobile, contentWidth);
          if (!isMobile) {
            return Row(children: [
              Expanded(flex: 3, child: mainContent),
              SizedBox(
                width: 280,
                child: _ReportRightPanel(
                  todayStats: todayStats,
                  todayFin: todayFin,
                  monthRev: monthRev,
                ),
              ),
            ]);
          }
          return mainContent;
        },
      ),
    );
  }

  Widget _buildHeaderTop(
    AsyncValue<DashboardStats> sA,
    AsyncValue<FinanceStats> fA,
    AsyncValue<double> mA,
    bool isMobile,
  ) {
    final s    = sA.value ?? DashboardStats.empty;
    final f    = fA.value ?? FinanceStats.empty;
    final mRev = mA.value ?? 0.0;
    final now  = DateTime.now();
    final dayStr = DateFormat('EEEE, dd/MM', 'vi').format(now);
    final isLoading = sA is AsyncLoading || fA is AsyncLoading || mA is AsyncLoading;

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [_kNavy, _kNavyL],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
      ),
      child: SafeArea(bottom: false, child: Column(children: [

        // ── AppBar ──────────────────────────────────────────────────────────
        Padding(padding: EdgeInsets.fromLTRB(16, isMobile ? 6 : 12, 4, 0), child: Row(
          children: [
            const Text('Báo cáo',
              style: TextStyle(color: Colors.white, fontSize: 20,
                fontWeight: FontWeight.w900, letterSpacing: -0.3)),
            const SizedBox(width: 8),
            Text(dayStr,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.45),
                fontSize: 12, fontWeight: FontWeight.w500)),
            const Spacer(),
            // Chỉ Chủ quán: báo cáo gộp nhiều cửa hàng/chi nhánh (server kiểm quyền lại)
            if (ref.watch(sessionProvider)?.isOwner == true)
              IconButton(
                tooltip: 'Báo cáo chuỗi cửa hàng',
                icon: const Icon(Icons.storefront_outlined, color: Colors.white54, size: 20),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ChainReportScreen()),
                ),
              ),
            IconButton(
              icon: Icon(
                isLoading ? Icons.hourglass_empty_rounded : Icons.refresh_rounded,
                color: Colors.white54, size: 20),
              onPressed: () {
                ref.invalidate(todayStatsProvider);
                ref.invalidate(todayFinanceStatsProvider);
                ref.invalidate(_monthRevProvider);
              },
            ),
          ],
        )),

        // ── 2 Hero cards ────────────────────────────────────────────────────
        Padding(padding: EdgeInsets.fromLTRB(16, isMobile ? 6 : 10, 16, 0), child: Row(
          children: [
            _HeroCard(
              label: 'Hôm nay',
              value: _fmtShort(s.todayRevenue),
              sub: '${s.todayOrders} đơn',
              accent: _kOrange,
              isHighlight: true,
              isMobile: isMobile,
            ),
            SizedBox(width: isMobile ? 8 : 10),
            _HeroCard(
              label: 'Tháng ${now.month}',
              value: _fmtShort(mRev),
              sub: 'lũy kế',
              accent: const Color(0xFF69F0AE),
              isHighlight: false,
              isMobile: isMobile,
            ),
          ],
        )),

        // ── 3 stat pills ────────────────────────────────────────────────────
        Padding(padding: EdgeInsets.fromLTRB(16, isMobile ? 8 : 10, 16, isMobile ? 8 : 12), child: Row(
          children: [
            // 05/12: hôm nay chưa ghi khoản chi thì "Lợi nhuận" từng bằng cả doanh thu (biên 100%) → ghi rõ chưa ghi chi
            _SmallStat(label: 'Chi phí',   value: f.expense > 0 ? _fmtShort(f.expense) : 'Chưa ghi', color: const Color(0xFFFF6B6B), isMobile: isMobile),
            _vDivider(isMobile: isMobile),
            _SmallStat(label: 'Lợi nhuận', value: f.expense > 0 ? _fmtShort(f.profit) : '—', color: const Color(0xFF69F0AE), isMobile: isMobile),
            _vDivider(isMobile: isMobile),
            _SmallStat(label: 'TB/đơn',    value: _fmtShort(s.avgOrderValue), color: const Color(0xFFFFD54F), isMobile: isMobile),
          ],
        )),
      ])),
    );
  }
}

class _SliverTabBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  _SliverTabBarDelegate({required this.child});
  @override
  double get minExtent => 48.0;
  @override
  double get maxExtent => 48.0;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(color: _kNavy, child: child);
  @override
  bool shouldRebuild(_SliverTabBarDelegate oldDelegate) => false;
}

// ── Month revenue provider ─────────────────────────────────────────────────────
final _monthRevProvider = FutureProvider.autoDispose<double>((ref) async {
  try {
    final repo = ref.read(dashboardRepositoryProvider);
    final now  = DateTime.now();
    final from = DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
    final to   = DateTime(now.year, now.month + 1, 1).millisecondsSinceEpoch;
    final stats = await repo.getStatsForRange(from, to);
    return stats.todayRevenue; // getStatsForRange trả về tổng trong khoảng
  } catch (e) {
    debugPrint('[ReportScreen] _monthRevProvider error: $e');
    return 0.0;
  }
});

// ── _HeroCard ──────────────────────────────────────────────────────────────
class _HeroCard extends StatelessWidget {
  final String label, value, sub;
  final Color accent;
  final bool isHighlight;
  final bool isMobile;
  const _HeroCard({required this.label, required this.value, required this.sub,
      required this.accent, required this.isHighlight, this.isMobile = false});

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: EdgeInsets.fromLTRB(isMobile ? 10 : 14, isMobile ? 8 : 12, isMobile ? 10 : 14, isMobile ? 8 : 12),
      decoration: BoxDecoration(
        // Cùng 1 màu kem nhạt cho cả 2 card
        color: const Color(0xFFFFF8F2),
        borderRadius: BorderRadius.circular(isMobile ? 12 : 16),
        border: Border.all(color: const Color(0xFFE8DDD4), width: 1),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withValues(alpha: 0.13),
            blurRadius: isMobile ? 8 : 12,
            offset: Offset(0, isMobile ? 2 : 4),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 7, height: 7,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(
            color: _kNavy.withValues(alpha: 0.50),
            fontSize: isMobile ? 10 : 11, fontWeight: FontWeight.w600,
          )),
        ]),
        SizedBox(height: isMobile ? 3 : 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: TextStyle(
            color: _kNavy.withValues(alpha: 0.88),
            fontSize: isMobile ? 18 : 22, fontWeight: FontWeight.w900, letterSpacing: -0.5,
          )),
        ),
        SizedBox(height: isMobile ? 2 : 5),
        Text(sub, style: TextStyle(
          color: _kNavy.withValues(alpha: 0.40),
          fontSize: isMobile ? 9 : 10, fontWeight: FontWeight.w600,
        )),
      ]),
    ),
  );
}

// ── Small stat widget ───────────────────────────────────────────────────────
class _SmallStat extends StatelessWidget {
  final String label, value;
  final Color color;
  final bool isMobile;
  const _SmallStat({required this.label, required this.value, required this.color, this.isMobile = false});
  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.50),
          fontSize: isMobile ? 9 : 10, fontWeight: FontWeight.w500)),
      SizedBox(height: isMobile ? 1 : 3),
      Text(value, style: TextStyle(color: color, fontSize: isMobile ? 13 : 15,
          fontWeight: FontWeight.w900, letterSpacing: -0.3)),
    ]),
  );
}

Widget _vDivider({bool isMobile = false}) => Container(
  width: 1, height: isMobile ? 18 : 28,
  margin: const EdgeInsets.symmetric(horizontal: 4),
  color: Colors.white.withValues(alpha: 0.12),
);


// ─── Period Chips (pill style) ────────────────────────────────────────────────
class _PeriodPills extends StatelessWidget {
  final ReportPeriod? current; final ValueChanged<ReportPeriod> onChanged;
  /// Tab Doanh thu (05/12): ô thứ tư "Kỳ khác" (30 ngày qua, năm nay, từ–đến); [extraOn] = đang xem kỳ khác.
  final String? extraLabel; final bool extraOn; final VoidCallback? onExtra;
  const _PeriodPills({required this.current, required this.onChanged, this.extraLabel, this.extraOn = false, this.onExtra});

  Widget _o(String label, bool chon, VoidCallback onTap) => Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: chon ? _kNavy : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          boxShadow: chon ? [BoxShadow(color: _kNavy.withValues(alpha: 0.25), blurRadius: 6, offset: const Offset(0, 2))] : null),
        child: Text(label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
            color: chon ? Colors.white : _kMuted))),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: _kNavy.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(12)),
    child: Row(children: [
      for (final p in ReportPeriod.values) _o(p.label, !extraOn && current == p, () => onChanged(p)),
      if (extraLabel != null) _o(extraLabel!, extraOn, onExtra ?? () {}),
    ]),
  );
}

// ═══════════════════════════════════════════════════════════════════════════════
// TAB 1 — DOANH THU
// ═══════════════════════════════════════════════════════════════════════════════
class _RevenueTab extends ConsumerStatefulWidget {
  const _RevenueTab();
  @override
  ConsumerState<_RevenueTab> createState() => _RevenueTabState();
}
class _RevenueTabState extends ConsumerState<_RevenueTab> {
  ReportPeriod       _period = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear  = DateTime.now().year;
  int _navMonth = DateTime.now().month;
  DashboardStats     _stats  = DashboardStats.empty;
  List<DailyRevenue>  _days  = [];
  List<HourlyRevenue> _hours = [];
  bool _loading = true;
  int? _selectedBar;
  StreamSubscription<List<HourlyRevenue>>? _hourSub;
  int _loadRequestId = 0;

  /// Kỳ khác của riêng tab Doanh thu (05/12): 30 ngày qua, năm nay, từ–đến. null = dùng [_period].
  DateTimeRange? _kyKhac;
  String _tenKyKhac = '';
  DashboardStats? _statsTruoc;
  String? _nhanSo;
  List<TopProduct> _top = const [];
  /// Phần số phụ (_taiThem) chưa xong: khối dưới hiện đang tải, nút Excel chờ (tránh tệp thiếu số).
  bool _dangTaiThem = false;
  NguonVaGiam _nguon = NguonVaGiam.empty;
  ({double tien, int luot}) _huy = (tien: 0.0, luot: 0);

  (int, int) _khoang() {
    final k = _kyKhac;
    if (k == null) {
      return _period.rangeFor(weekStart: _weekStart, navYear: _navYear, navMonth: _navMonth, selectedDay: _selectedDay);
    }
    return (DateTime(k.start.year, k.start.month, k.start.day).millisecondsSinceEpoch,
        DateTime(k.end.year, k.end.month, k.end.day + 1).millisecondsSinceEpoch);
  }

  bool get _theoGio => _kyKhac == null && _period == ReportPeriod.today;
  String get _loaiKy => _kyKhac != null
      ? (_tenKyKhac.startsWith('năm') ? 'nam' : 'tuy')
      : switch (_period) { ReportPeriod.today => 'ngay', ReportPeriod.week => 'tuan', ReportPeriod.month => 'thang' };
  String get _tenKy => _kyKhac != null
      ? _tenKyKhac
      : reportPeriodPhrase(_period, day: _selectedDay, weekStart: _weekStart, year: _navYear, month: _navMonth);
  /// Kỳ dài hơn 62 ngày (năm nay, từ–đến dài): biểu đồ và bảng gộp theo tháng.
  bool get _theoThang => _kyKhac != null && _kyKhac!.duration.inDays > 62;
  List<DailyRevenue> get _daysHien => _theoThang ? _gopTheoThang(_days) : _days;

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _hourSub?.cancel(); super.dispose(); }

  Future<void> _load() async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() { _loading = true; _selectedBar = null; });
    await _hourSub?.cancel();
    _hourSub = null;
    if (!mounted || requestId != _loadRequestId) return;
    try {
      final repo = ref.read(dashboardRepositoryProvider);
      final (from, to) = _khoang();
      setState(() { _statsTruoc = null; _top = const []; _nguon = NguonVaGiam.empty; _huy = (tien: 0.0, luot: 0); _dangTaiThem = true; });
      unawaited(_taiThem(from, to, requestId));
      if (_theoGio) {
        final stats = await repo.getStatsForRange(from, to);
        if (!mounted || requestId != _loadRequestId) return;
        setState(() { _stats = stats; _days = []; });
        _hourSub = repo.watchHourlyRevenue(_selectedDay).listen((h) {
          if (mounted && requestId == _loadRequestId) setState(() { _hours = h; _loading = false; });
        }, onError: (e) {
          debugPrint('[ReportScreen] watchHourlyRevenue error: $e');
          if (mounted && requestId == _loadRequestId) setState(() { _hours = []; _loading = false; });
        });
      } else {
        final results = await Future.wait([
          repo.getStatsForRange(from, to),
          repo.getDailyRevenue(from, to),
        ]);
        if (!mounted || requestId != _loadRequestId) return;
        setState(() {
          _stats = results[0] as DashboardStats;
          _days = results[1] as List<DailyRevenue>;
          _hours = [];
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint('[ReportScreen] _load error: $e');
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  /// Số phụ của tab (05/12): kỳ trước để so, top 5 món, nguồn đơn + giảm giá, tiền huỷ. Lỗi một phần thì phần đó trống.
  Future<void> _taiThem(int from, int to, int requestId) async {
    final repo = ref.read(dashboardRepositoryProvider);
    final tr = kyTruoc(
        tu: DateTime.fromMillisecondsSinceEpoch(from),
        den: DateTime.fromMillisecondsSinceEpoch(to),
        loai: _loaiKy,
        now: DateTime.now());
    Future<Object?> thu(Future<Object?> f) async {
      try {
        return await f;
      } catch (e) {
        debugPrint('[ReportScreen] _taiThem: $e');
        return null;
      }
    }

    final r = await Future.wait([
      thu(repo.getStatsForRange(tr.ky.tu.millisecondsSinceEpoch, tr.ky.den.millisecondsSinceEpoch)),
      thu(repo.getTopProductsForRangeCompat(from, to, limit: 10)), // dư chỗ để bỏ món tiền giờ
      thu(repo.getNguonVaGiam(from, to)),
      thu(repo.getVoidStatsForRange(from, to)),
    ]);
    if (!mounted || requestId != _loadRequestId) return;
    setState(() {
      _statsTruoc = r[0] as DashboardStats?;
      _nhanSo = tr.nhan;
      // Món giá giờ (danh mục "Tiền giờ") không phải món ăn uống: đã có khối "Các hoạt động tính giờ"
      // (Demo 05/12: "Tiền giờ 60.000 đ — 13 phần" lọt top 5). Tab Sản phẩm vẫn liệt kê đủ.
      // shortcut: danh mục chỉ biết khi danh sách món đã tải ở màn khác; chưa tải thì nhận theo tên app tự đặt.
      final monGio = {
        for (final p in ref.read(allProductsProvider).value ?? const [])
          if (p.category == kDanhMucTienGio) p.id
      };
      _top = ((r[1] as List<TopProduct>?) ?? const <TopProduct>[])
          .where((m) => !monGio.contains(m.productId) && !laTenMonGio(m.productName))
          .take(5)
          .toList();
      _nguon = (r[2] as NguonVaGiam?) ?? NguonVaGiam.empty;
      _huy = (r[3] as ({double tien, int luot})?) ?? (tien: 0.0, luot: 0);
      _dangTaiThem = false;
    });
  }

  static List<DailyRevenue> _gopTheoThang(List<DailyRevenue> days) {
    final m = <DateTime, DailyRevenue>{};
    for (final d in days) {
      final k = DateTime(d.date.year, d.date.month);
      final c = m[k];
      m[k] = DailyRevenue(
        date: k,
        revenue: (c?.revenue ?? 0) + d.revenue,
        orders: (c?.orders ?? 0) + d.orders,
        cashRevenue: (c?.cashRevenue ?? 0) + d.cashRevenue,
        transferRevenue: (c?.transferRevenue ?? 0) + d.transferRevenue,
        discount: (c?.discount ?? 0) + d.discount,
      );
    }
    return m.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  }

  Future<void> _chonKyKhac(BuildContext context) async {
    final now = DateTime.now();
    final homNay = DateTime(now.year, now.month, now.day);
    final chon = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _kCard,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.fromLTRB(20, 18, 20, 6),
          child: Align(alignment: Alignment.centerLeft,
            child: Text('Chọn kỳ khác', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _kNavy)))),
        ListTile(leading: const Icon(Icons.date_range_rounded, color: _kNavy), title: const Text('30 ngày qua'),
          onTap: () => Navigator.pop(c, '30')),
        ListTile(leading: const Icon(Icons.calendar_today_rounded, color: _kNavy), title: Text('Năm ${now.year}'),
          onTap: () => Navigator.pop(c, 'nam')),
        ListTile(leading: const Icon(Icons.edit_calendar_rounded, color: _kNavy), title: const Text('Từ ngày… đến ngày…'),
          onTap: () => Navigator.pop(c, 'tu')),
        if (_kyKhac != null)
          ListTile(leading: const Icon(Icons.close_rounded, color: _kMuted), title: const Text('Bỏ kỳ khác, về Hôm nay'),
            onTap: () => Navigator.pop(c, 'bo')),
        const SizedBox(height: 8),
      ])),
    );
    if (chon == null || !mounted) return;
    DateTimeRange? k;
    String ten = '';
    switch (chon) {
      case '30':
        k = DateTimeRange(start: homNay.subtract(const Duration(days: 29)), end: homNay);
        ten = '30 ngày qua';
      case 'nam':
        k = DateTimeRange(start: DateTime(now.year), end: homNay);
        ten = 'năm ${now.year}';
      case 'tu':
        if (!context.mounted) return;
        k = await showDateRangePicker(
          context: context,
          firstDate: DateTime(now.year - 2),
          lastDate: homNay,
          initialDateRange: _kyKhac ?? DateTimeRange(start: homNay.subtract(const Duration(days: 6)), end: homNay),
          helpText: 'Chọn từ ngày đến ngày',
          builder: (c, child) => Theme(data: Theme.of(c).copyWith(
            colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
        );
        if (k == null) return;
        ten = 'từ ${DateFormat('dd/MM').format(k.start)} đến ${DateFormat('dd/MM').format(k.end)}';
      case 'bo':
        setState(() { _kyKhac = null; _period = ReportPeriod.today; _selectedDay = homNay; });
        _load();
        return;
    }
    if (!mounted || k == null) return;
    setState(() { _kyKhac = k; _tenKyKhac = ten; });
    _load();
  }

  /// Dòng theo giờ (hôm nay / một ngày) hoặc theo ngày / tháng — dùng chung cho bảng và tệp CSV.
  List<({String nhan, int don, double tien})> _dongBang() => _theoGio
      ? [for (final h in _hours) if (h.revenue > 0 || h.orders > 0) (nhan: '${h.hour}h–${h.hour + 1}h', don: h.orders, tien: h.revenue)]
      : [for (final d in _daysHien) (nhan: DateFormat(_theoThang ? 'MM/yyyy' : 'dd/MM/yyyy').format(d.date), don: d.orders, tien: d.revenue)];

  Future<void> _xuatCsv(BuildContext context) async {
    try {
      final csv = csvBaoCaoDoanhThu(
        tenKy: _tenKy,
        xuatLuc: DateTime.now(),
        doanhThu: _stats.todayRevenue,
        soDon: _stats.todayOrders,
        tienMat: _stats.cashRevenue,
        chuyenKhoan: _stats.transferRevenue,
        the: _stats.cardRevenue,
        giamGia: _nguon.giamGia,
        tienHuy: _huy.tien,
        luotHuy: _huy.luot,
        soVoiKyTruoc: _statsTruoc == null ? null : doiPhanTram(_stats.todayRevenue, _statsTruoc!.todayRevenue),
        tenCot: _theoGio ? 'Giờ' : (_theoThang ? 'Tháng' : 'Ngày'),
        dong: _dongBang(),
        monChay: [for (final t in _top) (ten: t.productName, sl: t.totalQty, tien: t.totalRevenue)],
        nguon: _nguon,
      );
      final slug = _tenKy.replaceAll(RegExp(r'[^\w\d]+'), '_');
      final ten = 'Bao_cao_doanh_thu_${slug}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(ShareParams(
        sharePositionOrigin: box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size,
        text: 'Báo cáo doanh thu $_tenKy',
        files: [XFile.fromData(Uint8List.fromList(utf8.encode(csv)), mimeType: 'text/csv', name: ten)],
        fileNameOverrides: [ten],
      ));
    } catch (e, st) {
      AppLogger.error('report_screen', 'Lỗi xuất CSV báo cáo doanh thu: $e', e, st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Xuất file thất bại. Hãy chụp lại báo chủ app.')));
      }
    }
  }

  Future<void> _printReport(BuildContext context) async {
    final nowStr = DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now());
    final moneyFormatter = NumberFormat('#,###', 'vi_VN');
    String formatVnd(double v) => '${moneyFormatter.format(v)} đ';

    final String titleStr;
    final String periodLabel;
    if (_kyKhac != null) {
      periodLabel = '${DateFormat('dd/MM/yyyy').format(_kyKhac!.start)} - ${DateFormat('dd/MM/yyyy').format(_kyKhac!.end)}';
      titleStr = 'BÁO CÁO DOANH THU ${_tenKyKhac.toUpperCase()}';
    } else if (_period == ReportPeriod.week) {
      final endDay = _weekStart.add(const Duration(days: 6));
      periodLabel = 'Tuần ${DateFormat('dd/MM').format(_weekStart)} - ${DateFormat('dd/MM').format(endDay)}';
      titleStr = 'BÁO CÁO DOANH THU $periodLabel'.toUpperCase();
    } else if (_period == ReportPeriod.month) {
      periodLabel = 'Tháng $_navMonth/$_navYear';
      titleStr = 'BÁO CÁO DOANH THU $periodLabel'.toUpperCase();
    } else {
      final d = _selectedDay;
      final today = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
      final sel = DateTime(d.year, d.month, d.day);
      periodLabel = DateFormat('dd/MM/yyyy').format(d);
      if (sel == today) {
        titleStr = 'BÁO CÁO DOANH THU HÔM NAY';
      } else if (sel == today.subtract(const Duration(days: 1))) {
        titleStr = 'BÁO CÁO DOANH THU HÔM QUA';
      } else if (sel == today.subtract(const Duration(days: 2))) {
        titleStr = 'BÁO CÁO DOANH THU HÔM KIA';
      } else {
        titleStr = 'BÁO CÁO DOANH THU NGÀY $periodLabel';
      }
    }

    try {
      final doc = pw.Document();
      
      // Load Google fonts that support Vietnamese characters
      final font = await PdfGoogleFonts.robotoRegular();
      final fontBold = await PdfGoogleFonts.robotoBold();

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.roll80, // Định dạng cuộn nhiệt 80mm
          margin: const pw.EdgeInsets.all(10),
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Center(
                  child: pw.Text(titleStr, style: pw.TextStyle(font: fontBold, fontSize: 13, fontWeight: pw.FontWeight.bold)),
                ),
                pw.Center(
                  child: pw.Text('Kỳ báo cáo: $periodLabel', style: pw.TextStyle(font: font, fontSize: 9)),
                ),
                pw.Center(
                  child: pw.Text('Giờ in: $nowStr', style: pw.TextStyle(font: font, fontSize: 8)),
                ),
                pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
                
                // Tóm tắt
                pw.Text('TÓM TẮT DOANH THU', style: pw.TextStyle(font: fontBold, fontSize: 10, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Doanh thu:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text(formatVnd(_stats.todayRevenue), style: pw.TextStyle(font: fontBold, fontSize: 9)),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Số đơn:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text('${_stats.todayOrders} đơn', style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('TB/đơn:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text(formatVnd(_stats.avgOrderValue), style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Khách tích điểm:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text('${_stats.todayCustomers}', style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),

                // Phương thức thanh toán
                pw.Text('PHƯƠNG THỨC THANH TOÁN', style: pw.TextStyle(font: fontBold, fontSize: 10, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Tiền mặt:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text(formatVnd(_stats.cashRevenue), style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Chuyển khoản:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text(formatVnd(_stats.transferRevenue), style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text('Thẻ ngân hàng:', style: pw.TextStyle(font: font, fontSize: 9)),
                    pw.Text(formatVnd(_stats.cardRevenue), style: pw.TextStyle(font: font, fontSize: 9)),
                  ],
                ),
                pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),

                // Nhân viên thu ngân
                pw.Text('DOANH THU THEO THU NGÂN', style: pw.TextStyle(font: fontBold, fontSize: 10, fontWeight: pw.FontWeight.bold)),
                pw.SizedBox(height: 4),
                if (_stats.cashierRevenue.isEmpty)
                  pw.Text('Chưa có thông tin nhân viên', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey))
                else
                  ..._stats.cashierRevenue.entries.map((e) {
                    final detail = _stats.cashierDetails[e.key];
                    return pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Row(
                          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                          children: [
                            pw.Text('${e.key}:', style: pw.TextStyle(font: font, fontSize: 9)),
                            pw.Text(formatVnd(e.value), style: pw.TextStyle(font: fontBold, fontSize: 9)),
                          ],
                        ),
                        if (detail != null) ...[
                          pw.SizedBox(height: 2),
                          pw.Padding(
                            padding: const pw.EdgeInsets.only(left: 8),
                            child: pw.Text('Tiền mặt: ${formatVnd(detail.cash)} | CK: ${formatVnd(detail.transfer)}', 
                                style: pw.TextStyle(font: font, fontSize: 7, color: PdfColors.grey700)),
                          ),
                          pw.SizedBox(height: 4),
                        ],
                      ],
                    );
                  }),

                // Chi tiết các ngày (nếu là Tuần/Tháng)
                if (!_theoGio && _days.isNotEmpty) ...[
                  pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
                  pw.Text('CHI TIẾT DOANH THU HÀNG NGÀY', style: pw.TextStyle(font: fontBold, fontSize: 10, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 4),
                  ..._daysHien.where((d) => d.revenue > 0).map((d) {
                    final dStr = DateFormat(_theoThang ? 'MM/yyyy' : 'dd/MM').format(d.date);
                    return pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text('$dStr (${d.orders} đơn):', style: pw.TextStyle(font: font, fontSize: 9)),
                        pw.Text(formatVnd(d.revenue), style: pw.TextStyle(font: font, fontSize: 9)),
                      ],
                    );
                  }),
                ],
                pw.Divider(thickness: 1, borderStyle: pw.BorderStyle.dashed),
                
                pw.Center(
                  child: pw.Text('Powered by Quan Nho POS', style: pw.TextStyle(font: font, fontSize: 7, color: PdfColors.grey)),
                ),
              ],
            );
          },
        ),
      );
 
      final settings = ref.read(printerSettingsProvider);
      final reportCfg = StationPrinterDispatcher.reportPrinterConfig(settings);
      if (reportCfg.enabled && reportCfg.name.isNotEmpty) {
        await StationPrinterDispatcher.printReport(await doc.save(), settings);
      } else {
        final safeName = periodLabel
            .replaceAll(RegExp(r'[^\w\d_-]+'), '_')
            .replaceAll(RegExp(r'_+'), '_');
        await Printing.layoutPdf(
          onLayout: (PdfPageFormat format) async => doc.save(),
          name: 'Bao_cao_doanh_thu_$safeName',
        );
      }
    } catch (e, st) {
      AppLogger.error('report_screen', 'Lỗi in báo cáo PDF: $e', e, st);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('In báo cáo thất bại. Hãy chụp lại báo chủ app.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 80), children: [
      // 05/12: màn hẹp (điện thoại, Sunmi) 4 ô kỳ + 2 nút một hàng thì chữ bị cắt → nút xuống hàng riêng
      LayoutBuilder(builder: (context, c) {
        final pills = _PeriodPills(
              current: _period,
              onChanged: (p) { setState(() { _period = p; _kyKhac = null; }); _load(); },
              extraLabel: 'Kỳ khác',
              extraOn: _kyKhac != null,
              onExtra: () => _chonKyKhac(context),
            );
        final nut = <Widget>[
          Tooltip(
            message: 'Xuất file Excel (CSV)',
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _kNavy,
                side: const BorderSide(color: _kBorder),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: _loading || _dangTaiThem ? null : () => _xuatCsv(context),
              icon: const Icon(Icons.table_view_rounded, size: 18),
              label: Text(MediaQuery.sizeOf(context).width >= 900 ? 'Xuất Excel' : 'Excel',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 2,
            ),
            onPressed: () => _printReport(context),
            icon: const Icon(Icons.print_rounded, size: 18),
            label: const Text('In báo cáo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
          ),
        ];
        if (c.maxWidth >= 600) {
          return Row(children: [Expanded(child: pills), const SizedBox(width: 10), ...nut]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          pills,
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: nut),
        ]);
      }),
      // ── Nav ngày / tuần / tháng
      if (_kyKhac != null) ...[
        const SizedBox(height: 8),
        _thanhKyKhac(),
      ],
      if (_kyKhac == null && _period == ReportPeriod.today) ...[
        const SizedBox(height: 8),
        _ReportNavBar.day(
          date: _selectedDay,
          canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
              .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
          onPrev: () { setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1))); _load(); },
          onNext: () { setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1))); _load(); },
          onPick: () => _pickDay(context),
        ),
      ],
      if (_kyKhac == null && _period == ReportPeriod.week) ...[
        const SizedBox(height: 8),
        _ReportNavBar.week(
          weekStart: _weekStart,
          canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
            DateTime.now().add(const Duration(days: 1))),
          onPrev: () { setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7))); _load(); },
          onNext: () { setState(() => _weekStart = _weekStart.add(const Duration(days: 7))); _load(); },
          onPick: () => _pickWeek(context),
        ),
      ],
      if (_kyKhac == null && _period == ReportPeriod.month) ...[
        const SizedBox(height: 8),
        _ReportNavBar.month(
          year: _navYear, month: _navMonth,
          canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
          onPrev: () { setState(() { if (_navMonth == 1) { _navYear--; _navMonth = 12; } else { _navMonth--; } }); _load(); },
          onNext: () { setState(() { if (_navMonth == 12) { _navYear++; _navMonth = 1; } else { _navMonth++; } }); _load(); },
          onPick: () => _pickMonth(context),
        ),
      ],
      const SizedBox(height: 16),
      // ── Nhìn nhanh: vài câu đọc là hiểu (05/12)
      if (!_loading) ...[_buildNhanXet(), const SizedBox(height: 16)],
      // ── Highlight tổng (Tuần/Tháng/kỳ khác)
      if (!_theoGio && _stats.todayRevenue > 0)
        _buildTotalBanner(),
      if (!_theoGio && _stats.todayRevenue > 0)
        const SizedBox(height: 16),
      // ── Chart
      _SectionHeader(
        icon: Icons.bar_chart_rounded, color: _kNavy,
        title: _theoGio ? 'Doanh thu theo giờ' : (_theoThang ? 'Doanh thu theo tháng' : 'Doanh thu theo ngày')),
      if (!_loading && _dinh() != null) ...[
        const SizedBox(height: 4),
        Text('Cao nhất: ${_dinh()!.nhan} · ${_fmtShort(_dinh()!.tien)}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kOrange)),
      ],
      const SizedBox(height: 12),
      if (_loading) const _LoadingCard() else _buildChart(),
      const SizedBox(height: 24),
      _SectionHeader(icon: Icons.summarize_rounded, color: _kNavy, title: 'Tóm tắt kỳ này'),
      if ((_statsTruoc?.todayRevenue ?? 0) > 0 && _nhanSo != null) ...[ // kỳ trước không có đơn thì không có gì để so
        const SizedBox(height: 4),
        Text('Tăng / giảm là $_nhanSo', style: const TextStyle(fontSize: 12, color: _kMuted)),
      ],
      const SizedBox(height: 12),
      _buildSummary(),
      _buildThem(),
      _buildDailySalesTable(),
      // Quán bật module Các hoạt động tính giờ: thêm báo cáo tính giờ cùng kỳ (28/11 Chủ Quán: gộp vào Doanh thu)
      if (ref.watch(tinhGioModuleActiveProvider)) ...[
        const SizedBox(height: 24),
        Builder(builder: (_) {
          final (tu, den) = _khoang();
          return BaoCaoTinhGioKhoi(khoang: khoangTuKy(tu, den));
        }),
      ],
    ]);
  }

  Widget _thanhKyKhac() {
    final k = _kyKhac!;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(12), border: Border.all(color: _kBorder)),
      child: Row(children: [
        const Icon(Icons.date_range_rounded, size: 18, color: _kNavy),
        const SizedBox(width: 8),
        Expanded(child: Text(
          '${_tenKyKhac[0].toUpperCase()}${_tenKyKhac.substring(1)} · '
          '${DateFormat('dd/MM/yyyy').format(k.start)} – ${DateFormat('dd/MM/yyyy').format(k.end)}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kNavy),
          maxLines: 1, overflow: TextOverflow.ellipsis)),
        TextButton(onPressed: () => _chonKyKhac(context), child: const Text('Đổi')),
        IconButton(
          tooltip: 'Bỏ kỳ khác',
          icon: const Icon(Icons.close_rounded, size: 18, color: _kMuted),
          onPressed: () { setState(() => _kyKhac = null); _load(); }),
      ]),
    );
  }

  /// Giờ (xem một ngày) hoặc ngày / tháng có doanh thu cao nhất của kỳ.
  ({String nhan, double tien})? _dinh() {
    if (_theoGio) {
      if (_hours.isEmpty) return null;
      final h = _hours.reduce((a, b) => b.revenue > a.revenue ? b : a);
      return h.revenue > 0 ? (nhan: '${h.hour}h–${h.hour + 1}h', tien: h.revenue) : null;
    }
    final ds = _daysHien;
    if (ds.isEmpty) return null;
    final d = ds.reduce((a, b) => b.revenue > a.revenue ? b : a);
    if (d.revenue <= 0) return null;
    return (
      nhan: _theoThang ? 'tháng ${d.date.month}/${d.date.year}' : DateFormat('EEEE dd/MM', 'vi').format(d.date).toLowerCase(),
      tien: d.revenue,
    );
  }

  Widget _buildNhanXet() {
    final cau = nhanXetDoanhThu(
      tenKy: _tenKy,
      doanhThu: _stats.todayRevenue,
      soDon: _stats.todayOrders,
      doanhThuTruoc: _statsTruoc?.todayRevenue,
      nhanSo: _nhanSo,
      dinh: _dinh(),
      monChay: _top.isEmpty ? null : (ten: _top.first.productName, sl: _top.first.totalQty),
      tienMat: _stats.cashRevenue,
      chuyenKhoan: _stats.transferRevenue,
      the: _stats.cardRevenue,
      nguon: _nguon,
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5), borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFFE0B2))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.lightbulb_rounded, size: 18, color: _kOrange),
          SizedBox(width: 6),
          Text('Nhìn nhanh', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _kNavy)),
        ]),
        const SizedBox(height: 8),
        for (final c in cau)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('•  ', style: TextStyle(fontSize: 14, color: _kOrange, fontWeight: FontWeight.w900)),
              Expanded(child: Text(c, style: const TextStyle(fontSize: 14, height: 1.35, color: _kInk))),
            ]),
          ),
      ]),
    );
  }

  /// Món bán chạy, nguồn đơn, tiền bị trừ của kỳ (05/12: gom vào tab Doanh thu, không thêm tab).
  Widget _buildThem() {
    if (_dangTaiThem) return const _LoadingCard();
    final money = NumberFormat('#,###', 'vi_VN');
    String vnd(double v) => '${money.format(v.round())} đ';
    BoxDecoration hop() => BoxDecoration(
      color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: _kBorder),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 10, offset: const Offset(0, 4))]);
    Widget trong(String s) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Center(child: Text(s, style: const TextStyle(fontSize: 13, color: _kMuted))));
    Widget thanh(double ti, Color mau) => ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: LinearProgressIndicator(value: ti.clamp(0.0, 1.0), minHeight: 6,
        backgroundColor: const Color(0xFFFAF7F2), valueColor: AlwaysStoppedAnimation<Color>(mau)));

    final maxMon = _top.isEmpty ? 1.0 : _top.first.totalRevenue.clamp(1.0, double.infinity);
    final mon = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _SectionHeader(icon: Icons.local_fire_department_rounded, color: _kNavy, title: 'Món bán chạy'),
      const SizedBox(height: 12),
      Container(
        width: double.infinity, padding: const EdgeInsets.all(16), decoration: hop(),
        child: _top.isEmpty ? trong('Chưa có món bán ra') : Column(children: [
          for (final (i, m) in _top.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(children: [
              Text('${i + 1}. ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kOrange)),
              Expanded(child: Text(m.productName, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk))),
              Text('${m.totalQty == m.totalQty.roundToDouble() ? m.totalQty.toStringAsFixed(0) : m.totalQty} phần',
                style: const TextStyle(fontSize: 12, color: _kMuted)),
              const SizedBox(width: 10),
              Text(vnd(m.totalRevenue), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kNavy)),
            ]),
            const SizedBox(height: 6),
            thanh(m.totalRevenue / maxMon, _kOrange),
          ],
        ]),
      ),
    ]);

    final tong = _nguon.tong;
    final nguon = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _SectionHeader(icon: Icons.call_split_rounded, color: _kNavy, title: 'Theo nguồn đơn'),
      const SizedBox(height: 12),
      Container(
        width: double.infinity, padding: const EdgeInsets.all(16), decoration: hop(),
        child: _nguon.nguon.isEmpty ? trong('Chưa có đơn') : Column(children: [
          for (final (i, n) in _nguon.nguon.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text(n.nguon, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk))),
              Text('${n.don} đơn', style: const TextStyle(fontSize: 12, color: _kMuted)),
              const SizedBox(width: 10),
              Text(vnd(n.tien), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kNavy)),
            ]),
            const SizedBox(height: 6),
            thanh(tong > 0 ? n.tien / tong : 0, const Color(0xFF00897B)),
            const SizedBox(height: 2),
            Align(alignment: Alignment.centerRight,
              child: Text(tong > 0 ? fmtPct(n.tien / tong * 100) : '', style: const TextStyle(fontSize: 11, color: _kMuted))),
          ],
        ]),
      ),
    ]);

    final tru = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _SectionHeader(icon: Icons.money_off_rounded, color: _kNavy, title: 'Tiền bị trừ'),
      const SizedBox(height: 12),
      Container(
        width: double.infinity, padding: const EdgeInsets.all(16), decoration: hop(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Expanded(child: Text('Giảm giá, voucher', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk))),
            Text('${_nguon.donGiam} đơn', style: const TextStyle(fontSize: 12, color: _kMuted)),
            const SizedBox(width: 10),
            Text(vnd(_nguon.giamGia), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kRed)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(child: Text('Huỷ món, huỷ bàn', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk))),
            Text('${_huy.luot} lượt', style: const TextStyle(fontSize: 12, color: _kMuted)),
            const SizedBox(width: 10),
            Text(vnd(_huy.tien), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kRed)),
          ]),
          const Divider(height: 24),
          Row(children: [
            const Expanded(child: Text('Tổng', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _kNavy))),
            Text(vnd(_nguon.giamGia + _huy.tien), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: _kRed)),
          ]),
          const SizedBox(height: 6),
          const Text('Doanh thu ở trên đã trừ giảm giá; món, bàn bị huỷ không tính vào doanh thu.',
            style: TextStyle(fontSize: 11, color: _kMuted, height: 1.3)),
        ]),
      ),
    ]);

    final rong = MediaQuery.sizeOf(context).width >= 750;
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: rong
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: mon), const SizedBox(width: 16),
              Expanded(child: nguon), const SizedBox(width: 16),
              Expanded(child: tru),
            ])
          : Column(children: [mon, const SizedBox(height: 24), nguon, const SizedBox(height: 24), tru]),
    );
  }

  Widget _buildDailySalesTable() {
    if (_theoGio || _days.isEmpty) {
      return const SizedBox.shrink();
    }

    final moneyFormatter = NumberFormat('#,###', 'vi_VN');
    String formatVnd(double v) => v > 0 ? '${moneyFormatter.format(v)} đ' : '0đ';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        _SectionHeader(icon: Icons.table_chart_rounded, color: _kNavy, title: 'Tổng hợp bán hàng theo ${_theoThang ? 'tháng' : 'ngày'}'),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFFFAF7F2)),
                dataRowMinHeight: 48,
                dataRowMaxHeight: 48,
                columnSpacing: 24,
                horizontalMargin: 16,
                columns: [
                  DataColumn(label: Text(_theoThang ? 'Tháng' : 'Ngày', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy))),
                  DataColumn(label: Text('Số đơn', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy)), numeric: true),
                  DataColumn(label: Text('Doanh thu', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy)), numeric: true),
                  DataColumn(label: Text('Tiền mặt', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy)), numeric: true),
                  DataColumn(label: Text('Chuyển khoản', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy)), numeric: true),
                  DataColumn(label: Text('Khuyến mại', style: TextStyle(fontWeight: FontWeight.w800, color: _kNavy)), numeric: true),
                ],
                rows: _daysHien.map((d) {
                  final dateStr = DateFormat(_theoThang ? 'MM/yyyy' : 'dd/MM/yyyy').format(d.date);
                  return DataRow(
                    cells: [
                      DataCell(Text(dateStr, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))),
                      DataCell(Text('${d.orders}', style: const TextStyle(fontSize: 13))),
                      DataCell(Text(formatVnd(d.revenue), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: _kNavy))),
                      DataCell(Text(formatVnd(d.cashRevenue), style: const TextStyle(fontSize: 13))),
                      DataCell(Text(formatVnd(d.transferRevenue), style: const TextStyle(fontSize: 13))),
                      DataCell(Text(formatVnd(d.discount), style: const TextStyle(fontSize: 13, color: Colors.red))),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() => _selectedDay = picked); _load(); }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: _weekStart,
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() => _weekStart = _mondayOf(picked)); _load(); }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() { _navYear = picked.year; _navMonth = picked.month; }); _load(); }
  }

  Widget _buildTotalBanner() => Container(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      borderRadius: BorderRadius.circular(18),
      boxShadow: [BoxShadow(color: _kGreen.withValues(alpha: 0.3), blurRadius: 12, offset: const Offset(0, 4))]),
    child: Row(children: [
      Container(padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
        child: const Icon(Icons.payments_rounded, color: Colors.white, size: 20)),
      const SizedBox(width: 14),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Tổng doanh thu $_tenKy',
          style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
        Text(_fmtShort(_stats.todayRevenue),
          style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -1)),
      ]),
      const Spacer(),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('${_stats.todayOrders} đơn', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
        Text('TB ${_fmtShort(_stats.avgOrderValue)}/đơn', style: const TextStyle(color: Colors.white70, fontSize: 11)),
        if (_statsTruoc != null && doiPhanTram(_stats.todayRevenue, _statsTruoc!.todayRevenue) != null)
          Text(doiPhanTram(_stats.todayRevenue, _statsTruoc!.todayRevenue)!,
            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
      ]),
    ]),
  );

  // ── Smart Anchor: chỉ hiện nhãn X khi đủ khoảng cách ────────────────────
  bool _shouldShowLabel(int index, int total) {
    if (total <= 7) return true;                    // Tuần: hiện tất cả
    if (index == 0 || index == total - 1) return true; // Luôn hiện đầu + cuối
    if (index == _selectedBar) return true;         // Luôn hiện cột đang chọn
    final step = (total / 4).ceil();                // Chia đều ~5 nhãn
    // Nhãn đều quá sát nhãn cuối (22h ngay cạnh 23h) thì bỏ, không hai nhãn dính nhau.
    return index % step == 0 && total - 1 - index > step ~/ 2;
  }

  // ── Tính 5 mốc tiền đẹp cho trục Y ────────────────────────────────────────
  List<double> _computeMilestones(double maxV) {
    if (maxV <= 0) return [200000, 400000, 600000, 800000, 1000000];
    final rawStep = maxV / 5;
    final mag     = pow(10, (log(rawStep) / ln10).floor()).toDouble();
    final norm    = rawStep / mag;
    final nice    = norm < 1.5 ? 1.0 : norm < 3 ? 2.0 : norm < 7 ? 5.0 : 10.0;
    final step    = nice * mag;
    return List.generate(5, (i) => step * (i + 1));
  }

  Widget _buildChart() {
    // Chuẩn bị data bars kèm số đơn
    // label: hiện ở ô bấm vào cột; axis: nhãn trục X (tháng chỉ ghi số ngày — đầu biểu đồ đã ghi tháng).
    final List<({String label, String axis, double value, int orders})> bars;
    if (_theoGio) {
      final isToday = DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
          == DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
      final maxH = isToday ? DateTime.now().hour : 23;
      bars = _hours
          .where((h) => h.hour <= maxH)
          .where((h) => !(h.hour < 7 && h.revenue == 0)) // Ẩn 0h-6h sáng khi không có doanh thu
          .map((h) => (label: '${h.hour}h', axis: '${h.hour}h', value: h.revenue, orders: h.orders))
          .toList();
    } else if (_kyKhac == null && _period == ReportPeriod.week) {
      bars = _days.map((d) {
        final l = DateFormat('E', 'vi').format(d.date);
        return (label: l, axis: l, value: d.revenue, orders: d.orders);
      }).toList();
    } else if (_theoThang) {
      bars = _daysHien.map((d) => (
        label: 'Tháng ${d.date.month}/${d.date.year}', axis: 'T${d.date.month}',
        value: d.revenue, orders: d.orders)).toList();
    } else {
      bars = _days.map((d) => (
        label: DateFormat('dd/M').format(d.date), axis: '${d.date.day}',
        value: d.revenue, orders: d.orders)).toList();
    }

    final hasData = bars.any((b) => b.value > 0);
    if (!hasData) return _buildEmptyChart(bars.length);

    final maxV       = bars.fold<double>(1, (m, b) => b.value > m ? b.value : m);
    final milestones = _computeMilestones(maxV);
    final chartMax   = milestones.last;
    final chartH     = MediaQuery.of(context).size.width >= 750 ? 230.0 : 180.0;
    const yAxisW     = 68.0;

    final screenW = MediaQuery.of(context).size.width;
    final chartAreaW = screenW > 700 ? (screenW - 280) : screenW;
    final cellW = (chartAreaW - yAxisW - 32) / bars.length;
    final barWidth = (cellW * 0.75).clamp(12.0, 60.0);

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 16, 12, 10),
      decoration: BoxDecoration(
        color: _kCard, borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.06), blurRadius: 12, offset: const Offset(0, 4))]),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          // ── Trục Y: 5 mốc tiền ──────────────────────────────────────────────
          SizedBox(
            width: yAxisW, height: chartH,
            child: Stack(
              children: milestones.asMap().entries.map((e) {
                final bottom = (e.value / chartMax * chartH).clamp(0.0, chartH - 10);
                return Positioned(
                  bottom: bottom - 6,
                  left: 0,
                  right: 6,
                  child: Text(
                    _fmtShort(e.value),
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 8.5, color: _kMuted, fontWeight: FontWeight.w600),
                  ),
                );
              }).toList(),
            ),
          ),
          // ── Bars ─────────────────────────────────────────────────────────────
          Expanded(
            child: SizedBox(
              height: chartH,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: bars.asMap().entries.map((e) {
                  final i        = e.key;
                  final bar      = e.value;
                  final sel      = _selectedBar == i;
                  final isLast   = i == bars.length - 1;
                  final barH     = (chartH * (bar.value / chartMax)).clamp(2.0, chartH);
                  final isEmpty  = bar.value == 0;
                  // Use parent scope responsive barWidth

                  return Expanded(
                    child: GestureDetector(
                      onTap: isEmpty ? null
                        : () => setState(() => _selectedBar = sel ? null : i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: Stack(
                          alignment: Alignment.bottomCenter,
                          clipBehavior: Clip.none,
                          children: [
                            // Touch area đầy đủ chiều cao
                            Container(height: chartH, color: Colors.transparent),
                            // Cột bar
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: AnimatedContainer(
                                duration: Duration(milliseconds: 300 + i * 15),
                                curve: Curves.easeOutCubic,
                                width: barWidth,
                                height: isEmpty ? 2 : barH,
                                decoration: BoxDecoration(
                                  gradient: isEmpty ? null : LinearGradient(
                                    colors: sel
                                      ? [_kOrange.withValues(alpha: 0.5), _kOrange]
                                      : isLast
                                        ? [_kNavy.withValues(alpha: 0.35), _kNavy.withValues(alpha: 0.85)]
                                        : [_kNavy.withValues(alpha: 0.2), _kNavy.withValues(alpha: 0.65)],
                                    begin: Alignment.bottomCenter, end: Alignment.topCenter),
                                  color: isEmpty ? _kBorder.withValues(alpha: 0.4) : null,
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(5)))),
                            ),
                            // Tooltip khi tap
                            if (sel && !isEmpty)
                              Positioned(
                                bottom: barH + 6,
                                child: _BarTooltip(
                                  label: bar.label,
                                  revenue: bar.value,
                                  orders: bar.orders)),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        // ── Trục X: Smart Anchor labels ────────────────────────────────────────
        // Cột hẹp (tháng ~30 cột ≈ 8dp trên màn 360dp): nhãn tràn ra hai bên cột thay vì bị cắt còn "0".
        SizedBox(height: 14, child: Row(children: [
          const SizedBox(width: yAxisW),
          ...bars.asMap().entries.map((e) {
            final i      = e.key;
            final total  = bars.length;
            final isSel  = _selectedBar == i;
            final isLast = i == total - 1;
            final show   = _shouldShowLabel(i, total);
            return Expanded(child: OverflowBox(maxWidth: 44, child: Text(
              show ? e.value.axis : '',
              textAlign: TextAlign.center, maxLines: 1, softWrap: false,
              style: TextStyle(
                fontSize: 9,
                fontWeight: (isLast || isSel) ? FontWeight.w800 : FontWeight.w500,
                color: !show
                  ? Colors.transparent          // ẩn nhưng giữ layout
                  : isSel ? _kOrange
                  : isLast ? _kNavy
                  : _kMuted))));
          }),
        ])),
      ]),
    );
  }

  Widget _buildEmptyChart(int barCount) => Container(
    height: 140, alignment: Alignment.center,
    decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(20),
      boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.06), blurRadius: 12, offset: const Offset(0, 4))]),
    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.bar_chart_rounded, size: 40, color: _kMuted.withValues(alpha: 0.35)),
      const SizedBox(height: 8),
      Text(_theoGio ? 'Chưa có giao dịch $_tenKy' : 'Chưa có doanh thu kỳ này',
        style: TextStyle(fontSize: 13, color: _kMuted.withValues(alpha: 0.7), fontWeight: FontWeight.w500)),
    ]),
  );

  Widget _buildSummary() {
    final t = _statsTruoc;
    // 'Khách' từng ghi 0 dù có hàng chục đơn: số này chỉ đếm khách gắn tích điểm (05/12).
    final items = [
      (label: 'Doanh thu', icon: Icons.payments_rounded, value: _fmtShort(_stats.todayRevenue), color: _kGreen,
        doi: t == null ? null : doiPhanTram(_stats.todayRevenue, t.todayRevenue)),
      (label: 'Số đơn',    icon: Icons.receipt_long_rounded, value: '${_stats.todayOrders} đơn',          color: _kNavy,
        doi: t == null ? null : doiPhanTram(_stats.todayOrders.toDouble(), t.todayOrders.toDouble())),
      (label: 'TB/đơn',    icon: Icons.trending_up_rounded, value: _fmtShort(_stats.avgOrderValue),       color: _kOrange,
        doi: t == null ? null : doiPhanTram(_stats.avgOrderValue, t.avgOrderValue)),
      (label: 'Khách tích điểm', icon: Icons.people_rounded, value: '${_stats.todayCustomers}',          color: const Color(0xFF7B1FA2),
        doi: null),
    ];

    final moneyFormatter = NumberFormat('#,###', 'vi_VN');
    String formatVnd(double v) => '${moneyFormatter.format(v)} đ';

    Widget buildProgressRow({
      required String label,
      required double amount,
      required Color color,
      String? leadingIcon,
    }) {
      final pct = _stats.todayRevenue > 0 ? (amount / _stats.todayRevenue) * 100 : 0.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leadingIcon != null) ...[
                Text(leadingIcon, style: const TextStyle(fontSize: 14)),
                const SizedBox(width: 6),
              ],
              Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk)),
              const Spacer(),
              Text(formatVnd(amount), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _kNavy)),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pct / 100,
              backgroundColor: const Color(0xFFFAF7F2),
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text('${fmtPct(pct)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _kMuted)),
            ],
          ),
        ],
      );
    }

    final isWide = MediaQuery.of(context).size.width >= 750;

    final paymentMethodsWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader(icon: Icons.account_balance_wallet_rounded, color: _kNavy, title: 'Theo phương thức thanh toán'),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              buildProgressRow(label: 'Tiền mặt', amount: _stats.cashRevenue, color: const Color(0xFF2E7D32), leadingIcon: '💵'),
              const SizedBox(height: 14),
              buildProgressRow(label: 'Chuyển khoản', amount: _stats.transferRevenue, color: const Color(0xFF1976D2), leadingIcon: '🏦'),
              const SizedBox(height: 14),
              buildProgressRow(label: 'Thẻ ngân hàng', amount: _stats.cardRevenue, color: const Color(0xFF8E24AA), leadingIcon: '💳'),
            ],
          ),
        ),
      ],
    );

    final cashiersWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader(icon: Icons.badge_rounded, color: _kNavy, title: 'Doanh thu theo thu ngân'),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: _stats.cashierRevenue.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('Chưa có thông tin ca thu của nhân viên',
                        style: TextStyle(fontSize: 13, color: _kMuted)),
                  ),
                )
              : Column(
                  children: _stats.cashierRevenue.entries.map((e) {
                    final isLast = e.key == _stats.cashierRevenue.keys.last;
                    final detail = _stats.cashierDetails[e.key];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        buildProgressRow(label: e.key, amount: e.value, color: const Color(0xFFEF6C00), leadingIcon: '👤'),
                        if (detail != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            margin: const EdgeInsets.only(left: 22),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFAF9F6),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFEEEBE6)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Tiền mặt', style: TextStyle(fontSize: 10, color: _kMuted, fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text(formatVnd(detail.cash), style: const TextStyle(fontSize: 12, color: _kInk, fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                ),
                                Container(width: 1, height: 20, color: const Color(0xFFEEEBE6)),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Chuyển khoản', style: TextStyle(fontSize: 10, color: _kMuted, fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 2),
                                      Text(formatVnd(detail.transfer), style: const TextStyle(fontSize: 12, color: _kInk, fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                ),
                                if (detail.card > 0) ...[
                                  const SizedBox(width: 12),
                                  Container(width: 1, height: 20, color: const Color(0xFFEEEBE6)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('Thẻ', style: TextStyle(fontSize: 10, color: _kMuted, fontWeight: FontWeight.w600)),
                                        const SizedBox(height: 2),
                                        Text(formatVnd(detail.card), style: const TextStyle(fontSize: 12, color: _kInk, fontWeight: FontWeight.w800)),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (!isLast) const SizedBox(height: 14),
                      ],
                    );
                  }).toList(),
                ),
        ),
      ],
    );

    final waitersWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionHeader(icon: Icons.restaurant_menu_rounded, color: _kNavy, title: 'Số bàn phục vụ theo nhân viên'),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: _stats.waiterOrders.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text('Chưa có thông tin bàn phục vụ của nhân viên',
                        style: TextStyle(fontSize: 13, color: _kMuted)),
                  ),
                )
              : Column(
                  children: _stats.waiterOrders.entries.map((e) {
                    final isLast = e.key == _stats.waiterOrders.keys.last;
                    final pct = _stats.todayOrders > 0 ? (e.value / _stats.todayOrders) * 100 : 0.0;
                    return Column(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Text('👤 ', style: TextStyle(fontSize: 14)),
                                Text(e.key, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _kInk)),
                                const Spacer(),
                                Text('${e.value} bàn', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _kNavy)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: pct / 100,
                                backgroundColor: const Color(0xFFFAF7F2),
                                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF8E24AA)),
                                minHeight: 6,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text('${fmtPct(pct)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: _kMuted)),
                              ],
                            ),
                          ],
                        ),
                        if (!isLast) const SizedBox(height: 14),
                      ],
                    );
                  }).toList(),
                ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GridView.count(
          crossAxisCount: isWide ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          // Có dòng tăng / giảm so kỳ trước thì thẻ cao thêm một dòng chữ (05/12)
          childAspectRatio: isWide ? (t != null ? 2.5 : 3.0) : (t != null ? 1.85 : 2.2),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          children: items.map((it) => _SummaryCard(
            label: it.label, icon: it.icon, value: it.value, color: it.color, doi: it.doi)).toList(),
        ),
        const SizedBox(height: 24),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: paymentMethodsWidget),
              const SizedBox(width: 16),
              Expanded(child: cashiersWidget),
              const SizedBox(width: 16),
              Expanded(child: waitersWidget),
            ],
          )
        else ...[
          paymentMethodsWidget,
          const SizedBox(height: 24),
          cashiersWidget,
          const SizedBox(height: 24),
          waitersWidget,
        ],
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// TAB 2 — SẢN PHẨM
// ═══════════════════════════════════════════════════════════════════════════════
class _ProductTab extends ConsumerStatefulWidget {
  const _ProductTab();
  @override
  ConsumerState<_ProductTab> createState() => _ProductTabState();
}
class _ProductTabState extends ConsumerState<_ProductTab> {
  ReportPeriod   _period   = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear  = DateTime.now().year;
  int _navMonth = DateTime.now().month;
  String?        _category;
  List<TopProduct> _products   = [];
  List<String>     _categories = [];
  bool _loading = true;
  int _loadRequestId = 0;

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load({bool refreshCategories = true}) async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() => _loading = true);
    try {
      final repo = ref.read(dashboardRepositoryProvider);
      final (from, to) = _period.rangeFor(weekStart: _weekStart, navYear: _navYear, navMonth: _navMonth, selectedDay: _selectedDay);

      if (refreshCategories || _categories.isEmpty) {
        final results = await Future.wait([
          repo.getTopProductsForRangeCompat(from, to, category: _category, limit: 20),
          repo.getProductCategoriesSold(from, to),
        ]);
        if (mounted && requestId == _loadRequestId) {
          final newCats = results[1] as List<String>;
          final validCategory =
              (_category != null && newCats.contains(_category))
                  ? _category
                  : null;
          var products = results[0] as List<TopProduct>;
          if (_category != null && validCategory == null && newCats.isNotEmpty) {
            products = await repo.getTopProductsForRangeCompat(
              from,
              to,
              category: null,
              limit: 20,
            );
            if (!mounted || requestId != _loadRequestId) return;
          }
          setState(() {
            _products = products;
            _categories = newCats;
            _category = validCategory;
            _loading = false;
          });
        }
      } else {
        final products = await repo.getTopProductsForRangeCompat(from, to, category: _category, limit: 20);
        if (mounted && requestId == _loadRequestId) {
          setState(() {
            _products = products;
            _loading = false;
          });
        }
      }
    } catch (e) {
      debugPrint('[ReportScreen] _ProductTab _load error: $e');
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() => _selectedDay = picked); _load(); }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: _weekStart,
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() => _weekStart = _mondayOf(picked)); _load(); }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() { _navYear = picked.year; _navMonth = picked.month; }); _load(); }
  }

  @override
  Widget build(BuildContext context) {
    // Thanh màu đo theo doanh thu — khớp thứ hạng và số tiền bên phải (trước đây theo số phần nên
    // món #2 725.000 đ có thanh ngắn hơn món #4 317.000 đ).
    final maxRev = _products.fold<double>(1, (m, p) => p.totalRevenue > m ? p.totalRevenue : m);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 80), children: [
      _PeriodPills(current: _period, onChanged: (p) { setState(() { _period = p; _category = null; }); _load(); }),
      // ── Nav ngày / tuần / tháng
      if (_period == ReportPeriod.today) ...[
        const SizedBox(height: 8),
        _ReportNavBar.day(
          date: _selectedDay,
          canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
              .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
          onPrev: () { setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1))); _load(); },
          onNext: () { setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1))); _load(); },
          onPick: () => _pickDay(context),
        ),
      ],
      if (_period == ReportPeriod.week) ...[
        const SizedBox(height: 8),
        _ReportNavBar.week(
          weekStart: _weekStart,
          canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
            DateTime.now().add(const Duration(days: 1))),
          onPrev: () { setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7))); _load(); },
          onNext: () { setState(() => _weekStart = _weekStart.add(const Duration(days: 7))); _load(); },
          onPick: () => _pickWeek(context),
        ),
      ],
      if (_period == ReportPeriod.month) ...[
        const SizedBox(height: 8),
        _ReportNavBar.month(
          year: _navYear, month: _navMonth,
          canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
          onPrev: () { setState(() { if (_navMonth == 1) { _navYear--; _navMonth = 12; } else { _navMonth--; } }); _load(); },
          onNext: () { setState(() { if (_navMonth == 12) { _navYear++; _navMonth = 1; } else { _navMonth++; } }); _load(); },
          onPick: () => _pickMonth(context),
        ),
      ],
      if (_categories.isNotEmpty) ...[
        const SizedBox(height: 12),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          _CatPill(label: 'Tất cả', active: _category == null,
            onTap: () { setState(() => _category = null); _load(refreshCategories: false); }),
          ..._categories.map((c) => _CatPill(label: c, active: _category == c,
            onTap: () { setState(() => _category = c); _load(refreshCategories: false); })),
        ])),
      ],
      const SizedBox(height: 20),
      _SectionHeader(icon: Icons.trending_up_rounded, color: _kNavy, title: 'Top sản phẩm bán chạy'),
      const SizedBox(height: 12),
      if (_loading) const _LoadingCard()
      else if (_products.isEmpty)
        _EmptyState(icon: Icons.inventory_2_rounded, message: 'Chưa có đơn hàng nào kỳ này')
      else ..._products.asMap().entries.map((e) {
        final p = e.value; final rank = e.key + 1;
        final barRatio = (p.totalRevenue / maxRev).clamp(0.0, 1.0);

        // Màu theo rank
        final rankGradients = [
          [const Color(0xFFF9A825), const Color(0xFFFFC107)], // 🥇 vàng
          [const Color(0xFF78909C), const Color(0xFF90A4AE)], // 🥈 bạc
          [const Color(0xFFBF6F44), const Color(0xFFCD7F32)], // 🥉 đồng
        ];
        final barColors = [_kGold, _kNavy.withValues(alpha: 0.6), _kOrange, _kMuted.withValues(alpha: 0.3)];
        final isTop3 = rank <= 3;
        final grad = isTop3 ? rankGradients[rank - 1] : null;
        final barColor = rank <= 4 ? barColors[rank - 1] : _kMuted.withValues(alpha: 0.25);
        final avgPrice = p.totalQty > 0 ? p.totalRevenue / p.totalQty : 0.0;

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: _kCard,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: rank == 1 ? _kGold.withValues(alpha: 0.5) : _kBorder,
              width: rank == 1 ? 1.5 : 1),
            boxShadow: [BoxShadow(
              color: rank == 1 ? _kGold.withValues(alpha: 0.14) : _kNavy.withValues(alpha: 0.05),
              blurRadius: rank == 1 ? 14 : 8, offset: const Offset(0, 3))]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                // Rank badge
                Container(width: 40, height: 40,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: grad != null
                      ? LinearGradient(colors: grad, begin: Alignment.topLeft, end: Alignment.bottomRight)
                      : null,
                    color: grad == null ? _kBg : null,
                  ),
                  child: Center(child: isTop3
                    ? Builder(builder: (_) {
                        final List<Color> g = [
                          [const Color(0xFFFFB300), const Color(0xFFFF8F00)],
                          [const Color(0xFF78909C), const Color(0xFF546E7A)],
                          [const Color(0xFFBF6B3D), const Color(0xFF8D4B2A)],
                        ][rank - 1];
                        return Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: g,
                                begin: Alignment.topLeft, end: Alignment.bottomRight),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [BoxShadow(color: g.last.withValues(alpha: 0.35),
                                blurRadius: 6, offset: const Offset(0, 3))],
                          ),
                          alignment: Alignment.center,
                          child: Text('$rank',
                            style: const TextStyle(color: Colors.white, fontSize: 15,
                                fontWeight: FontWeight.w900)),
                        );
                      })
                    : Text('$rank', style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w900, color: _kMuted)))),
                const SizedBox(width: 12),
                // Name + qty
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.productName,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _kInk),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 3),
                  Row(children: [
                    Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: _kNavy.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(6)),
                      child: Text('${p.totalQty.toStringAsFixed(0)} phần',
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _kNavy))),
                    const SizedBox(width: 6),
                    Text('TB ${_fmtShort(avgPrice)}/phần',
                      style: TextStyle(fontSize: 10, color: _kMuted.withValues(alpha: 0.8))),
                  ]),
                ])),
                // Revenue
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_fmtShort(p.totalRevenue),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                      color: rank == 1 ? const Color(0xFFE65100) : _kInk)),
                  Text('doanh thu', style: TextStyle(fontSize: 9, color: _kMuted.withValues(alpha: 0.7))),
                ]),
              ]),
            ),
            // Progress bar
            Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: ClipRRect(borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: barRatio, minHeight: 6,
                  backgroundColor: _kBg,
                  valueColor: AlwaysStoppedAnimation(barColor)))),
          ]),
        ).animate(delay: (e.key * 40).ms).fadeIn(duration: 220.ms).slideY(begin: 0.04, end: 0, duration: 220.ms, curve: Curves.easeOut);
      }),
    ]);
  }
}

class _CatPill extends StatelessWidget {
  final String label; final bool active; final VoidCallback onTap;
  const _CatPill({required this.label, required this.active, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(onTap: onTap,
    child: AnimatedContainer(duration: const Duration(milliseconds: 200), curve: Curves.easeOut,
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: active ? _kOrange : _kCard, borderRadius: BorderRadius.circular(20),
        border: Border.all(color: active ? _kOrange : _kBorder, width: active ? 1.5 : 1),
        boxShadow: active ? [BoxShadow(color: _kOrange.withValues(alpha: 0.25), blurRadius: 8)] : null),
      child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
        color: active ? Colors.white : _kInk))));
}

// ═══════════════════════════════════════════════════════════════════════════════
// TAB 3 — TÀI CHÍNH
// ═══════════════════════════════════════════════════════════════════════════════
class _FinanceTab extends ConsumerStatefulWidget {
  const _FinanceTab();
  @override
  ConsumerState<_FinanceTab> createState() => _FinanceTabState();
}

class _FinanceTabState extends ConsumerState<_FinanceTab> {
  ReportPeriod _period = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPeriod());
  }

  void _syncPeriod() {
    if (!mounted) return;
    final (from, to) = _period.rangeFor(
      weekStart: _weekStart,
      navYear: _navYear,
      navMonth: _navMonth,
      selectedDay: _selectedDay,
    );
    final startUtc = DateTime.fromMillisecondsSinceEpoch(from).toUtc();
    final endUtc = DateTime.fromMillisecondsSinceEpoch(to).toUtc();

    final String label;
    if (_period == ReportPeriod.today) {
      final now = DateTime.now();
      final isToday = now.year == _selectedDay.year &&
          now.month == _selectedDay.month &&
          now.day == _selectedDay.day;
      label = isToday ? 'Hôm nay' : DateFormat('dd/MM/yyyy').format(_selectedDay);
    } else if (_period == ReportPeriod.week) {
      final endDay = DateTime.fromMillisecondsSinceEpoch(to).subtract(const Duration(days: 1));
      label = 'Tuần ${DateFormat('dd/MM').format(_weekStart)} - ${DateFormat('dd/MM').format(endDay)}';
    } else {
      label = 'Tháng $_navMonth/$_navYear';
    }

    ref.read(periodProvider.notifier).setDateRange(DateRange(
      from: startUtc,
      to: endUtc,
      label: label,
    ));
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDay = picked);
      _syncPeriod();
    }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
      _syncPeriod();
    }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
      _syncPeriod();
    }
  }

  @override
  Widget build(BuildContext context) {
    final statsA = ref.watch(financeStatsProvider);

    final moneyFormatter = NumberFormat('#,###', 'vi_VN');
    String formatVnd(double v) => '${moneyFormatter.format(v)} đ';
    // Mọi phần trăm một kiểu "56,2%" như thẻ Doanh thu (trước lẫn "0.0%" với "7,6%"); lỗ có dấu "-";
    // chưa có thu thì "—" (không ghi "100%" cạnh 0 đ).
    String pctOfIncome(double part, double income) =>
        income > 0 ? '${part < 0 ? '-' : ''}${fmtPct(part / income * 100)}' : '—';

    TableRow buildTableRow({
      required String name,
      required String value,
      required String pct,
      bool isBold = false,
      bool indent = false,
      Color? color,
    }) {
      final style = TextStyle(
        fontSize: 13,
        fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
        color: isBold ? _kInk : _kInk.withValues(alpha: 0.8),
      );
      return TableRow(
        decoration: color != null ? BoxDecoration(color: color) : null,
        children: [
          Padding(
            padding: EdgeInsets.only(left: indent ? 28.0 : 16.0, right: 16.0, top: 12.0, bottom: 12.0),
            child: Text(name, style: style),
          ),
          // Màn 360dp: số tiền / phần trăm từng gãy dòng ("3.481.000 / đ", "100 / %") → một dòng, thu nhỏ khi chật.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
              child: Text(value, maxLines: 1, style: style.copyWith(color: isBold ? _kNavy : null))),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
              child: Text(pct, maxLines: 1, style: style)),
          ),
        ],
      );
    }

    List<TableRow> buildExpenseSubRows(Map<String, double> categories, double totalIncome) {
      if (categories.isEmpty) {
        return [
          buildTableRow(
            name: '  1. Chi phí khác',
            value: formatVnd(0),
            pct: pctOfIncome(0, totalIncome),
            indent: true,
          )
        ];
      }
      int index = 1;
      return categories.entries.map((e) {
        final name = '  $index. ${e.key}';
        index++;
        return buildTableRow(
          name: name,
          value: formatVnd(e.value),
          pct: pctOfIncome(e.value, totalIncome),
          indent: true,
        );
      }).toList();
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 80), children: [
      _PeriodPills(
        current: _period,
        onChanged: (p) {
          setState(() => _period = p);
          _syncPeriod();
        },
      ),
        if (_period == ReportPeriod.today) ...[
          const SizedBox(height: 8),
          _ReportNavBar.day(
            date: _selectedDay,
            canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
                .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
            onPrev: () {
              setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1)));
              _syncPeriod();
            },
            onNext: () {
              setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1)));
              _syncPeriod();
            },
            onPick: () => _pickDay(context),
          ),
        ],
        if (_period == ReportPeriod.week) ...[
          const SizedBox(height: 8),
          _ReportNavBar.week(
            weekStart: _weekStart,
            canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
              DateTime.now().add(const Duration(days: 1)),
            ),
            onPrev: () {
              setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
              _syncPeriod();
            },
            onNext: () {
              setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
              _syncPeriod();
            },
            onPick: () => _pickWeek(context),
          ),
        ],
        if (_period == ReportPeriod.month) ...[
          const SizedBox(height: 8),
          _ReportNavBar.month(
            year: _navYear,
            month: _navMonth,
            canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
            onPrev: () {
              setState(() {
                if (_navMonth == 1) {
                  _navYear--;
                  _navMonth = 12;
                } else {
                  _navMonth--;
                }
              });
              _syncPeriod();
            },
            onNext: () {
              setState(() {
                if (_navMonth == 12) {
                  _navYear++;
                  _navMonth = 1;
                } else {
                  _navMonth++;
                }
              });
              _syncPeriod();
            },
            onPick: () => _pickMonth(context),
          ),
        ],
      const SizedBox(height: 20),
      statsA.when(
        loading: () => const Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: CircularProgressIndicator(color: _kNavy)),
        ),
        error: (e, _) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(child: Text('Lỗi: $e', style: const TextStyle(color: _kRed))),
        ),
        data: (stats) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Profit hero card
            Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: stats.profit >= 0
                ? [const Color(0xFF1B5E20), const Color(0xFF388E3C)]
                : [const Color(0xFFB71C1C), const Color(0xFFD32F2F)],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(22),
            boxShadow: [BoxShadow(
              color: (stats.profit >= 0 ? _kGreen : _kRed).withValues(alpha: 0.3),
              blurRadius: 16, offset: const Offset(0, 6))]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(8)),
                child: Icon(stats.profit >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                  color: Colors.white, size: 18)),
              const SizedBox(width: 8),
              Text(stats.profit >= 0 ? 'LỢI NHUẬN' : 'ĐANG LỖ',
                style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
            ]),
            const SizedBox(height: 12),
            Text('${stats.profit >= 0 ? '+ ' : '- '}${_fmtShort(stats.profit.abs())}',
              style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w900, letterSpacing: -1.5)),
            const SizedBox(height: 4),
            Container(height: 1, color: Colors.white.withValues(alpha: 0.2), margin: const EdgeInsets.symmetric(vertical: 8)),
            Row(children: [
              _FinStat(label: 'Thu nhập', value: _fmtShort(stats.income)),
              Container(width: 1, height: 30, color: Colors.white.withValues(alpha: 0.3), margin: const EdgeInsets.symmetric(horizontal: 16)),
              _FinStat(label: 'Chi phí', value: _fmtShort(stats.expense)),
              Container(width: 1, height: 30, color: Colors.white.withValues(alpha: 0.3), margin: const EdgeInsets.symmetric(horizontal: 16)),
              _FinStat(label: 'Biên LN',
                value: pctOfIncome(stats.profit, stats.income)),
            ]),
          ])).animate().fadeIn(duration: 350.ms).slideY(begin: 0.08, end: 0, curve: Curves.easeOut),
        
        const SizedBox(height: 24),
        const _SectionHeader(icon: Icons.assignment_rounded, color: _kNavy, title: 'Kết quả kinh doanh'),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Table(
            columnWidths: const {
              0: FlexColumnWidth(4.5), // Khoản mục
              1: FlexColumnWidth(3.0), // Giá trị
              2: FlexColumnWidth(1.8), // Tỷ trọng
            },
            border: TableBorder.symmetric(
              inside: BorderSide(color: _kBorder.withValues(alpha: 0.5), width: 1),
            ),
            children: [
              // Header row
              const TableRow(
                decoration: BoxDecoration(
                  color: Color(0xFFFAF7F2),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Text('Khoản mục', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: _kNavy)),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    child: Text('Giá trị', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: _kNavy), textAlign: TextAlign.right),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                    child: Text('%', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: _kNavy), textAlign: TextAlign.right),
                  ),
                ],
              ),
              // I. Doanh thu từ bán hàng
              buildTableRow(
                name: 'I. Doanh thu từ bán hàng',
                value: formatVnd(stats.income),
                pct: pctOfIncome(stats.income, stats.income),
                isBold: true,
              ),
              buildTableRow(
                name: '  1. Tiền hàng',
                value: formatVnd(stats.income),
                pct: pctOfIncome(stats.income, stats.income),
                indent: true,
              ),
              buildTableRow(
                                      // App chưa tính thuế GTGT — không ghi 0đ để tránh hiểu là "đã tính, thuế bằng 0".
                                      name:
                                          '  2. Tiền thuế GTGT (app chưa tính)',
                                      value: '—',
                                      pct: '—',
                indent: true,
              ),
              // II. Chi phí
              buildTableRow(
                name: 'II. Chi phí',
                value: formatVnd(stats.expense),
                pct: pctOfIncome(stats.expense, stats.income),
                isBold: true,
                color: _kRed.withValues(alpha: 0.05),
              ),
              ...buildExpenseSubRows(stats.expenseByCategory, stats.income),
              // III. Lợi nhuận từ bán hàng
              buildTableRow(
                name: 'III. Lợi nhuận từ bán hàng (I - II)',
                value: formatVnd(stats.profit),
                pct: pctOfIncome(stats.profit, stats.income),
                isBold: true,
                color: _kGreen.withValues(alpha: 0.05),
              ),
            ],
          ),
        ),

        if (stats.incomeGrowth != 0) ...[
          const SizedBox(height: 24),
          Container(padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: stats.incomeGrowth > 0 ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: stats.incomeGrowth > 0 ? const Color(0xFF81C784) : const Color(0xFFEF9A9A))),
            child: Row(children: [
              Icon(stats.incomeGrowth > 0 ? Icons.arrow_circle_up_rounded : Icons.arrow_circle_down_rounded,
                color: stats.incomeGrowth > 0 ? _kGreen : _kRed, size: 28),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(stats.incomeGrowth > 0 ? 'Đang tăng trưởng tốt 🎉' : 'Đang sụt giảm',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                    color: stats.incomeGrowth > 0 ? _kGreen : _kRed)),
                Text(stats.incomeGrowth > 0
                  ? 'Thu nhập tăng ${fmtPct(stats.incomeGrowth)} so với kỳ trước'
                  : 'Thu nhập giảm ${fmtPct(stats.incomeGrowth.abs())} so với kỳ trước',
                  style: TextStyle(fontSize: 11, color: (stats.incomeGrowth > 0 ? _kGreen : _kRed).withValues(alpha: 0.8))),
              ])),
            ])),
          ],
        ],
      ),
    ),
  ]);
}
}

class _FinStat extends StatelessWidget {
  final String label, value;
  const _FinStat({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
    Text(label, style: const TextStyle(color: Colors.white60, fontSize: 10)),
  ]);
}

// ═══════════════════════════════════════════════════════════════════════════════
// SHARED WIDGETS
// ═══════════════════════════════════════════════════════════════════════════════
class _SectionHeader extends StatelessWidget {
  final IconData icon; final Color color; final String title;
  const _SectionHeader({required this.icon, required this.color, required this.title});
  @override
  Widget build(BuildContext context) => Row(children: [
    Container(width: 32, height: 32,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Icon(icon, size: 17, color: color)),
    const SizedBox(width: 10),
    Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: color, letterSpacing: -0.2)),
  ]);
}

class _SummaryCard extends StatelessWidget {
  final String label, value; final IconData icon; final Color color;
  /// "▲ 12%" / "▼ 5%" / "bằng" so với kỳ trước (05/12); null = không hiện.
  final String? doi;
  const _SummaryCard({required this.label, required this.icon, required this.value, required this.color, this.doi});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: _kCard, borderRadius: BorderRadius.circular(18),
      boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 3))]),
    child: Row(children: [
      Container(width: 42, height: 42,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(13)),
        child: Icon(icon, color: color, size: 22)),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        // Màn 360dp: "3.481.000 đ" từng rớt chữ "đ" xuống dòng → thu nhỏ cho vừa một dòng.
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(value, maxLines: 1, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color, letterSpacing: -0.3))),
        // "Khách tích điểm" dài hơn ô ở màn 360dp: thu nhỏ cho vừa một dòng, không cắt chữ
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
          child: Text(label, maxLines: 1,
            style: const TextStyle(fontSize: 11, color: _kMuted, fontWeight: FontWeight.w500))),
        if (doi != null)
          Text(doi!, maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
            color: doi!.startsWith('tăng') ? _kGreen : doi!.startsWith('giảm') ? _kRed : _kMuted)),
      ])),
    ]),
  );
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();
  @override
  Widget build(BuildContext context) => Container(height: 140, alignment: Alignment.center,
    decoration: BoxDecoration(color: _kCard, borderRadius: BorderRadius.circular(20),
      boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.05), blurRadius: 10)]),
    child: const CircularProgressIndicator(color: _kNavy, strokeWidth: 2.5));
}

class _EmptyState extends StatelessWidget {
  final IconData icon; final String message;
  const _EmptyState({required this.icon, required this.message});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(children: [
      Container(width: 72, height: 72,
        decoration: BoxDecoration(color: _kBg, borderRadius: BorderRadius.circular(20)),
        child: Icon(icon, size: 36, color: _kMuted.withValues(alpha: 0.4))),
      const SizedBox(height: 12),
      Text(message, style: TextStyle(color: _kMuted.withValues(alpha: 0.7), fontSize: 13, fontWeight: FontWeight.w500)),
    ]));
}

// ─── Tooltip khi tap vào cột bar ─────────────────────────────────────────────
class _BarTooltip extends StatelessWidget {
  final String label;
  final double revenue;
  final int    orders;
  const _BarTooltip({required this.label, required this.revenue, required this.orders});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: _kNavy,
      borderRadius: BorderRadius.circular(10),
      boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 3))]),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(label,
        style: const TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.w600)),
      Text(_fmtShort(revenue),
        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900)),
      Text('$orders đơn',
        style: const TextStyle(color: Colors.white60, fontSize: 9)),
    ]),
  );
}

/// Thanh ‹ ngày › của Báo cáo cho thẻ nằm ở file khác (Hóa đơn — einvoice_report_tab.dart), để mọi
/// thẻ lùi/tiến ngày giống nhau.
class ReportDayNavBar extends StatelessWidget {
  final DateTime date;
  final bool canGoNext;
  final VoidCallback onPrev, onNext, onPick;
  const ReportDayNavBar({super.key, required this.date, required this.canGoNext,
    required this.onPrev, required this.onNext, required this.onPick});
  @override
  Widget build(BuildContext context) => _ReportNavBar.day(
      date: date, canGoNext: canGoNext, onPrev: onPrev, onNext: onNext, onPick: onPick);
}

// ─── Report Nav Bar (← Tuần/Tháng →) ────────────────────────────────────────
class _ReportNavBar extends StatefulWidget {
  final String label;
  final bool canGoNext;
  final VoidCallback onPrev, onNext, onPick;
  const _ReportNavBar({required this.label, required this.canGoNext,
    required this.onPrev, required this.onNext, required this.onPick});

  factory _ReportNavBar.day({required DateTime date, required bool canGoNext,
    required VoidCallback onPrev, required VoidCallback onNext, required VoidCallback onPick}) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final selected = DateTime(date.year, date.month, date.day);
    final String label;
    if (selected == today) {
      label = 'Hôm nay';
    } else if (selected == today.subtract(const Duration(days: 1))) {
      label = 'Hôm qua';
    } else if (selected == today.subtract(const Duration(days: 2))) {
      label = 'Hôm kia';
    } else {
      label = DateFormat('dd/MM/yyyy').format(date);
    }
    return _ReportNavBar(label: label,
      canGoNext: canGoNext, onPrev: onPrev, onNext: onNext, onPick: onPick);
  }

  factory _ReportNavBar.week({required DateTime weekStart, required bool canGoNext,
    required VoidCallback onPrev, required VoidCallback onNext, required VoidCallback onPick}) {
    final weekEnd  = weekStart.add(const Duration(days: 6));
    final startStr = DateFormat('dd/MM').format(weekStart);
    final endStr   = DateFormat('dd/MM').format(weekEnd);
    final wk = ((int.parse(DateFormat('D').format(weekStart)) - weekStart.weekday + 10) / 7).floor();
    return _ReportNavBar(label: 'Tuần $wk · $startStr–$endStr',
      canGoNext: canGoNext, onPrev: onPrev, onNext: onNext, onPick: onPick);
  }

  factory _ReportNavBar.month({required int year, required int month, required bool canGoNext,
    required VoidCallback onPrev, required VoidCallback onNext, required VoidCallback onPick}) {
    return _ReportNavBar(label: 'Tháng $month / $year',
      canGoNext: canGoNext, onPrev: onPrev, onNext: onNext, onPick: onPick);
  }

  @override
  State<_ReportNavBar> createState() => _ReportNavBarState();
}

class _ReportNavBarState extends State<_ReportNavBar> {
  int _dir = 1;

  void _prev() { HapticFeedback.lightImpact(); setState(() => _dir = -1); widget.onPrev(); }
  void _next() { HapticFeedback.lightImpact(); setState(() => _dir =  1); widget.onNext(); }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [_kNavy.withValues(alpha: 0.07), _kNavy.withValues(alpha: 0.04)],
          begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kNavy.withValues(alpha: 0.12)),
      ),
      child: Row(children: [
        _RNavBtn(icon: Icons.chevron_left_rounded, onTap: _prev),
        Expanded(child: GestureDetector(
          onTap: () { HapticFeedback.selectionClick(); widget.onPick(); },
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, anim) => FadeTransition(opacity: anim,
              child: SlideTransition(
                position: Tween<Offset>(begin: Offset(_dir * 0.3, 0), end: Offset.zero)
                  .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                child: child)),
            child: Row(key: ValueKey(widget.label),
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.label, style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800, color: _kNavy, letterSpacing: -0.2)),
                const SizedBox(width: 5),
                Container(padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(color: _kNavy.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(5)),
                  child: const Icon(Icons.calendar_month_rounded, size: 11, color: _kNavy)),
              ]),
          ),
        )),
        _RNavBtn(icon: Icons.chevron_right_rounded, onTap: widget.canGoNext ? _next : null),
      ]),
    );
  }
}

class _RNavBtn extends StatefulWidget {
  final IconData icon; final VoidCallback? onTap;
  const _RNavBtn({required this.icon, required this.onTap});
  @override State<_RNavBtn> createState() => _RNavBtnState();
}
class _RNavBtnState extends State<_RNavBtn> with SingleTickerProviderStateMixin {
  late AnimationController _c;
  late Animation<double> _s;
  @override void initState() { super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 110));
    _s = Tween<double>(begin: 1.0, end: 0.80).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)); }
  @override void dispose() { _c.dispose(); super.dispose(); }
  void _tap() { if (widget.onTap == null) return; _c.forward().then((_) => _c.reverse()); widget.onTap!(); }
  @override
  Widget build(BuildContext context) {
    final on = widget.onTap != null;
    return GestureDetector(onTap: _tap,
      child: AnimatedBuilder(animation: _s,
        builder: (_, ch) => Transform.scale(scale: _s.value, child: ch),
        child: Container(width: 40, height: 40, margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(color: on ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: on ? [BoxShadow(color: _kNavy.withValues(alpha: 0.10), blurRadius: 6, offset: const Offset(0, 2))] : null),
          child: Icon(widget.icon, size: 20, color: on ? _kNavy : _kMuted.withValues(alpha: 0.3)))));
  }
}

// ─── Formatters
// Định dạng tiền chung của app: "387.000 đ" (trước đây "387.000 Đ" — lệch các màn khác)
String _fmt(double v) => fmtVnd(v);
String _fmtShort(double v) => _fmt(v);

// ═══════════════════════════════════════════════════════════════════════════════
// TAB 4 — KHO (purchase_orders) — Ẩn khi module Kho tắt
// ═══════════════════════════════════════════════════════════════════════════════
class _KhoTab extends ConsumerStatefulWidget {
  const _KhoTab();
  @override
  ConsumerState<_KhoTab> createState() => _KhoTabState();
}

class _KhoTabState extends ConsumerState<_KhoTab> {
  ReportPeriod _period = ReportPeriod.month;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  // Dữ liệu purchase_orders trong kỳ
  double _totalCost  = 0;
  int    _totalOrders = 0;
  List<Map<String,dynamic>> _topProducts = [];
  bool _loading = true;
  String? _error;
  int _loadRequestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() { _loading = true; _error = null; });
    try {
      // Lấy store_id — dùng getStoreInfo() để handle cả 2 key variants
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) {
        if (mounted && requestId == _loadRequestId) setState(() => _loading = false);
        return;
      }

      final sb = Supabase.instance.client;
      final (from, to) = _period.rangeFor(
        weekStart: _weekStart,
        navYear: _navYear,
        navMonth: _navMonth,
        selectedDay: _selectedDay,
      );
      final start = DateTime.fromMillisecondsSinceEpoch(from).toUtc().toIso8601String();
      final end   = DateTime.fromMillisecondsSinceEpoch(to).toUtc().toIso8601String();

      // ── Query 1: Lấy purchase_orders của store trong kỳ ────────────────
      final pos = await sb
          .from('purchase_orders')
          .select('id, total_amount')
          .eq('store_id', storeId)
          .gte('created_at', start)
          .lt('created_at', end);

      if (!mounted || requestId != _loadRequestId) return;

      double total = 0;
      for (final p in pos) {
        total += (p['total_amount'] as num?)?.toDouble() ?? 0;
      }

      // ── Query 2: Lấy items theo order IDs (tránh join có FK dependency) ──
      // Tương tự pattern getTopProductsForRange() trong dashboard_repository
      final Map<String, Map<String, dynamic>> grouped = {};
      if (pos.isNotEmpty) {
        final poIds = pos
            .map((p) => p['id']?.toString())
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toList();
        if (poIds.isNotEmpty) {
          final items = await sb
              .from('purchase_items')
              .select('product_name, quantity, subtotal')
              .inFilter('po_id', poIds);

          for (final it in items) {
            final name = it['product_name']?.toString() ?? '?';
            grouped.putIfAbsent(name, () => {'name': name, 'qty': 0.0, 'cost': 0.0});
            grouped[name]!['qty']  = (grouped[name]!['qty']  as double) + ((it['quantity'] as num?)?.toDouble() ?? 0);
            grouped[name]!['cost'] = (grouped[name]!['cost'] as double) + ((it['subtotal'] as num?)?.toDouble() ?? 0);
          }
        }
      }

      final sorted = grouped.values.toList()
        ..sort((a, b) => (b['cost'] as double).compareTo(a['cost'] as double));

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _totalCost   = total;
          _totalOrders = pos.length;
          _topProducts = sorted.take(5).toList();
          _loading     = false;
        });
      }
    } catch (e) {
      // Hiện error thực sự để debug — không dùng message generic
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDay = picked);
      _load();
    }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
      _load();
    }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Kiểm tra Kho module có bật không
    final modules = ref.watch(activeModulesProvider).value ?? [];
    final khoOn   = modules.any((m) => m.id == 'kho' && m.isActive);

    if (!khoOn) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFF5F3EF),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.inventory_2_outlined,
                size: 48, color: _kMuted),
          ),
          const SizedBox(height: 16),
          const Text('Module Kho đang tắt',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _kInk)),
          const SizedBox(height: 6),
          const Text('Bật module Kho trong Cài đặt để xem báo cáo nhập hàng',
            style: TextStyle(fontSize: 13, color: _kMuted),
            textAlign: TextAlign.center),
        ]),
      );
    }

    final String periodLabel;
    if (_period == ReportPeriod.today) {
      final now = DateTime.now();
      final isToday = now.year == _selectedDay.year &&
          now.month == _selectedDay.month &&
          now.day == _selectedDay.day;
      periodLabel = isToday ? 'hôm nay' : 'ngày ${DateFormat('dd/MM/yyyy').format(_selectedDay)}';
    } else if (_period == ReportPeriod.week) {
      periodLabel = 'tuần ${DateFormat('dd/MM').format(_weekStart)}';
    } else {
      periodLabel = 'tháng $_navMonth/$_navYear';
    }

    return ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 80), children: [
      _PeriodPills(
        current: _period,
        onChanged: (p) {
          setState(() => _period = p);
          _load();
        },
      ),
      if (_period == ReportPeriod.today) ...[
        const SizedBox(height: 8),
        _ReportNavBar.day(
          date: _selectedDay,
          canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
              .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
          onPrev: () {
            setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1)));
            _load();
          },
          onNext: () {
            setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1)));
            _load();
          },
          onPick: () => _pickDay(context),
        ),
      ],
      if (_period == ReportPeriod.week) ...[
        const SizedBox(height: 8),
        _ReportNavBar.week(
          weekStart: _weekStart,
          canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
            DateTime.now().add(const Duration(days: 1)),
          ),
          onPrev: () {
            setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
            _load();
          },
          onNext: () {
            setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
            _load();
          },
          onPick: () => _pickWeek(context),
        ),
      ],
      if (_period == ReportPeriod.month) ...[
        const SizedBox(height: 8),
        _ReportNavBar.month(
          year: _navYear,
          month: _navMonth,
          canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
          onPrev: () {
            setState(() {
              if (_navMonth == 1) {
                _navYear--;
                _navMonth = 12;
              } else {
                _navMonth--;
              }
            });
            _load();
          },
          onNext: () {
            setState(() {
              if (_navMonth == 12) {
                _navYear++;
                _navMonth = 1;
              } else {
                _navMonth++;
              }
            });
            _load();
          },
          onPick: () => _pickMonth(context),
        ),
      ],
      const SizedBox(height: 16),
      if (_loading)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: CircularProgressIndicator(color: _kNavy)),
        )
      else if (_error != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded, size: 40, color: _kMuted),
            const SizedBox(height: 8),
            const Text('Không tải được dữ liệu kho', style: TextStyle(color: _kMuted)),
            const SizedBox(height: 6),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 24),
              child: SelectableText(_error!,
                style: const TextStyle(fontSize: 10, color: _kRed),
                textAlign: TextAlign.center)),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Thử lại')),
          ]),
        )
      else ...[
        // Hero banner — Tổng nhập kỳ
        Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF1B3A5E), Color(0xFF2563EB)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(color: const Color(0xFF2563EB).withValues(alpha: 0.3),
            blurRadius: 16, offset: const Offset(0, 6))],
        ),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.inventory_2_rounded, color: Colors.white, size: 24)),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Nhập hàng $periodLabel',
              style: const TextStyle(color: Colors.white70, fontSize: 11,
                fontWeight: FontWeight.w600)),
            Text(_fmt(_totalCost),
              style: const TextStyle(color: Colors.white, fontSize: 26,
                fontWeight: FontWeight.w900, letterSpacing: -1)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('$_totalOrders phiếu',
              style: const TextStyle(color: Colors.white, fontSize: 14,
                fontWeight: FontWeight.w800)),
            const Text('nhập hàng',
              style: TextStyle(color: Colors.white60, fontSize: 11)),
          ]),
        ]),
      ),
      const SizedBox(height: 24),

      // Top sản phẩm nhập
      _SectionHeader(icon: Icons.trending_up_rounded, color: _kNavy,
        title: 'Sản phẩm nhập nhiều nhất'),
      const SizedBox(height: 12),
      if (_topProducts.isEmpty)
        _EmptyState(icon: Icons.inbox_rounded, message: 'Chưa có phiếu nhập nào trong kỳ')
      else
        ..._topProducts.asMap().entries.map((e) {
          final p    = e.value;
          final rank = e.key + 1;
          final cost = p['cost'] as double;
          final qty  = p['qty'] as double;
          final maxCost = (_topProducts.first['cost'] as double).clamp(1.0, double.infinity);

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _kCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _kBorder),
              boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.04),
                blurRadius: 8, offset: const Offset(0, 2))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(
                  width: 32, height: 32,
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: rank == 1 ? 0.12 : 0.06),
                    borderRadius: BorderRadius.circular(8)),
                  child: Center(child: Text('$rank',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900,
                      color: rank == 1 ? _kNavy : _kMuted))),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(p['name'] as String,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                    color: _kInk), maxLines: 1, overflow: TextOverflow.ellipsis)),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(_fmt(cost), style: TextStyle(fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: rank == 1 ? _kOrange : _kNavy)),
                  Text('${qty.toStringAsFixed(0)} đvt',
                    style: const TextStyle(fontSize: 10, color: _kMuted)),
                ]),
              ]),
              const SizedBox(height: 8),
              ClipRRect(borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: maxCost > 0 ? cost / maxCost : 0,
                  minHeight: 5, backgroundColor: _kBg,
                  valueColor: AlwaysStoppedAnimation(_kNavy.withValues(
                    alpha: 0.3 + (0.5 * (1 - e.key / _topProducts.length)))))),
            ]),
          ).animate(delay: (e.key * 40).ms)
            .fadeIn(duration: 220.ms)
            .slideY(begin: 0.04, end: 0, duration: 220.ms, curve: Curves.easeOut);
        }),

      const SizedBox(height: 16),
      // Nút refresh
        Center(child: TextButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16, color: _kMuted),
          label: const Text('Làm mới',
            style: TextStyle(color: _kMuted, fontSize: 12)),
        )),
      ],
    ]);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLET RIGHT PANEL — KPI tổng quan
// ─────────────────────────────────────────────────────────────────────────────
class _ReportRightPanel extends ConsumerWidget {
  final AsyncValue<DashboardStats> todayStats;
  final AsyncValue<FinanceStats> todayFin;
  final AsyncValue<double> monthRev;
  const _ReportRightPanel({
    required this.todayStats,
    required this.todayFin,
    required this.monthRev,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = todayStats.value ?? DashboardStats.empty;
    final f = todayFin.value ?? FinanceStats.empty;
    final m = monthRev.value ?? 0.0;

    final voidAsync = ref.watch(todayVoidStatsProvider);
    final voidStats = voidAsync.value ?? {'amount': 0.0, 'count': 0};
    final double voidAmount = (voidStats['amount'] as num?)?.toDouble() ?? 0.0;
    final int voidCount = (voidStats['count'] as num?)?.toInt() ?? 0;

    return Container(
      color: const Color(0xFFF5F0EA),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 80),
        children: [
          // 05/12: cột này không đi theo kỳ đang xem bên trái → ghi rõ để khỏi đọc lẫn
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
            child: Text('Cột này luôn là số của hôm nay, không đổi theo kỳ đang xem bên trái.',
              style: TextStyle(fontSize: 11, color: _kMuted, height: 1.3)),
          ),
          // ── KPI Hôm nay ──────────────────────────────────────────────
          _RPCard(
            title: 'KPI hôm nay',
            icon: Icons.insights_rounded,
            child: Column(children: [
              _RPRow(label: 'Doanh thu', value: _fmtShort(s.todayRevenue), color: _kOrange),
              const Divider(height: 1),
              _RPRow(label: 'Số đơn', value: '${s.todayOrders}', color: _kNavy),
              const Divider(height: 1),
              _RPRow(label: 'TB/đơn', value: _fmtShort(s.avgOrderValue), color: const Color(0xFFF9A825)),
              const Divider(height: 1),
              // Chưa ghi khoản chi nào hôm nay: không hiện "Lợi nhuận = doanh thu, biên 100%" dễ hiểu nhầm là lời 100%
              if (f.expense <= 0)
                const _RPRow(label: 'Chi phí', value: 'Chưa ghi', color: _kMuted)
              else ...[
                _RPRow(label: 'Chi phí', value: _fmtShort(f.expense), color: _kRed),
                const Divider(height: 1),
                _RPRow(label: 'Lợi nhuận', value: _fmtShort(f.profit),
                  color: f.profit >= 0 ? _kGreen : _kRed),
                if (f.profitMargin != 0) ...[
                  const Divider(height: 1),
                  _RPRow(label: 'Biên LN', value: fmtPct(f.profitMargin, signed: f.profitMargin < 0), color: _kNavy),
                ],
              ],
            ]),
          ),
          const SizedBox(height: 12),

          // ── Huỷ Bàn / Huỷ Bill ───────────────────────────────────────
          _RPCard(
            title: 'Huỷ bàn / huỷ bill hôm nay',
            icon: Icons.delete_sweep_rounded,
            child: Column(children: [
              _RPRow(label: 'Hôm nay', value: '$voidCount lượt', color: _kNavy),
              if (voidAmount > 0) ...[
                const Divider(height: 1),
                _RPRow(label: 'Tiền huỷ', value: _fmtShort(voidAmount), color: _kRed),
              ],
            ]),
          ),
          const SizedBox(height: 12),

          // ── Tháng này ────────────────────────────────────────────────
          _RPCard(
            title: 'Tháng ${DateTime.now().month} (lũy kế)',
            icon: Icons.calendar_month_rounded,
            child: Column(children: [
              _RPRow(label: 'Doanh thu lũy kế', value: _fmtShort(m), color: _kGreen),
            ]),
          ),
        ],
      ),
    );
  }
}

class _RPCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _RPCard({required this.title, required this.icon, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: _kCard,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [BoxShadow(
        color: _kNavy.withValues(alpha: 0.07), blurRadius: 8, offset: const Offset(0, 2))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Row(children: [
          Icon(icon, size: 16, color: _kNavy),
          const SizedBox(width: 6),
          Text(title, style: GoogleFonts.plusJakartaSans(
            fontSize: 13, fontWeight: FontWeight.w800, color: _kNavy)),
        ]),
      ),
      const Divider(height: 1),
      Padding(padding: const EdgeInsets.all(14), child: child),
    ]),
  );
}

class _RPRow extends StatelessWidget {
  final String label, value;
  final Color color;
  const _RPRow({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 8),
      Expanded(child: Text(label, style: GoogleFonts.plusJakartaSans(fontSize: 13, color: _kInk))),
      Text(value, style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
    ]),
  );
}

// ═══════════════════════════════════════════════════════════════════════════════
// TAB 5 — KIỂM TOÁN HUỶ/DUYỆT (void_audit_logs)
// ═══════════════════════════════════════════════════════════════════════════════
class _VoidAuditTab extends ConsumerStatefulWidget {
  const _VoidAuditTab();
  @override
  ConsumerState<_VoidAuditTab> createState() => _VoidAuditTabState();
}

class _VoidAuditTabState extends ConsumerState<_VoidAuditTab> {
  ReportPeriod _period = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  String? _error;
  int _loadRequestId = 0;

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) {
        if (mounted && requestId == _loadRequestId) setState(() => _loading = false);
        return;
      }

      final sb = Supabase.instance.client;
      final (from, to) = _period.rangeFor(
        weekStart: _weekStart,
        navYear: _navYear,
        navMonth: _navMonth,
        selectedDay: _selectedDay,
      );
      final start = DateTime.fromMillisecondsSinceEpoch(from).toUtc().toIso8601String();
      final end = DateTime.fromMillisecondsSinceEpoch(to).toUtc().toIso8601String();

      final res = await sb
          .from('void_audit_logs')
          .select()
          .eq('store_id', storeId)
          .gte('created_at', start)
          .lt('created_at', end)
          .order('created_at', ascending: false);

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _logs = List<Map<String, dynamic>>.from(res);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: const ColorScheme.light(primary: _kNavy),
        ),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDay = picked);
      _load();
    }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: const ColorScheme.light(primary: _kNavy),
        ),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
      _load();
    }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: const ColorScheme.light(primary: _kNavy),
        ),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    double totalVoidAmount = 0;
    for (final log in _logs) {
      totalVoidAmount += (log['amount'] as num?)?.toDouble() ?? 0;
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: _kNavy,
      backgroundColor: _kCard,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 80),
        children: [
          _PeriodPills(
            current: _period,
            onChanged: (p) {
              setState(() => _period = p);
              _load();
            },
          ),
          if (_period == ReportPeriod.today) ...[
            const SizedBox(height: 8),
            _ReportNavBar.day(
              date: _selectedDay,
              canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
                  .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
              onPrev: () {
                setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1)));
                _load();
              },
              onNext: () {
                setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1)));
                _load();
              },
              onPick: () => _pickDay(context),
            ),
          ],
          if (_period == ReportPeriod.week) ...[
            const SizedBox(height: 8),
            _ReportNavBar.week(
              weekStart: _weekStart,
              canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
                DateTime.now().add(const Duration(days: 1)),
              ),
              onPrev: () {
                setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
                _load();
              },
              onNext: () {
                setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
                _load();
              },
              onPick: () => _pickWeek(context),
            ),
          ],
          if (_period == ReportPeriod.month) ...[
            const SizedBox(height: 8),
            _ReportNavBar.month(
              year: _navYear,
              month: _navMonth,
              canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
              onPrev: () {
                setState(() {
                  if (_navMonth == 1) {
                    _navYear--;
                    _navMonth = 12;
                  } else {
                    _navMonth--;
                  }
                });
                _load();
              },
              onNext: () {
                setState(() {
                  if (_navMonth == 12) {
                    _navYear++;
                    _navMonth = 1;
                  } else {
                    _navMonth++;
                  }
                });
                _load();
              },
              onPick: () => _pickMonth(context),
            ),
          ],
          const SizedBox(height: 16),

          // KPI Banner: Tổng thất thoát
          _buildSummaryBanner(totalVoidAmount),
          const SizedBox(height: 24),

          _SectionHeader(
            icon: Icons.history_rounded,
            color: _kNavy,
            title: 'Nhật ký hủy / duyệt',
          ),
          const SizedBox(height: 12),

          if (_loading)
            const _LoadingCard()
          else if (_error != null)
            _buildErrorWidget()
          else if (_logs.isEmpty)
            _EmptyState(
              icon: Icons.assignment_turned_in_outlined,
              message: 'Không có lịch sử hủy duyệt nào trong kỳ này',
            )
          else
            ..._logs.asMap().entries.map((e) {
              final log = e.value;
              return _buildLogCard(log, e.key);
            }),
        ],
      ),
    );
  }

  Widget _buildSummaryBanner(double totalAmount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF8B0000), Color(0xFFC62828)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _kRed.withValues(alpha: 0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          )
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.trending_down_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tổng thất thoát do huỷ ${reportPeriodPhrase(_period, day: _selectedDay, weekStart: _weekStart, year: _navYear, month: _navMonth)}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  _fmtShort(totalAmount),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${_logs.length} lượt huỷ',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'được kiểm toán',
                style: TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorWidget() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, size: 40, color: _kMuted),
          const SizedBox(height: 8),
          const Text('Không tải được nhật ký kiểm toán', style: TextStyle(color: _kMuted)),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: SelectableText(
              _error!,
              style: const TextStyle(fontSize: 10, color: _kRed),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }

  Widget _buildLogCard(Map<String, dynamic> log, int index) {
    final voidType = log['void_type'] as String? ?? 'void_item';
    final label = log['label'] as String? ?? '';
    final requestedByName = log['requested_by_name'] as String? ?? 'N/A';
    final approvedByName = log['approved_by_name'] as String? ?? 'N/A';
    final reason = log['reason'] as String? ?? 'Không có lý do';
    final amount = (log['amount'] as num?)?.toDouble() ?? 0.0;
    final createdAtStr = log['created_at'] as String? ?? '';

    // Định dạng ngày giờ
    String timeStr = '';
    if (createdAtStr.isNotEmpty) {
      try {
        final dt = DateTime.parse(createdAtStr).toLocal();
        timeStr = DateFormat('HH:mm - dd/MM', 'vi').format(dt);
      } catch (_) {
        timeStr = createdAtStr;
      }
    }

    final isTableCancel = voidType == 'cancel_table';
    final isOrderCancel = voidType == 'cancel_order';

    final details = log['details_json'] as List<dynamic>?;
    final hasDetails = details != null && details.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kBorder),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: hasDetails ? () => _showDetailsDialog(label, details, amount, reason, requestedByName, approvedByName, timeStr) : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Icon loại huỷ bo góc tròn HSL harmonious
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: isTableCancel
                        ? const Color(0xFFFFEBEE)
                        : isOrderCancel
                            ? const Color(0xFFEDE7F6)
                            : const Color(0xFFFFF3E0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    isTableCancel
                        ? Icons.table_restaurant_rounded
                        : isOrderCancel
                            ? Icons.receipt_long_rounded
                            : Icons.restaurant_rounded,
                    color: isTableCancel
                        ? const Color(0xFFD32F2F)
                        : isOrderCancel
                            ? const Color(0xFF673AB7)
                            : const Color(0xFFF57C00),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),

                // Nội dung text chính
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              label,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: _kInk,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: isTableCancel
                                  ? const Color(0xFFFFEBEE)
                                  : isOrderCancel
                                      ? const Color(0xFFEDE7F6)
                                      : const Color(0xFFFFF3E0),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isTableCancel
                                  ? 'Huỷ bàn'
                                  : isOrderCancel
                                      ? 'Huỷ hoá đơn'
                                      : 'Huỷ món',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: isTableCancel
                                    ? const Color(0xFFC62828)
                                    : isOrderCancel
                                        ? const Color(0xFF5E35B1)
                                        : const Color(0xFFE65100),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Ai yêu cầu, ai duyệt
                      RichText(
                        text: TextSpan(
                          style: const TextStyle(fontSize: 12, color: _kMuted),
                          children: [
                            const TextSpan(text: 'Yêu cầu: '),
                            TextSpan(
                              text: requestedByName,
                              style: const TextStyle(fontWeight: FontWeight.w700, color: _kInk),
                            ),
                            const TextSpan(text: '  •  Duyệt: '),
                            TextSpan(
                              text: approvedByName,
                              style: const TextStyle(fontWeight: FontWeight.w700, color: _kInk),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Lý do
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Lý do: ',
                            style: TextStyle(fontSize: 12, color: _kMuted),
                          ),
                          Expanded(
                            child: Text(
                              reason,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: _kInk,
                                fontStyle: FontStyle.italic,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      if (hasDetails) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 12, color: _kNavy.withValues(alpha: 0.7)),
                            const SizedBox(width: 4),
                            Text(
                              'Nhấn để xem chi tiết món huỷ (${details.length})',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _kNavy.withValues(alpha: 0.75),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Phải bên phải: Số tiền & Thời gian
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _fmtShort(amount),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: _kRed,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      timeStr,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: _kMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ).animate(delay: staggerDelay(index, 30))
        .fadeIn(duration: 200.ms)
        .slideY(begin: 0.04, end: 0, duration: 200.ms, curve: Curves.easeOut);
  }

  void _showDetailsDialog(
    String targetLabel,
    List<dynamic> details,
    double totalAmount,
    String reason,
    String requestedBy,
    String approvedBy,
    String timeStr,
  ) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: _kBg,
        child: Container(
          width: 400,
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Tiêu đề
              Row(
                children: [
                  const Icon(Icons.playlist_remove_rounded, color: _kOrange, size: 24),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chi tiết món huỷ - $targetLabel',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: _kNavy,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(height: 20),

              // Thông tin kiểm toán
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kBorder),
                ),
                child: Column(
                  children: [
                    _dialogInfoRow('Yêu cầu:', requestedBy),
                    const SizedBox(height: 4),
                    _dialogInfoRow('Phê duyệt:', approvedBy),
                    const SizedBox(height: 4),
                    _dialogInfoRow('Thời gian:', timeStr),
                    const SizedBox(height: 4),
                    _dialogInfoRow('Lý do:', reason, italic: true),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              const Text(
                'Danh sách món huỷ',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 8),

              // Danh sách các món
              Flexible(
                child: Container(
                  constraints: const BoxConstraints(maxHeight: 250),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kBorder),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(10),
                    itemCount: details.length,
                    separatorBuilder: (context, index) => const Divider(height: 12),
                    itemBuilder: (context, index) {
                      final item = details[index];
                      final name = item['name'] ?? item['product_name'] ?? item['productName'] ?? 'Không rõ tên';
                      final qty = (item['quantity'] ?? item['qty'] ?? 1.0) as num;
                      final price = (item['price'] ?? item['unit_price'] ?? 0.0) as num;
                      final itemTotal = qty * price;
                      final deductedAsLoss = item['deducted_as_loss'] as bool? ?? false;

                      return Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: _kNavy.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'x${qty.toStringAsFixed(0)}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _kNavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _kInk,
                                  ),
                                ),
                                Row(
                                  children: [
                                    Text(
                                      'Đơn giá: ${_fmtShort(price.toDouble())}',
                                      style: const TextStyle(fontSize: 10, color: _kMuted),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: deductedAsLoss
                                            ? const Color(0xFFFFEBEE)
                                            : const Color(0xFFE8F5E9),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: deductedAsLoss
                                              ? const Color(0xFFFFCDD2)
                                              : const Color(0xFFC8E6C9),
                                          width: 0.5,
                                        ),
                                      ),
                                      child: Text(
                                        deductedAsLoss ? 'Đã trừ hao hụt' : 'Không trừ kho',
                                        style: TextStyle(
                                          fontSize: 8,
                                          fontWeight: FontWeight.w700,
                                          color: deductedAsLoss
                                              ? const Color(0xFFC62828)
                                              : const Color(0xFF2E7D32),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Text(
                            _fmtShort(itemTotal.toDouble()),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: _kInk,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Tổng số tiền thất thoát
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Tổng tiền huỷ:',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: _kNavy,
                    ),
                  ),
                  Text(
                    _fmtShort(totalAmount),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: _kRed,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Nút Đóng - 52px height
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: const Text(
                    'Đóng',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dialogInfoRow(String label, String value, {bool italic = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 80,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: _kMuted, fontWeight: FontWeight.w500),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: italic ? FontWeight.w500 : FontWeight.w700,
              color: _kInk,
              fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB BÁO CÁO NHÂN VIÊN (CLOCK-IN REPORT)
// ─────────────────────────────────────────────────────────────────────────────
class _StaffAttendanceTab extends ConsumerStatefulWidget {
  const _StaffAttendanceTab();
  @override
  ConsumerState<_StaffAttendanceTab> createState() => _StaffAttendanceTabState();
}

class _StaffAttendanceTabState extends ConsumerState<_StaffAttendanceTab> {
  // Mặc định mở Hôm nay để Chủ quán xem ngay chấm công & tiền công hằng ngày
  ReportPeriod _period = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;

  bool _loading = true;
  String? _error;
  String? _storeId;
  bool _canViewMoney = false;

  int _totalShifts = 0;
  int _activeShiftCount = 0;
  double _totalHours = 0;
  int _totalLate = 0;
  int _totalMismatch = 0;
  double _totalEstimatedPay = 0;
  double _closedEstimatedPay = 0;
  double _runningEstimatedPay = 0;
  int _unconfiguredStaffCount = 0;
  int _loadRequestId = 0;

  List<_StaffReportRow> _staffRows = [];

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _periodSummaryLabel() {
    switch (_period) {
      case ReportPeriod.today:
        final now = DateTime.now();
        final isToday =
            _selectedDay.year == now.year &&
            _selectedDay.month == now.month &&
            _selectedDay.day == now.day;
        return isToday
            ? 'Hôm nay'
            : DateFormat('dd/MM/yyyy').format(_selectedDay);
      case ReportPeriod.week:
        final weekEnd = _weekStart.add(const Duration(days: 6));
        return '${DateFormat('dd/MM').format(_weekStart)} – ${DateFormat('dd/MM').format(weekEnd)}';
      case ReportPeriod.month:
        return 'Tháng $_navMonth/$_navYear';
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) {
        if (mounted && requestId == _loadRequestId) {
          setState(() => _loading = false);
        }
        return;
      }
      _storeId = storeId;

      final db = Supabase.instance.client;

      // Kiểm tra quyền xem tiền công (module Tính lương bật + quyền tinhluong.view_all)
      bool canViewMoney = false;
      try {
        final modules = ref.read(activeModulesProvider).value ?? const [];
        final payrollOn = modules.any((m) => m.id == 'tinhluong' && m.isActive);
        if (payrollOn) {
          final perms = await ref.read(userActionPermsProvider.future);
          canViewMoney = perms.contains('tinhluong.view_all');
        }
      } catch (_) {}

      final (from, to) = _period.rangeFor(
        weekStart: _weekStart,
        navYear: _navYear,
        navMonth: _navMonth,
        selectedDay: _selectedDay,
      );
      final start = DateTime.fromMillisecondsSinceEpoch(from).toUtc().toIso8601String();
      final end = DateTime.fromMillisecondsSinceEpoch(to).toUtc().toIso8601String();

      final repo = AppSettingsRepository(storeId);
      final loaded = await Future.wait<dynamic>([
        repo.getAttendanceConfig(),
        db
            .from('staff_members')
            .select('id, role, name')
            .eq('store_id', storeId),
        db
            .from('staff_shifts')
            .select()
            .eq('store_id', storeId)
            .gte('clock_in', start)
            .lt('clock_in', end)
            .order('clock_in', ascending: false),
        if (canViewMoney)
          StaffSalaryConfigRepo.fetchAll().catchError(
            (_) => <StaffSalaryConfig>[],
          )
        else
          Future.value(<StaffSalaryConfig>[]),
      ]);

      if (!mounted || requestId != _loadRequestId) return;

      final storeConfig = loaded[0] as AttendanceConfig;
      final double? storeLat = storeConfig.lat;
      final double? storeLng = storeConfig.lng;
      final double storeRadius = storeConfig.radius;

      final membersRes = loaded[1] as List;
      final shiftsRes = loaded[2] as List;
      final salaryConfigs = loaded[3] as List<StaffSalaryConfig>;
      final Map<String, StaffSalaryConfig> configMap = {
        for (final c in salaryConfigs) c.userId: c,
      };

      final Map<String, _StaffInfo> memberMap = {};
      for (final m in membersRes) {
        final userId = m['id']?.toString();
        if (userId == null || userId.isEmpty) continue;
        final role = m['role']?.toString() ?? 'cashier';
        final name = m['name']?.toString() ?? 'Nhân viên';
        memberMap[userId] = _StaffInfo(name: name, role: role);
      }

      final noProfile = {
        for (final s in shiftsRes)
          if (s['user_id'] is String && !memberMap.containsKey(s['user_id']))
            s['user_id'] as String,
      };
      (await accountNamesFor(db, noProfile)).forEach(
        (id, name) => memberMap[id] = _StaffInfo(name: name, role: 'staff'),
      );
      if (!mounted || requestId != _loadRequestId) return;

      int totalShifts = 0;
      int activeShiftCount = 0;
      double totalHours = 0;
      int totalLate = 0;
      int totalMismatch = 0;
      double totalEstimatedPay = 0;
      double closedEstimatedPay = 0;
      double runningEstimatedPay = 0;
      final now = DateTime.now();
      final Map<String, _StaffStatsAccumulator> accumulators = {};

      for (final raw in shiftsRes) {
        final s = Map<String, dynamic>.from(raw as Map);
        final userId = s['user_id']?.toString();
        if (userId == null || userId.isEmpty) continue;
        if (s['clock_in'] == null) continue;

        final staffInfo = memberMap[userId];
        final record = ShiftRecord.fromMap(
          s,
          userName: staffInfo?.name ?? 'Nhân viên',
        );

        final bool isForgot = record.checkIsForgotClockout;
        final int billableMins = record.billableMinutesAt(now);
        final double hours = billableMins / 60.0;
        final bool isRunning = record.isOpen && !record.isStaleOpen;

        totalShifts++;
        if (isRunning) activeShiftCount++;
        totalHours += hours;
        final isLateEffective = record.isLate && !record.lateWaived;
        if (isLateEffective) totalLate++;

        final double? lat = record.latitude;
        final double? lng = record.longitude;

        bool isLocationMismatch = false;
        bool isNoGps = false;

        if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
          isNoGps = true;
        } else if (storeLat != null &&
            storeLng != null &&
            storeLat.isFinite &&
            storeLng.isFinite) {
          final distance = Geolocator.distanceBetween(lat, lng, storeLat, storeLng);
          if (distance.isFinite && distance > storeRadius) {
            isLocationMismatch = true;
            totalMismatch++;
          }
        }

        final acc = accumulators.putIfAbsent(userId, () => _StaffStatsAccumulator());
        acc.shiftsCount++;
        acc.hoursCount += hours;
        acc.adjustmentMinutes += record.timeAdjustmentMinutes;
        if (isRunning) acc.isWorkingNow = true;
        if (isLateEffective) acc.lateCount++;
        if (isForgot) acc.forgotCount++;
        if (isLocationMismatch) acc.mismatchCount++;
        if (isNoGps) acc.noGpsCount++;
        if (record.hasAdjustment) acc.adjustedShiftCount++;
        acc.shiftRecords.add(record);

        if (canViewMoney) {
          final cfg = configMap[userId];
          final calc = TinhLuongRepository.calculateSingleShiftEarnings(
            shift: record,
            config: cfg,
            includeRunningShift: true,
            now: now,
          );
          acc.estimatedPay += calc.netPay;
          totalEstimatedPay += calc.netPay;
          if (calc.isRunningEstimate) {
            acc.runningPay += calc.netPay;
            runningEstimatedPay += calc.netPay;
          } else {
            closedEstimatedPay += calc.netPay;
          }
          if (!record.isOtApproved && calc.overtimeHours > 0) {
            acc.pendingOtCount++;
          }
        }
      }

      int unconfiguredStaffCount = 0;
      final List<_StaffReportRow> rows = [];
      accumulators.forEach((userId, acc) {
        final info =
            memberMap[userId] ?? _StaffInfo(name: 'Ẩn danh ($userId)', role: 'staff');
        final cfg = configMap[userId];
        if (canViewMoney && cfg == null) unconfiguredStaffCount++;
        rows.add(_StaffReportRow(
          userId: userId,
          name: info.name,
          role: info.role,
          shifts: acc.shiftsCount,
          hours: acc.hoursCount,
          adjustmentMinutes: acc.adjustmentMinutes,
          isWorkingNow: acc.isWorkingNow,
          estimatedPay: acc.estimatedPay,
          runningPay: acc.runningPay,
          hasSalaryConfig: cfg != null,
          pendingOtCount: acc.pendingOtCount,
          adjustedShiftCount: acc.adjustedShiftCount,
          lateCount: acc.lateCount,
          forgotCount: acc.forgotCount,
          mismatchCount: acc.mismatchCount,
          noGpsCount: acc.noGpsCount,
          shiftRecords: acc.shiftRecords,
          salaryConfig: cfg,
        ));
      });

      // Sắp xếp ưu tiên người đang làm / tiền công cao / giờ làm cao lên đầu
      rows.sort((a, b) {
        if (a.isWorkingNow != b.isWorkingNow) {
          return a.isWorkingNow ? -1 : 1;
        }
        if (canViewMoney && a.estimatedPay != b.estimatedPay) {
          return b.estimatedPay.compareTo(a.estimatedPay);
        }
        return b.hours.compareTo(a.hours);
      });

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _canViewMoney = canViewMoney;
          _totalShifts = totalShifts;
          _activeShiftCount = activeShiftCount;
          _totalHours = totalHours;
          _totalLate = totalLate;
          _totalMismatch = totalMismatch;
          _totalEstimatedPay = totalEstimatedPay;
          _closedEstimatedPay = closedEstimatedPay;
          _runningEstimatedPay = runningEstimatedPay;
          _unconfiguredStaffCount = unconfiguredStaffCount;
          _staffRows = rows;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
      _load();
    }
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDay = picked);
      _load();
    }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final modules = ref.watch(activeModulesProvider).value ?? const [];
    final perms = ref.watch(userActionPermsProvider).value ?? const <String>{};
    final payrollOn = modules.any((m) => m.id == 'tinhluong' && m.isActive);
    final shouldShowMoney = payrollOn && perms.contains('tinhluong.view_all');
    final canConfigSalary =
        payrollOn && perms.contains('tinhluong.manage_config');
    if (shouldShowMoney && !_canViewMoney && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_loading && !_canViewMoney) _load();
      });
    }

    final pillsWidget = _PeriodPills(
      current: _period,
      onChanged: (p) {
        setState(() => _period = p);
        _load();
      },
    );

    final Widget navWidget;
    if (_period == ReportPeriod.today) {
      navWidget = _ReportNavBar.day(
        date: _selectedDay,
        canGoNext: DateTime(
          _selectedDay.year,
          _selectedDay.month,
          _selectedDay.day,
        ).isBefore(
          DateTime(
            DateTime.now().year,
            DateTime.now().month,
            DateTime.now().day,
          ),
        ),
        onPrev: () {
          setState(
            () => _selectedDay = _selectedDay.subtract(const Duration(days: 1)),
          );
          _load();
        },
        onNext: () {
          setState(
            () => _selectedDay = _selectedDay.add(const Duration(days: 1)),
          );
          _load();
        },
        onPick: () => _pickDay(context),
      );
    } else if (_period == ReportPeriod.week) {
      navWidget = _ReportNavBar.week(
        weekStart: _weekStart,
        canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
          DateTime.now().add(const Duration(days: 1)),
        ),
        onPrev: () {
          setState(
            () => _weekStart = _weekStart.subtract(const Duration(days: 7)),
          );
          _load();
        },
        onNext: () {
          setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
          _load();
        },
        onPick: () => _pickWeek(context),
      );
    } else {
      navWidget = _ReportNavBar.month(
        year: _navYear,
        month: _navMonth,
        canGoNext:
            !(_navYear == DateTime.now().year &&
                _navMonth == DateTime.now().month),
        onPrev: () {
          setState(() {
            if (_navMonth == 1) {
              _navYear--;
              _navMonth = 12;
            } else {
              _navMonth--;
            }
          });
          _load();
        },
        onNext: () {
          setState(() {
            if (_navMonth == 12) {
              _navYear++;
              _navMonth = 1;
            } else {
              _navMonth++;
            }
          });
          _load();
        },
        onPick: () => _pickMonth(context),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 600;
        final isRowFilter = constraints.maxWidth >= 680;
        return RefreshIndicator(
          color: _kNavy,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
            children: [
              // Thanh chọn kỳ + ngày: 1 hàng gọn khi đủ rộng (>=680px), xếp dọc trên màn nhỏ
              if (isRowFilter)
                Row(
                  children: [
                    Expanded(flex: 5, child: pillsWidget),
                    const SizedBox(width: 10),
                    Expanded(flex: 4, child: navWidget),
                  ],
                )
              else ...[
                pillsWidget,
                const SizedBox(height: 8),
                navWidget,
              ],
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator(color: _kNavy)),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Lỗi: $_error',
                          style: const TextStyle(color: _kRed),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                if (_canViewMoney) ...[
                  _buildDailyWageHeroCard(
                    isWide: isWide,
                    canConfigSalary: canConfigSalary,
                  ),
                  const SizedBox(height: 12),
                ],
                _buildSummaryCards(constraints.maxWidth),
                if (!_canViewMoney) ...[
                  const SizedBox(height: 12),
                  const PayrollReportShortcutBanner(),
                ],
                const SizedBox(height: 16),
                _buildStaffList(isWide: isWide),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _openSalaryConfig() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StaffSalaryConfigScreen()),
    );
    if (mounted) _load();
  }

  void _openPayrollReport() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const PayrollReportScreen()),
    );
  }

  Widget _buildDailyWageHeroCard({
    required bool isWide,
    required bool canConfigSalary,
  }) {
    final periodLabel = _periodSummaryLabel();

    final actionButtons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: _kOrange,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            minimumSize: const Size(0, 38),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed: _openPayrollReport,
          icon: const Icon(Icons.bar_chart_rounded, size: 16),
          label: const Text(
            'Báo cáo lương',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
          ),
        ),
        if (canConfigSalary)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              minimumSize: const Size(0, 38),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: _openSalaryConfig,
            icon: const Icon(Icons.tune_rounded, size: 15),
            label: const Text(
              'Cấu hình',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );

    final wageValueAndMeta = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            fmtVnd(_totalEstimatedPay),
            style: GoogleFonts.plusJakartaSans(
              fontSize: isWide ? 30 : 25,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -0.6,
              height: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_runningEstimatedPay > 0) ...[
              _buildHeroMetaChip(
                'Đã chốt: ${fmtVnd(_closedEstimatedPay)}',
                Colors.white70,
              ),
              _buildHeroMetaChip(
                'Đang chạy LIVE: ~${fmtVnd(_runningEstimatedPay)}',
                const Color(0xFF86EFAC),
              ),
            ] else
              _buildHeroMetaChip(
                '${_staffRows.length} nhân sự có ca · ${_totalHours.toStringAsFixed(1)} giờ công',
                Colors.white70,
              ),
          ],
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.all(isWide ? 18 : 15),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF171D4B), Color(0xFF28378A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Dòng tiêu đề + pill trạng thái LIVE ghim phải
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF4ADE80).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(
                  Icons.payments_rounded,
                  color: Color(0xFF4ADE80),
                  size: 14,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'TIỀN CÔNG NHÂN VIÊN · ${periodLabel.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Colors.white70,
                    letterSpacing: 0.45,
                  ),
                ),
              ),
              if (_activeShiftCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF16A34A).withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: const Color(0xFF4ADE80).withValues(alpha: 0.6),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFF4ADE80),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '$_activeShiftCount đang làm',
                        style: const TextStyle(
                          color: Color(0xFFBBF7D0),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Số tiền chính + nút thao tác cân đối 2 cột trên Tablet/PC
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: wageValueAndMeta),
                const SizedBox(width: 14),
                actionButtons,
              ],
            )
          else ...[
            wageValueAndMeta,
            const SizedBox(height: 12),
            actionButtons,
          ],
          if (_unconfiguredStaffCount > 0) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: canConfigSalary ? _openSalaryConfig : null,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFFBBF24).withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: Color(0xFFFCD34D),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$_unconfiguredStaffCount nhân viên chưa cài mức lương (tạm tính 25.000đ/h)',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFFFEF3C7),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (canConfigSalary) ...[
                      const SizedBox(width: 8),
                      const Text(
                        'Cài ngay ›',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFFCD34D),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroMetaChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildSummaryCards(double maxWidth) {
    final cards = [
      _buildStatCard(
        'Ca làm',
        '$_totalShifts ca',
        Icons.work_history_rounded,
        _kNavy,
      ),
      _buildStatCard(
        'Giờ công',
        '${_totalHours.toStringAsFixed(1)}h',
        Icons.timer_rounded,
        _kNavyL,
      ),
      _buildStatCard(
        'Đi trễ',
        '$_totalLate lần',
        Icons.schedule_rounded,
        _totalLate > 0 ? _kOrange : const Color(0xFF64748B),
      ),
      _buildStatCard(
        'Lệch vị trí',
        '$_totalMismatch ca',
        Icons.wrong_location_rounded,
        _totalMismatch > 0 ? _kRed : const Color(0xFF64748B),
      ),
    ];

    // Tablet/PC (>=640px): 1 hàng 4 thẻ ngang gọn (~64px); Mobile/hẹp: lưới 2×2 không cắt chữ
    if (maxWidth >= 640) {
      return Row(
        children: [
          for (int i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: cards[i]),
          ],
        ],
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 8),
            Expanded(child: cards[1]),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: cards[2]),
            const SizedBox(width: 8),
            Expanded(child: cards[3]),
          ],
        ),
      ],
    );
  }

  Widget _buildStatCard(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEAE4DC)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    maxLines: 1,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: color,
                      height: 1.15,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: _kMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStaffList({required bool isWide}) {
    if (_staffRows.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFEAE4DC)),
        ),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: _kNavy.withValues(alpha: 0.06),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.badge_outlined,
                size: 32,
                color: _kMuted,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Chưa có dữ liệu chấm công trong kỳ ${_periodSummaryLabel().toLowerCase()}',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: _kNavy,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Khi nhân viên bấm Vào ca ở module Chấm công, giờ công và tiền tạm tính sẽ hiện tại đây.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Text(
                'Nhân sự trong kỳ (${_staffRows.length})',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
              const Spacer(),
              Text(
                'Chạm để xem chi tiết ca',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5,
                  color: _kMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: _staffRows.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, idx) {
            final row = _staffRows[idx];
            final statusBadges = <Widget>[
              if (row.adjustedShiftCount > 0)
                _buildExceptionBadge(
                  '${row.adjustedShiftCount} ca chỉnh giờ',
                  const Color(0xFF0284C7),
                  Icons.edit_calendar_rounded,
                ),
              if (row.pendingOtCount > 0)
                _buildExceptionBadge(
                  '${row.pendingOtCount} OT chờ duyệt',
                  const Color(0xFFB45309),
                  Icons.bolt_rounded,
                ),
              if (row.forgotCount > 0)
                _buildExceptionBadge(
                  '${row.forgotCount} quên chốt',
                  _kRed,
                  Icons.error_outline_rounded,
                ),
              if (row.lateCount > 0)
                _buildExceptionBadge(
                  '${row.lateCount} trễ',
                  const Color(0xFFEA580C),
                  Icons.schedule_rounded,
                ),
              if (row.mismatchCount > 0)
                _buildExceptionBadge(
                  '${row.mismatchCount} ca lệch',
                  _kRed,
                  Icons.wrong_location_rounded,
                ),
              if (row.noGpsCount > 0)
                _buildExceptionBadge(
                  '${row.noGpsCount} ko GPS',
                  _kMuted,
                  Icons.location_off_rounded,
                ),
              if (row.forgotCount == 0 &&
                  row.lateCount == 0 &&
                  row.mismatchCount == 0 &&
                  row.noGpsCount == 0 &&
                  row.pendingOtCount == 0)
                _buildExceptionBadge(
                  'Đầy đủ',
                  _kGreen,
                  Icons.check_circle_outline_rounded,
                ),
            ];

            final workingPill = Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF16A34A).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    decoration: const BoxDecoration(
                      color: Color(0xFF16A34A),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Text(
                    'Đang làm',
                    style: TextStyle(
                      color: Color(0xFF15803D),
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            );

            final avatar = Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: (row.isWorkingNow ? _kGreen : _kNavy).withValues(
                      alpha: 0.1,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Text(
                      row.name.isNotEmpty
                          ? row.name.characters.first.toUpperCase()
                          : 'N',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: row.isWorkingNow ? _kGreen : _kNavy,
                      ),
                    ),
                  ),
                ),
                if (row.isWorkingNow)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: const Color(0xFF16A34A),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
              ],
            );

            final trailingMoney = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_canViewMoney) ...[
                      Text(
                        row.runningPay > 0
                            ? '~${fmtVnd(row.estimatedPay)}'
                            : fmtVnd(row.estimatedPay),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: isWide ? 15.5 : 14.5,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFF15803D),
                        ),
                      ),
                      Text(
                        row.hasSalaryConfig
                            ? (row.runningPay > 0 ? 'đang chạy LIVE' : 'tạm tính')
                            : 'tạm tính 25k/h',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: row.hasSalaryConfig ? _kMuted : _kOrange,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ] else ...[
                      Text(
                        '${row.hours.toStringAsFixed(1)} giờ',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: _kNavyL,
                        ),
                      ),
                      Text(
                        '${row.shifts} ca làm',
                        style: const TextStyle(fontSize: 10.5, color: _kMuted),
                      ),
                    ],
                  ],
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Color(0xFFB5ADA3),
                ),
              ],
            );

            return Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: row.isWorkingNow
                      ? const Color(0xFF16A34A).withValues(alpha: 0.35)
                      : const Color(0xFFEAE4DC),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.025),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: row.isWorkingNow
                        ? const Border(
                            left: BorderSide(
                              color: Color(0xFF16A34A),
                              width: 4,
                            ),
                          )
                        : null,
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _showStaffDayDetailSheet(context, row),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isWide ? 14 : 12,
                          vertical: 12,
                        ),
                        child: isWide
                            ? Row(
                                children: [
                                  avatar,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    flex: 3,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                row.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts
                                                    .plusJakartaSans(
                                                      fontSize: 14,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: _kInk,
                                                    ),
                                              ),
                                            ),
                                            if (row.isWorkingNow) ...[
                                              const SizedBox(width: 6),
                                              workingPill,
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFF8F5F0),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFE8E2DA,
                                                  ),
                                                ),
                                              ),
                                              child: Text(
                                                _translateRole(row.role),
                                                style: GoogleFonts
                                                    .plusJakartaSans(
                                                      fontSize: 10,
                                                      color: _kMuted,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                '${row.shifts} ca · ${row.hours.toStringAsFixed(1)}h'
                                                '${row.adjustmentMinutes != 0 ? " (${ShiftRecord.formatMinutesDelta(row.adjustmentMinutes)})" : ""}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts
                                                    .plusJakartaSans(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: _kNavyL,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 2,
                                    child: Wrap(
                                      spacing: 5,
                                      runSpacing: 4,
                                      alignment: WrapAlignment.end,
                                      children: statusBadges,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  trailingMoney,
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      avatar,
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    row.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: GoogleFonts
                                                        .plusJakartaSans(
                                                          fontSize: 13.5,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          color: _kInk,
                                                        ),
                                                  ),
                                                ),
                                                if (row.isWorkingNow) ...[
                                                  const SizedBox(width: 6),
                                                  workingPill,
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              '${_translateRole(row.role)} · ${row.shifts} ca · ${row.hours.toStringAsFixed(1)}h'
                                              '${row.adjustmentMinutes != 0 ? " (${ShiftRecord.formatMinutesDelta(row.adjustmentMinutes)})" : ""}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts
                                                  .plusJakartaSans(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: _kMuted,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      trailingMoney,
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 5,
                                    runSpacing: 4,
                                    children: statusBadges,
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  void _showStaffDayDetailSheet(BuildContext context, _StaffReportRow row) {
    final storeId = _storeId ?? '';
    final shiftIds = row.shiftRecords.map((s) => s.id).toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        builder: (_, ctrl) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: FutureBuilder<List<ShiftAdjustmentLog>>(
            future: storeId.isEmpty
                ? Future.value(const <ShiftAdjustmentLog>[])
                : StaffService.getShiftAdjustments(
                    storeId: storeId,
                    shiftIds: shiftIds,
                    limit: 80,
                  ),
            builder: (context, snap) {
              final allLogs = snap.data ?? const <ShiftAdjustmentLog>[];
              final Map<String, List<ShiftAdjustmentLog>> logsByShift = {};
              for (final log in allLogs) {
                logsByShift.putIfAbsent(log.shiftId, () => []).add(log);
              }

              return ListView(
                controller: ctrl,
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              row.name,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: _kNavy,
                              ),
                            ),
                            Text(
                              '${_translateRole(row.role)} · ${_periodSummaryLabel()} · ${row.shifts} ca · ${row.hours.toStringAsFixed(1)}h',
                              style: const TextStyle(
                                fontSize: 12,
                                color: _kMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_canViewMoney)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              fmtVnd(row.estimatedPay),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: _kGreen,
                              ),
                            ),
                            Text(
                              row.runningPay > 0
                                  ? 'gồm ca đang làm'
                                  : 'tạm tính',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: _kMuted,
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F9FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF0284C7).withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: Color(0xFF0284C7),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Để cộng/trừ thời gian hoặc sửa giờ ca làm việc, quản lý thao tác trực tiếp tại module Chấm công.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF0C4A6E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...row.shiftRecords.map((shift) {
                    final calc = TinhLuongRepository.calculateSingleShiftEarnings(
                      shift: shift,
                      config: row.salaryConfig,
                      includeRunningShift: true,
                    );
                    final dateStr = DateFormat('dd/MM/yyyy').format(
                      shift.clockIn.toLocal(),
                    );
                    final inStr = DateFormat('HH:mm').format(
                      shift.clockIn.toLocal(),
                    );
                    final outStr = shift.clockOut != null
                        ? DateFormat('HH:mm').format(shift.clockOut!.toLocal())
                        : 'Đang làm';
                    final logs = logsByShift[shift.id] ?? const [];

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFAF9F7),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE8E2DA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: _kNavy.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  dateStr,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '$inStr → $outStr (${shift.billableDurationStr})',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: shift.isOpen ? _kGreen : _kInk,
                                  ),
                                ),
                              ),
                              if (_canViewMoney)
                                Text(
                                  shift.isOpen
                                      ? '~${fmtVnd(calc.netPay)}'
                                      : fmtVnd(calc.netPay),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                    color: _kGreen,
                                  ),
                                ),
                            ],
                          ),
                          if (shift.originalClockIn != null ||
                              shift.originalClockOut != null) ...[
                            const SizedBox(height: 5),
                            Text(
                              'Giờ chấm gốc: '
                              '${DateFormat('HH:mm').format((shift.originalClockIn ?? shift.clockIn).toLocal())} → '
                              '${(shift.originalClockOut ?? shift.clockOut) != null ? DateFormat('HH:mm').format((shift.originalClockOut ?? shift.clockOut)!.toLocal()) : "Chưa chốt"}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted,
                              ),
                            ),
                          ],
                          if (_canViewMoney &&
                              (calc.bonusReasons.isNotEmpty ||
                                  calc.penaltyReasons.isNotEmpty)) ...[
                            const SizedBox(height: 6),
                            ...calc.bonusReasons.map(
                              (r) => Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  r,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF16A34A),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            ...calc.penaltyReasons.map(
                              (r) => Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  r,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: _kRed,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          if (logs.isNotEmpty || shift.hasAdjustment) ...[
                            const SizedBox(height: 8),
                            ShiftAdjustmentTimeline(
                              shift: shift,
                              logs: logs,
                              loading: snap.connectionState ==
                                  ConnectionState.waiting,
                            ),
                          ],
                        ],
                      ),
                    );
                  }),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildExceptionBadge(String text, Color color, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10.5,
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  String _translateRole(String role) {
    switch (role.toLowerCase()) {
      case 'owner': return 'Chủ quán';
      case 'manager': return 'Quản lý';
      case 'cashier': return 'Thu ngân';
      case 'waiter': return 'Phục vụ';
      case 'kitchen': return 'Bếp';
      default: return role;
    }
  }
}

class _StaffInfo {
  final String name;
  final String role;
  _StaffInfo({required this.name, required this.role});
}

class _StaffStatsAccumulator {
  int shiftsCount = 0;
  double hoursCount = 0.0;
  int adjustmentMinutes = 0;
  bool isWorkingNow = false;
  double estimatedPay = 0.0;
  double runningPay = 0.0;
  int pendingOtCount = 0;
  int adjustedShiftCount = 0;
  int lateCount = 0;
  int forgotCount = 0;
  int mismatchCount = 0;
  int noGpsCount = 0;
  final List<ShiftRecord> shiftRecords = [];
}

class _StaffReportRow {
  final String userId;
  final String name;
  final String role;
  final int shifts;
  final double hours;
  final int adjustmentMinutes;
  final bool isWorkingNow;
  final double estimatedPay;
  final double runningPay;
  final bool hasSalaryConfig;
  final int pendingOtCount;
  final int adjustedShiftCount;
  final int lateCount;
  final int forgotCount;
  final int mismatchCount;
  final int noGpsCount;
  final List<ShiftRecord> shiftRecords;
  final StaffSalaryConfig? salaryConfig;

  _StaffReportRow({
    required this.userId,
    required this.name,
    required this.role,
    required this.shifts,
    required this.hours,
    this.adjustmentMinutes = 0,
    this.isWorkingNow = false,
    this.estimatedPay = 0,
    this.runningPay = 0,
    this.hasSalaryConfig = false,
    this.pendingOtCount = 0,
    this.adjustedShiftCount = 0,
    required this.lateCount,
    this.forgotCount = 0,
    required this.mismatchCount,
    required this.noGpsCount,
    this.shiftRecords = const [],
    this.salaryConfig,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB BÁO CÁO VOUCHER (VOUCHER REPORT)
// ─────────────────────────────────────────────────────────────────────────────
class _VoucherTab extends ConsumerStatefulWidget {
  const _VoucherTab();
  @override
  ConsumerState<_VoucherTab> createState() => _VoucherTabState();
}

class _VoucherTabState extends ConsumerState<_VoucherTab> {
  ReportPeriod _period = ReportPeriod.today;
  DateTime _selectedDay = DateTime.now();
  DateTime _weekStart = _mondayOf(DateTime.now());
  int _navYear = DateTime.now().year;
  int _navMonth = DateTime.now().month;

  bool _loading = true;
  String? _error;

  int _totalOrders = 0;
  double _totalDiscount = 0;
  int _loadRequestId = 0;

  List<_VoucherGroup> _groups = [];

  static DateTime _mondayOf(DateTime d) {
    final m = d.subtract(Duration(days: d.weekday - 1));
    return DateTime(m.year, m.month, m.day);
  }

  String _fmtVnd(double v) => '${NumberFormat('#,###', 'vi_VN').format(v)} đ';

  @override
  void initState() {
    super.initState();
    _load();
  }

  static Future<Map<String, String>> _resolveStaffNames(
    SupabaseClient db,
    String storeId,
    List<String> staffIds,
  ) async {
    final Map<String, String> nameMap = {};
    if (staffIds.isEmpty) return nameMap;

    // 1. staff_members
    try {
      final staffRows = await db
          .from('staff_members')
          .select('id, name')
          .eq('store_id', storeId)
          .inFilter('id', staffIds);
      for (final r in (staffRows as List)) {
        final id = r['id']?.toString();
        final name = r['name']?.toString();
        if (id != null && name != null && name.trim().isNotEmpty) {
          nameMap[id] = name.trim();
        }
      }
    } catch (e) {
      debugPrint('[_VoucherTab] staff_members err: $e');
    }

    // 2. store_members with user_accounts join
    final missingIds1 = staffIds.where((id) => !nameMap.containsKey(id)).toList();
    if (missingIds1.isNotEmpty) {
      try {
        final smRows = await db
            .from('store_members')
            .select('id, user_id, display_name, user_accounts(id, display_name, phone)')
            .eq('store_id', storeId);
        for (final m in (smRows as List)) {
          final mid = m['id']?.toString();
          final uid = m['user_id']?.toString();
          final ua = m['user_accounts'] as Map<String, dynamic>?;
          final dn = ua?['display_name']?.toString() ?? m['display_name']?.toString();
          final ph = ua?['phone']?.toString();
          final resolved = (dn != null && dn.trim().isNotEmpty)
              ? dn.trim()
              : (ph != null && ph.trim().isNotEmpty ? 'NV ($ph)' : null);
          if (resolved != null) {
            if (mid != null && missingIds1.contains(mid)) nameMap[mid] = resolved;
            if (uid != null && missingIds1.contains(uid)) nameMap[uid] = resolved;
          }
        }
      } catch (e) {
        debugPrint('[_VoucherTab] store_members err: $e');
      }
    }

    // 3. user_accounts direct lookup
    final missingIds2 = staffIds.where((id) => !nameMap.containsKey(id)).toList();
    if (missingIds2.isNotEmpty) {
      try {
        final uaRows = await db
            .from('user_accounts')
            .select('id, display_name, phone')
            .inFilter('id', missingIds2);
        for (final u in (uaRows as List)) {
          final id = u['id']?.toString();
          final dn = u['display_name']?.toString();
          final ph = u['phone']?.toString();
          if (id != null) {
            if (dn != null && dn.trim().isNotEmpty) {
              nameMap[id] = dn.trim();
            } else if (ph != null && ph.trim().isNotEmpty) {
              nameMap[id] = 'NV ($ph)';
            }
          }
        }
      } catch (e) {
        debugPrint('[_VoucherTab] user_accounts err: $e');
      }
    }

    return nameMap;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final requestId = ++_loadRequestId;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) {
        if (mounted && requestId == _loadRequestId) setState(() => _loading = false);
        return;
      }

      final db = Supabase.instance.client;

      // Lấy danh sách hóa đơn có giảm giá trong khoảng thời gian lọc chuẩn UTC
      final (from, to) = _period.rangeFor(
        weekStart: _weekStart,
        navYear: _navYear,
        navMonth: _navMonth,
        selectedDay: _selectedDay,
      );
      final start = DateTime.fromMillisecondsSinceEpoch(from).toUtc().toIso8601String();
      final end = DateTime.fromMillisecondsSinceEpoch(to).toUtc().toIso8601String();

      List ordersRes = [];
      List settlementsRes = [];

      // Query song song an toàn, bắt lỗi độc lập (nếu role bị chặn RLS settlements thì POS vẫn hiển thị)
      await Future.wait([
        (() async {
          try {
            final res = await db
                .from('orders')
                .select('id, order_number, discount, note, created_at, staff_id, waiter_id')
                .eq('store_id', storeId)
                .gte('created_at', start)
                .lt('created_at', end)
                .gt('discount', 0);
            ordersRes = res as List;
          } catch (e) {
            debugPrint('[_VoucherTab] orders query error: $e');
          }
        })(),
        (() async {
          try {
            final res = await db
                .from('payment_settlements')
                .select('id, session_id, coupon_code, coupon_discount, discount, cashier_staff_id, created_at')
                .eq('store_id', storeId)
                .gte('created_at', start)
                .lt('created_at', end)
                .not('coupon_code', 'is', null);
            settlementsRes = res as List;
          } catch (e) {
            debugPrint('[_VoucherTab] settlements query error: $e');
          }
        })(),
      ]);

      if (!mounted || requestId != _loadRequestId) return;

      // Lấy thông tin phiên bàn (ban_sessions) và bàn ăn (ban_dining_tables) cho settlements
      final sessionIds = settlementsRes
          .map((s) => s['session_id']?.toString())
          .whereType<String>()
          .where((id) => id.trim().isNotEmpty)
          .toSet()
          .toList();

      final Map<String, Map<String, dynamic>> sessionMap = {};
      final Map<String, String> tableMap = {};
      final Set<String> linkedOrderIds = {};

      if (sessionIds.isNotEmpty) {
        try {
          final sessions = await db
              .from('ban_sessions')
              .select('id, table_id, waiter_id')
              .eq('store_id', storeId)
              .inFilter('id', sessionIds);
          for (final s in (sessions as List)) {
            final sid = s['id']?.toString();
            if (sid != null && sid.isNotEmpty) {
              sessionMap[sid] = Map<String, dynamic>.from(s);
            }
          }

          final tableIds = sessions
              .map((s) => s['table_id']?.toString())
              .whereType<String>()
              .where((id) => id.trim().isNotEmpty)
              .toSet()
              .toList();

          if (tableIds.isNotEmpty) {
            final tables = await db
                .from('ban_dining_tables')
                .select('id, name, label')
                .eq('store_id', storeId)
                .inFilter('id', tableIds);
            for (final t in (tables as List)) {
              final id = t['id']?.toString();
              final name = t['name']?.toString().trim();
              final label = t['label']?.toString().trim();
              final display = (name != null && name.isNotEmpty)
                  ? name
                  : ((label != null && label.isNotEmpty) ? label : 'Bàn');
              if (id != null && id.isNotEmpty) tableMap[id] = display;
            }
          }

          // Ghi nhận ban_session_orders để tránh đếm trùng nếu đơn đã chốt qua bàn
          final bsoRes = await db
              .from('ban_session_orders')
              .select('session_id, order_id')
              .inFilter('session_id', sessionIds);
          for (final r in (bsoRes as List)) {
            final oid = r['order_id']?.toString();
            if (oid != null && oid.isNotEmpty) linkedOrderIds.add(oid);
          }
        } catch (e) {
          debugPrint('[_VoucherTab] sessions/tables error: $e');
        }
      }

      if (!mounted || requestId != _loadRequestId) return;

      // Thu thập toàn bộ ID nhân viên để resolve tên hàng loạt
      final allStaffIds = <String>{
        for (final o in ordersRes) ...[
          if (o['staff_id'] != null) o['staff_id'].toString(),
          if (o['waiter_id'] != null) o['waiter_id'].toString(),
        ],
        for (final s in settlementsRes)
          if (s['cashier_staff_id'] != null) s['cashier_staff_id'].toString(),
        for (final ses in sessionMap.values)
          if (ses['waiter_id'] != null) ses['waiter_id'].toString(),
      }.where((id) => id.trim().isNotEmpty).toList();

      final staffNameMap = await _resolveStaffNames(db, storeId, allStaffIds);

      if (!mounted || requestId != _loadRequestId) return;

      String resolveStaff(String? primaryId, [String? secondaryId, String fallback = 'Thu ngân']) {
        if (primaryId != null && staffNameMap.containsKey(primaryId) && staffNameMap[primaryId]!.isNotEmpty) {
          return staffNameMap[primaryId]!;
        }
        if (secondaryId != null && staffNameMap.containsKey(secondaryId) && staffNameMap[secondaryId]!.isNotEmpty) {
          return staffNameMap[secondaryId]!;
        }
        final id = (primaryId != null && primaryId.isNotEmpty)
            ? primaryId
            : ((secondaryId != null && secondaryId.isNotEmpty) ? secondaryId : null);
        if (id != null) {
          final short = id.length >= 4 ? id.substring(id.length - 4).toUpperCase() : id;
          return 'NV-$short';
        }
        return fallback;
      }

      final voucherRegex = RegExp(r'\[Voucher:\s*([^\]]+)\]', caseSensitive: false);
      final altVoucherRegex = RegExp(r'(?:Voucher|Mã giảm giá|Coupon):\s*([A-Za-z0-9_-]+)', caseSensitive: false);

      int totalOrders = 0;
      double totalDiscount = 0;
      final Map<String, List<_VoucherUseRow>> tempGroups = {};
      final Set<String> processedSettleIds = {};

      // 1. Xử lý dữ liệu bàn ăn (payment_settlements)
      for (final s in settlementsRes) {
        final rawCode = s['coupon_code']?.toString();
        if (rawCode == null || rawCode.trim().isEmpty) continue;
        final code = rawCode.trim().toUpperCase();

        final double discount = (s['coupon_discount'] as num?)?.toDouble() ??
            (s['discount'] as num?)?.toDouble() ??
            0;
        if (discount <= 0) continue;

        final sId = s['id']?.toString() ?? '';
        if (sId.isEmpty) continue;
        processedSettleIds.add(sId);

        final sessionId = s['session_id']?.toString();
        final session = sessionId != null ? sessionMap[sessionId] : null;
        final tableId = session?['table_id']?.toString();
        final tableName = tableId != null ? tableMap[tableId] : null;

        final createdAt = DateTime.tryParse(s['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now();
        final cashierName = resolveStaff(
          s['cashier_staff_id']?.toString(),
          session?['waiter_id']?.toString(),
          'Thu ngân bàn',
        );

        final shortSId = sId.length >= 6 ? sId.substring(0, 6).toUpperCase() : sId.toUpperCase();
        final orderNumber = tableName != null
            ? '$tableName (QRT-$shortSId)'
            : 'QRT-$shortSId';

        totalOrders++;
        totalDiscount += discount;

        final group = tempGroups.putIfAbsent(code, () => []);
        group.add(_VoucherUseRow(
          orderId: sId,
          orderNumber: orderNumber,
          createdAt: createdAt,
          discount: discount,
          cashierName: cashierName,
          tableName: tableName,
        ));
      }

      // 2. Xử lý dữ liệu đơn POS/bán nhanh (orders)
      for (final o in ordersRes) {
        final oId = o['id']?.toString() ?? '';
        if (oId.isEmpty) continue;
        // Tránh ghi nhận trùng lặp nếu đơn đã nằm trong session bàn đã thanh toán
        if (linkedOrderIds.contains(oId) || processedSettleIds.contains(oId)) {
          continue;
        }

        final note = o['note']?.toString() ?? '';
        String? code;
        final match = voucherRegex.firstMatch(note);
        if (match != null) {
          code = match.group(1)?.trim().toUpperCase();
        } else {
          final altMatch = altVoucherRegex.firstMatch(note);
          if (altMatch != null) {
            code = altMatch.group(1)?.trim().toUpperCase();
          }
        }

        if (code == null || code.isEmpty) continue;

        final double discount = (o['discount'] as num?)?.toDouble() ?? 0;
        if (discount <= 0) continue;

        final orderNumber = o['order_number']?.toString() ??
            (oId.length >= 8 ? oId.substring(0, 8) : oId);
        final createdAt = DateTime.tryParse(o['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now();
        final cashierName = resolveStaff(
          o['staff_id']?.toString(),
          o['waiter_id']?.toString(),
          'Thu ngân',
        );

        totalOrders++;
        totalDiscount += discount;

        final group = tempGroups.putIfAbsent(code, () => []);
        group.add(_VoucherUseRow(
          orderId: oId,
          orderNumber: orderNumber,
          createdAt: createdAt,
          discount: discount,
          cashierName: cashierName,
        ));
      }

      final List<_VoucherGroup> groups = [];
      tempGroups.forEach((code, rows) {
        // Sắp xếp các đơn dùng voucher mới nhất lên trước
        rows.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        final double sum = rows.fold(0, (s, r) => s + r.discount);
        groups.add(_VoucherGroup(
          code: code,
          usageCount: rows.length,
          totalDiscount: sum,
          rows: rows,
        ));
      });

      // Sắp xếp theo tổng tiền giảm dần
      groups.sort((a, b) => b.totalDiscount.compareTo(a.totalDiscount));

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _groups = groups;
          _totalOrders = totalOrders;
          _totalDiscount = totalDiscount;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDay(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx, initialDate: _selectedDay,
      firstDate: DateTime(now.year - 2), lastDate: now,
      helpText: 'Chọn ngày muốn xem',
      builder: (c, child) => Theme(data: Theme.of(c).copyWith(
        colorScheme: const ColorScheme.light(primary: _kNavy)), child: child!),
    );
    if (picked != null && mounted) { setState(() => _selectedDay = picked); _load(); }
  }

  Future<void> _pickWeek(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: _weekStart,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tuần muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _weekStart = _mondayOf(picked));
      _load();
    }
  }

  Future<void> _pickMonth(BuildContext ctx) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: ctx,
      initialDate: DateTime(_navYear, _navMonth),
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'Chọn tháng muốn xem',
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: _kNavy)),
        child: child!,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _navYear = picked.year;
        _navMonth = picked.month;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 80),
      children: [
        _PeriodPills(
          current: _period,
          onChanged: (p) {
            setState(() => _period = p);
            _load();
          },
        ),
        if (_period == ReportPeriod.today) ...[
          const SizedBox(height: 8),
          _ReportNavBar.day(
            date: _selectedDay,
            canGoNext: DateTime(_selectedDay.year, _selectedDay.month, _selectedDay.day)
                .isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)),
            onPrev: () { setState(() => _selectedDay = _selectedDay.subtract(const Duration(days: 1))); _load(); },
            onNext: () { setState(() => _selectedDay = _selectedDay.add(const Duration(days: 1))); _load(); },
            onPick: () => _pickDay(context),
          ),
        ],
        if (_period == ReportPeriod.week) ...[
          const SizedBox(height: 8),
          _ReportNavBar.week(
            weekStart: _weekStart,
            canGoNext: _weekStart.add(const Duration(days: 7)).isBefore(
              DateTime.now().add(const Duration(days: 1)),
            ),
            onPrev: () {
              setState(() => _weekStart = _weekStart.subtract(const Duration(days: 7)));
              _load();
            },
            onNext: () {
              setState(() => _weekStart = _weekStart.add(const Duration(days: 7)));
              _load();
            },
            onPick: () => _pickWeek(context),
          ),
        ],
        if (_period == ReportPeriod.month) ...[
          const SizedBox(height: 8),
          _ReportNavBar.month(
            year: _navYear,
            month: _navMonth,
            canGoNext: !(_navYear == DateTime.now().year && _navMonth == DateTime.now().month),
            onPrev: () {
              setState(() {
                if (_navMonth == 1) {
                  _navYear--;
                  _navMonth = 12;
                } else {
                  _navMonth--;
                }
              });
              _load();
            },
            onNext: () {
              setState(() {
                if (_navMonth == 12) {
                  _navYear++;
                  _navMonth = 1;
                } else {
                  _navMonth++;
                }
              });
              _load();
            },
            onPick: () => _pickMonth(context),
          ),
        ],
        const SizedBox(height: 16),
        _buildSummaryCards(),
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator(color: _kNavy)),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('Lỗi: $_error', style: const TextStyle(color: _kRed))),
          )
        else
          _buildVoucherGroupsList(),
      ],
    );
  }

  Widget _buildSummaryCards() {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE8E2DA)),
            ),
            child: Row(
              children: [
                const Icon(Icons.local_offer_rounded, color: _kOrange, size: 24),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Tổng đơn áp mã', style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kMuted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text('$_totalOrders đơn', style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w900, color: _kNavy)),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE8E2DA)),
            ),
            child: Row(
              children: [
                const Icon(Icons.monetization_on_rounded, color: _kGreen, size: 24),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Tổng tiền giảm', style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kMuted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(_fmtVnd(_totalDiscount), style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w900, color: _kGreen)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVoucherGroupsList() {
    if (_groups.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text('Không có dữ liệu sử dụng voucher trong kỳ.', style: GoogleFonts.plusJakartaSans(fontSize: 13, color: _kMuted)),
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _groups.length,
      itemBuilder: (context, idx) {
        final g = _groups[idx];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE8E2DA)),
          ),
          child: ExpansionTile(
            title: Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: _kOrange.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      g.code,
                      style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w900, color: _kOrange),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${g.usageCount} lượt dùng',
                  style: GoogleFonts.plusJakartaSans(fontSize: 12, color: _kMuted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            trailing: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                _fmtVnd(g.totalDiscount),
                style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w900, color: _kRed),
              ),
            ),
            childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            shape: const Border(),
            children: [
              const Divider(color: Color(0xFFE8E2DA)),
              // Header row
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(flex: 4, child: Text('Mã đơn / Bàn', style: GoogleFonts.plusJakartaSans(fontSize: 10, color: _kMuted, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis, maxLines: 1)),
                    Expanded(flex: 3, child: Text('Thời gian', style: GoogleFonts.plusJakartaSans(fontSize: 10, color: _kMuted, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis, maxLines: 1)),
                    Expanded(
                      flex: 2,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text('Giảm giá', style: GoogleFonts.plusJakartaSans(fontSize: 10, color: _kMuted, fontWeight: FontWeight.bold), textAlign: TextAlign.right),
                      ),
                    ),
                    Expanded(flex: 3, child: Text('Nhân viên', style: GoogleFonts.plusJakartaSans(fontSize: 10, color: _kMuted, fontWeight: FontWeight.bold), textAlign: TextAlign.right, overflow: TextOverflow.ellipsis, maxLines: 1)),
                  ],
                ),
              ),
              const Divider(color: Color(0xFFE8E2DA)),
              ...g.rows.map((row) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: InkWell(
                            onTap: () => showOrderDetailDialog(context, row.orderNumber, orderId: row.orderId),
                            borderRadius: BorderRadius.circular(4),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                row.orderNumber,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF1565C0),
                                  decoration: TextDecoration.underline,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              DateFormat('dd/MM HH:mm').format(row.createdAt),
                              style: GoogleFonts.plusJakartaSans(fontSize: 11, color: _kMuted),
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              _fmtVnd(row.discount),
                              style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.bold, color: _kRed),
                              textAlign: TextAlign.right,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 3,
                          child: Text(
                            row.cashierName,
                            style: GoogleFonts.plusJakartaSans(fontSize: 11, fontWeight: FontWeight.bold, color: _kNavyL),
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  )),
            ],
          ),
        );
      },
    );
  }
}

class _VoucherGroup {
  final String code;
  final int usageCount;
  final double totalDiscount;
  final List<_VoucherUseRow> rows;

  _VoucherGroup({
    required this.code,
    required this.usageCount,
    required this.totalDiscount,
    required this.rows,
  });
}

class _VoucherUseRow {
  final String orderId;
  final String orderNumber;
  final DateTime createdAt;
  final double discount;
  final String cashierName;
  final String? tableName;

  _VoucherUseRow({
    required this.orderId,
    required this.orderNumber,
    required this.createdAt,
    required this.discount,
    required this.cashierName,
    this.tableName,
  });
}
