import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// KHO PRO REPORT SCREEN v2 — Đối soát Food Cost, Menu Engineering (BCG),
// Tiêu thụ nguyên liệu & Sản lượng sản xuất
// ─────────────────────────────────────────────────────────────────────────────

class KhoProReportScreen extends ConsumerStatefulWidget {
  const KhoProReportScreen({super.key});

  @override
  ConsumerState<KhoProReportScreen> createState() => _KhoProReportScreenState();
}

class _KhoProReportScreenState extends ConsumerState<KhoProReportScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  DateTime _from = DateTime.now().subtract(const Duration(days: 7));
  DateTime _to = DateTime.now();
  int? _quickRange = 7; // null = custom

  static const _tabs = [
    'Đối soát & FC',
    'Thực đơn (BCG)',
    'Tiêu thụ',
    'Sản lượng',
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: _tabs.length, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final perms = ref.watch(khoProPermsProvider);

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      body: Column(children: [
        // ── Date range selector (gọn, cuộn ngang không tràn trên màn hẹp) ──
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          color: KhoTheme.bg,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              _DateChip(
                label: 'Từ',
                date: _from,
                onTap: () => _pickDate(true),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text('→', style: TextStyle(color: KhoTheme.muted)),
              ),
              _DateChip(
                label: 'Đến',
                date: _to,
                onTap: () => _pickDate(false),
              ),
              const SizedBox(width: 8),
              _QuickChip('7 ngày', 7, () => setState(() {
                _quickRange = 7;
                _from = DateTime.now().subtract(const Duration(days: 7));
                _to = DateTime.now();
              })),
              const SizedBox(width: 6),
              _QuickChip('30 ngày', 30, () => setState(() {
                _quickRange = 30;
                _from = DateTime.now().subtract(const Duration(days: 30));
                _to = DateTime.now();
              })),
            ]),
          ),
        ),
        // ── Tabs ──────────────────────────────────────────────────────────
        Container(
          color: KhoTheme.bg,
          child: TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: KhoTheme.violet,
            unselectedLabelColor: KhoTheme.muted,
            indicatorColor: KhoTheme.violet,
            indicatorWeight: 2.5,
            tabs: _tabs
                .map((t) => Tab(
                      child: Text(
                        t,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
        // ── Tab views ─────────────────────────────────────────────────────
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              if (perms.canViewCost)
                _VarianceFoodCostTab(from: _from, to: _to)
              else
                const _CostLockedView(),
              if (perms.canViewCost)
                _MenuEngineeringTab(from: _from, to: _to)
              else
                const _CostLockedView(),
              _ConsumptionTab(
                from: _from,
                to: _to,
                canViewCost: perms.canViewCost,
              ),
              _ProductionTab(from: _from, to: _to),
            ],
          ),
        ),
      ]),
    );
  }

  Future<void> _pickDate(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isFrom ? _from : _to,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _from = picked;
        } else {
          _to = picked;
        }
        _quickRange = null;
      });
    }
  }

  Widget _QuickChip(String label, int days, VoidCallback onTap) {
    final isSelected = _quickRange == days;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? KhoTheme.violet
              : KhoTheme.violet.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected
                ? KhoTheme.violet
                : KhoTheme.violet.withValues(alpha: 0.25),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: isSelected ? Colors.white : KhoTheme.violet,
          ),
        ),
      ),
    );
  }
}

class _DateChip extends StatelessWidget {
  final String label;
  final DateTime date;
  final VoidCallback onTap;
  const _DateChip({required this.label, required this.date, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: KhoTheme.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: KhoTheme.border),
          ),
          child: Text(
            '$label ${date.day}/${date.month}',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: KhoTheme.navy,
            ),
          ),
        ),
      );
}

class _CostLockedView extends StatelessWidget {
  const _CostLockedView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: KhoTheme.navy.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.lock_outline_rounded,
                size: 32,
                color: KhoTheme.navy,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Giá vốn & Food Cost đang được bảo vệ',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: KhoTheme.navy,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Chỉ Chủ quán, Quản lý hoặc vai trò được cấp quyền "Xem giá vốn & Food Cost" mới xem được báo cáo này.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5,
                color: KhoTheme.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── TAB 1: FOOD COST & ĐỐI SOÁT (LÝ THUYẾT VS THỰC TẾ + HAO HỤT) ──────────────
class _VarianceFoodCostTab extends ConsumerWidget {
  final DateTime from;
  final DateTime to;
  const _VarianceFoodCostTab({required this.from, required this.to});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(khoProRepositoryProvider);
    final toExclusive = DateTime(to.year, to.month, to.day + 1);

    return FutureBuilder(
      key: ValueKey('variance-${from.toIso8601String()}-${to.toIso8601String()}'),
      future: (
        repo.fetchVarianceReport(from: from, to: to),
        repo.getFoodCostByDate(
          from: DateTime(from.year, from.month, from.day),
          to: toExclusive,
        ),
      ).wait,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return const Center(
            child: _EmptyReport(
              label: 'Chưa tải được báo cáo đối soát, chọn lại ngày để thử lại',
            ),
          );
        }

        final report = snap.data?.$1 ?? VarianceReportModel.empty;
        final production = snap.data?.$2 ?? const <String, double>{};

        final fcHealthColor = report.actualFoodCostPct <= 0
            ? const Color(0xFF94A3B8)
            : report.actualFoodCostPct <= 35
                ? const Color(0xFF4ADE80)
                : report.actualFoodCostPct <= 42
                    ? const Color(0xFFFBBF24)
                    : const Color(0xFFF87171);

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 600;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
              children: [
                // ── Hero Card: Lý thuyết vs Thực tế & % Food Cost ────────
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [KhoTheme.navy, KhoTheme.navyLight],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.analytics_rounded,
                            color: Color(0xFF4ADE80),
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'ĐỐI SOÁT GIÁ VỐN F&B',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Colors.white70,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          if (report.revenue > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: fcHealthColor.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: fcHealthColor.withValues(alpha: 0.55),
                                ),
                              ),
                              child: Text(
                                'FC thực tế ${report.actualFoodCostPct.toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: fcHealthColor,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (isWide)
                        Row(
                          children: [
                            Expanded(
                              child: _StatItem(
                                label: 'Doanh thu kỳ',
                                value: fmtMoney(report.revenue),
                              ),
                            ),
                            Expanded(
                              child: _StatItem(
                                label: 'Giá vốn lý thuyết',
                                value: fmtMoney(report.theoreticalCogs),
                                sub: report.revenue > 0
                                    ? '${report.theoreticalFoodCostPct.toStringAsFixed(1)}% DT'
                                    : null,
                              ),
                            ),
                            Expanded(
                              child: _StatItem(
                                label: 'Hao hụt + Lệch kho',
                                value: fmtMoney(report.totalVarianceGap),
                                valueColor: report.totalVarianceGap > 0
                                    ? const Color(0xFFFCA5A5)
                                    : const Color(0xFF86EFAC),
                                sub: report.revenue > 0
                                    ? '${report.variancePctPoints >= 0 ? '+' : ''}${report.variancePctPoints.toStringAsFixed(1)} điểm %'
                                    : null,
                              ),
                            ),
                            Expanded(
                              child: _StatItem(
                                label: 'Giá vốn thực tế ước tính',
                                value: fmtMoney(report.actualCogsEst),
                                valueColor: fcHealthColor,
                              ),
                            ),
                          ],
                        )
                      else ...[
                        Row(
                          children: [
                            Expanded(
                              child: _StatItem(
                                label: 'Doanh thu kỳ',
                                value: fmtMoney(report.revenue),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _StatItem(
                                label: 'Giá vốn lý thuyết',
                                value: fmtMoney(report.theoreticalCogs),
                                sub: report.revenue > 0
                                    ? '${report.theoreticalFoodCostPct.toStringAsFixed(1)}% DT'
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _StatItem(
                                label: 'Hao hụt + Lệch kho',
                                value: fmtMoney(report.totalVarianceGap),
                                valueColor: report.totalVarianceGap > 0
                                    ? const Color(0xFFFCA5A5)
                                    : const Color(0xFF86EFAC),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _StatItem(
                                label: 'Giá vốn thực tế',
                                value: fmtMoney(report.actualCogsEst),
                                valueColor: fcHealthColor,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Công thức: Thực tế = Lý thuyết (bán theo công thức/món) + Hao hụt khai báo + Thiếu kiểm kê − Thừa kiểm kê. Ngưỡng F&B tham khảo: 25%–35%.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: KhoTheme.muted,
                  ),
                ),

                // ── 3 thẻ tách bạch: Hao hụt | Thiếu kiểm kê | Thừa kiểm kê
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _KpiMini(
                        label: 'Hao hụt khai báo',
                        value: fmtMoney(report.wasteTotal),
                        color: KhoTheme.amber,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _KpiMini(
                        label: 'Thiếu kiểm kê',
                        value: fmtMoney(report.countShortageValue),
                        color: KhoTheme.red,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _KpiMini(
                        label: 'Thừa kiểm kê',
                        value: fmtMoney(report.countSurplusValue),
                        color: KhoTheme.green,
                        compact: true,
                      ),
                    ),
                  ],
                ),

                // ── Hao hụt theo 5 lý do ─────────────────────────────────
                if (report.wasteByReason.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _SectionTitle('Hao hụt theo nguyên nhân'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: report.wasteByReason.map((w) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: KhoTheme.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${reasonLabel(w.reason)} (${w.count})',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: KhoTheme.muted,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              fmtMoney(w.totalValue),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w900,
                                color: KhoTheme.red,
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ],

                // ── Top nguyên liệu thất thoát / chênh lệch ──────────────
                if (report.topVarianceItems.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _SectionTitle('Top nguyên liệu hao hụt & lệch kiểm kê'),
                  const SizedBox(height: 8),
                  for (final item in report.topVarianceItems)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: KhoTheme.card,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: KhoTheme.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.productName,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: KhoTheme.ink,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 2,
                                  children: [
                                    if (item.wasteQty > 0)
                                      Text(
                                        'Hao hụt: ${fmtStock(item.wasteQty, item.unit, conversionRate: item.conversionRate, conversionUnit: item.conversionUnit)} (${fmtMoney(item.wasteValue)})',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11,
                                          color: KhoTheme.amber,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    if (item.countDiffQty != 0)
                                      Text(
                                        'Kiểm kê: ${fmtStockDelta(item.countDiffQty, item.unit, conversionRate: item.conversionRate, conversionUnit: item.conversionUnit)} (${item.countDiffValue >= 0 ? '+' : '-'}${fmtMoney(item.countDiffValue.abs())})',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11,
                                          color: item.countDiffQty < 0
                                              ? KhoTheme.red
                                              : KhoTheme.green,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            item.totalLossValue > 0
                                ? '-${fmtMoney(item.totalLossValue)}'
                                : '+${fmtMoney(item.countDiffValue.abs())}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                              color: item.totalLossValue > 0
                                  ? KhoTheme.red
                                  : KhoTheme.green,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],

                // ── Giá vốn & Food Cost theo ngày ────────────────────────
                const SizedBox(height: 16),
                _SectionTitle('Giá vốn & % Food Cost theo ngày'),
                const SizedBox(height: 8),
                if (report.dailySeries.isEmpty)
                  const _EmptyReport(
                    label: 'Chưa có dữ liệu bán hàng / trừ kho trong kỳ này',
                  )
                else
                  for (final d in report.dailySeries)
                    Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: KhoTheme.card,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: KhoTheme.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  khoReportDayLabel(d.day),
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: KhoTheme.ink,
                                  ),
                                ),
                                Text(
                                  'DT ${fmtMoney(d.revenue)}'
                                  '${d.wasteValue > 0 ? ' · Hao hụt ${fmtMoney(d.wasteValue)}' : ''}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11,
                                    color: KhoTheme.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                fmtMoney(d.theoreticalCogs),
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: KhoTheme.violet,
                                ),
                              ),
                              if (d.revenue > 0)
                                Text(
                                  'FC ${d.foodCostPct.toStringAsFixed(1)}%',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: d.foodCostPct <= 35
                                        ? KhoTheme.green
                                        : d.foodCostPct <= 42
                                            ? KhoTheme.amber
                                            : KhoTheme.red,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),

                if (production.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _SectionTitle('Lệnh sản xuất theo ngày (tính riêng, không cộng trùng)'),
                  const SizedBox(height: 8),
                  for (final e in production.entries.toList()
                    ..sort((a, b) => b.key.compareTo(a.key)))
                    _DayCostRow(date: e.key, cost: e.value),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

// ── TAB 2: MENU ENGINEERING (MA TRẬN 4 NHÓM F&B) ─────────────────────────────
class _MenuEngineeringTab extends ConsumerStatefulWidget {
  final DateTime from;
  final DateTime to;
  const _MenuEngineeringTab({required this.from, required this.to});

  @override
  ConsumerState<_MenuEngineeringTab> createState() => _MenuEngineeringTabState();
}

class _MenuEngineeringTabState extends ConsumerState<_MenuEngineeringTab> {
  MenuEngineeringGroup? _selectedGroup;

  static ({Color color, IconData icon, String title, String sub}) _groupStyle(
    MenuEngineeringGroup g,
  ) =>
      switch (g) {
        MenuEngineeringGroup.star => (
            color: KhoTheme.green,
            icon: Icons.star_rounded,
            title: 'Ngôi sao',
            sub: 'Bán chạy · Lãi cao',
          ),
        MenuEngineeringGroup.plowhorse => (
            color: const Color(0xFF0284C7),
            icon: Icons.trending_up_rounded,
            title: 'Bò sữa',
            sub: 'Bán chạy · Lãi thấp',
          ),
        MenuEngineeringGroup.puzzle => (
            color: KhoTheme.amber,
            icon: Icons.lightbulb_rounded,
            title: 'Dấu hỏi',
            sub: 'Bán chậm · Lãi cao',
          ),
        MenuEngineeringGroup.dog => (
            color: KhoTheme.red,
            icon: Icons.flag_rounded,
            title: 'Cần xem lại',
            sub: 'Bán chậm · Lãi thấp',
          ),
      };

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(khoProRepositoryProvider);
    return FutureBuilder<MenuEngineeringReport>(
      key: ValueKey('bcg-${widget.from.toIso8601String()}-${widget.to.toIso8601String()}'),
      future: repo.fetchMenuEngineering(from: widget.from, to: widget.to),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final report = snap.data ?? MenuEngineeringReport.empty;
        if (report.items.isEmpty) {
          return const Center(
            child: _EmptyReport(
              label: 'Chưa có dữ liệu bán hàng trong kỳ để phân tích thực đơn',
            ),
          );
        }

        final shown = _selectedGroup == null
            ? report.items
            : report.items.where((i) => i.group == _selectedGroup).toList();

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 600;
            final cards = [
              for (final g in MenuEngineeringGroup.values)
                _buildQuadrantChip(g, report.countBy(g)),
            ];
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
              children: [
                if (isWide)
                  Row(
                    children: [
                      for (int i = 0; i < cards.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: cards[i]),
                      ],
                    ],
                  )
                else
                  Column(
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
                  ),
                const SizedBox(height: 8),
                Text(
                  'Ngưỡng so sánh kỳ này: bán ≥ ${fmtQty(report.popularityThreshold, maxDecimals: 1)} phần & lãi/món ≥ ${fmtMoney(report.marginThreshold)} (tính trên các món có giá vốn). Chạm nhóm để lọc.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: KhoTheme.muted,
                  ),
                ),
                if (report.items.any((e) => e.unitCost <= 0)) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: KhoTheme.amber.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: KhoTheme.amber.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: KhoTheme.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Có ${report.items.where((e) => e.unitCost <= 0).length} món bán ra chưa có công thức / giá vốn — tạo công thức hoặc nhập giá vốn để phân tích lãi chính xác.',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: KhoTheme.ink,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                for (final item in shown) _buildItemCard(item),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildQuadrantChip(MenuEngineeringGroup g, int count) {
    final st = _groupStyle(g);
    final selected = _selectedGroup == g;
    return GestureDetector(
      onTap: () => setState(() => _selectedGroup = selected ? null : g),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? st.color.withValues(alpha: 0.14) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? st.color : KhoTheme.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: st.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(st.icon, size: 17, color: st.color),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$count ${st.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: st.color,
                    ),
                  ),
                  Text(
                    st.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      color: KhoTheme.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemCard(MenuEngineeringItem item) {
    final st = _groupStyle(item.group);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: KhoTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: KhoTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.productName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: KhoTheme.ink,
                            ),
                          ),
                        ),
                        if (item.unitCost <= 0 || !item.hasRecipe) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: KhoTheme.amber.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              item.unitCost <= 0
                                  ? 'Chưa có giá vốn'
                                  : 'Chưa có CT',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: KhoTheme.amber,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      '${item.category} · Bán ${fmtQty(item.qtySold)} · DT ${fmtMoney(item.revenue)}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        color: KhoTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: st.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(st.icon, size: 13, color: st.color),
                    const SizedBox(width: 4),
                    Text(
                      st.title,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: st.color,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _MiniMetric(
                'Giá vốn',
                item.unitCost > 0 ? fmtMoney(item.unitCost) : '—',
                item.unitCost > 0 ? KhoTheme.violet : KhoTheme.muted,
              ),
              _MiniMetric('Lãi/món', fmtMoney(item.unitMargin), KhoTheme.green),
              _MiniMetric(
                'Food Cost',
                item.unitCost > 0
                    ? '${item.foodCostPct.toStringAsFixed(0)}%'
                    : '—',
                item.unitCost <= 0
                    ? KhoTheme.muted
                    : item.foodCostPct <= 35
                        ? KhoTheme.green
                        : KhoTheme.amber,
              ),
              _MiniMetric('Tổng lãi', fmtMoney(item.totalProfit), KhoTheme.navy),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: st.color.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              item.unitCost <= 0
                  ? 'Chưa có công thức hoặc giá vốn — tạo công thức để tính lãi & Food Cost chính xác.'
                  : item.advice,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: KhoTheme.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _MiniMetric(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                color: KhoTheme.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      );
}

// ── TAB 3: CONSUMPTION TAB ───────────────────────────────────────────────────
class _ConsumptionTab extends ConsumerWidget {
  final DateTime from;
  final DateTime to;
  final bool canViewCost;
  const _ConsumptionTab({
    required this.from,
    required this.to,
    required this.canViewCost,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(khoProRepositoryProvider);
    final daySpan = (to.difference(from).inDays.abs() + 1).clamp(1, 365);
    return FutureBuilder(
      key: ValueKey('consumption-${from.toIso8601String()}-${to.toIso8601String()}'),
      future: (
        repo.getSalesIngredientUsage(
          from: DateTime(from.year, from.month, from.day),
          to: DateTime(to.year, to.month, to.day + 1),
        ),
        repo.getIngredientConsumption(
          from: DateTime(from.year, from.month, from.day),
          to: DateTime(to.year, to.month, to.day + 1),
        ),
      ).wait,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return const Center(
            child: _EmptyReport(
              label: 'Chưa tải được báo cáo, chọn lại ngày để thử lại',
            ),
          );
        }
        final sales = snap.data?.$1.ingredients ?? const <Map<String, dynamic>>[];
        final production = snap.data?.$2 ?? const <Map<String, dynamic>>[];
        if (sales.isEmpty && production.isEmpty) {
          return const Center(
            child: _EmptyReport(label: 'Chưa có tiêu thụ trong kỳ này'),
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
          children: [
            if (sales.isNotEmpty) ...[
              _SectionTitle('Dùng khi bán'),
              const SizedBox(height: 8),
              for (var i = 0; i < sales.length; i++)
                _ConsumptionRow(
                  rank: i + 1,
                  item: sales[i],
                  daySpan: daySpan,
                  canViewCost: canViewCost,
                ),
            ],
            if (production.isNotEmpty) ...[
              if (sales.isNotEmpty) const SizedBox(height: 12),
              _SectionTitle('Dùng cho lệnh sản xuất'),
              const SizedBox(height: 8),
              for (var i = 0; i < production.length; i++)
                _ConsumptionRow(
                  rank: i + 1,
                  item: production[i],
                  daySpan: daySpan,
                  canViewCost: canViewCost,
                ),
            ],
          ],
        );
      },
    );
  }
}

class _ConsumptionRow extends StatelessWidget {
  final int rank;
  final Map<String, dynamic> item;
  final int daySpan;
  final bool canViewCost;
  const _ConsumptionRow({
    required this.rank,
    required this.item,
    required this.daySpan,
    required this.canViewCost,
  });

  @override
  Widget build(BuildContext context) {
    final qty = item['total_qty'] as double;
    final unit = item['unit'] as String? ?? '';
    final convRate = (item['conversion_rate'] as num?) ?? 0;
    final convUnit = item['conversion_unit'] as String? ?? '';
    final perDay = qty / daySpan;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: KhoTheme.card,
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
        border: Border.all(color: KhoTheme.border),
        boxShadow: KhoTheme.subtleShadow,
      ),
      child: Row(children: [
        Text(
          '$rank',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            color: KhoTheme.muted,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item['ingredient_name'] as String? ?? '—',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: KhoTheme.ink,
                ),
              ),
              Text(
                '${fmtStock(qty, unit, conversionRate: convRate, conversionUnit: convUnit, maxDecimals: qty >= 1 ? 1 : 3)}'
                ' · TB ${fmtStock(perDay, unit, conversionRate: convRate, conversionUnit: convUnit, maxDecimals: perDay >= 1 ? 1 : 3)}/ngày',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5,
                  color: KhoTheme.muted,
                ),
              ),
            ],
          ),
        ),
        if (canViewCost)
          Text(
            fmtMoney(item['total_cost'] as double),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: KhoTheme.violet,
            ),
          ),
      ]),
    );
  }
}

// ── TAB 4: PRODUCTION TAB ────────────────────────────────────────────────────
class _ProductionTab extends ConsumerWidget {
  final DateTime from;
  final DateTime to;
  const _ProductionTab({required this.from, required this.to});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FutureBuilder<List<ProductionOrderModel>>(
      key: ValueKey('production-${from.toIso8601String()}-${to.toIso8601String()}'),
      future: ref.read(khoProRepositoryProvider).fetchProductionOrders(
            from: from,
            to: to.add(const Duration(days: 1)),
          ),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final orders = snap.data ?? [];

        if (orders.isEmpty) {
          return const Center(
            child: _EmptyReport(label: 'Chưa có lệnh sản xuất trong kỳ này'),
          );
        }

        final done = orders.where((o) => o.status == 'done').length;
        final inProgress = orders.where((o) => o.status == 'in_progress').length;
        final pending = orders.where((o) => o.status == 'pending').length;
        final cancelled = orders.where((o) => o.status == 'cancelled').length;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 80),
          children: [
            Row(children: [
              Expanded(
                child: _KpiMini(
                  label: 'Tổng lệnh',
                  value: '${orders.length}',
                  color: KhoTheme.navy,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiMini(
                  label: 'Hoàn thành',
                  value: '$done',
                  color: KhoTheme.green,
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: _KpiMini(
                  label: 'Đang làm',
                  value: '$inProgress',
                  color: KhoTheme.violet,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiMini(
                  label: 'Chờ',
                  value: '$pending',
                  color: KhoTheme.amber,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiMini(
                  label: 'Đã hủy / Hoàn tác',
                  value: '$cancelled',
                  color: KhoTheme.muted,
                ),
              ),
            ]),
            const SizedBox(height: 16),
            ...orders.map((o) {
              final statusColor = o.status == 'done'
                  ? KhoTheme.green
                  : o.status == 'in_progress'
                      ? KhoTheme.violet
                      : o.status == 'cancelled'
                          ? KhoTheme.muted
                          : KhoTheme.amber;
              final statusLabel = o.isReversed
                  ? 'Đã hoàn tác'
                  : o.status == 'done'
                      ? 'Hoàn thành'
                      : o.status == 'in_progress'
                          ? 'Đang làm'
                          : o.status == 'cancelled'
                              ? 'Đã hủy'
                              : 'Chờ';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: KhoTheme.card,
                  borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
                  border: Border.all(color: KhoTheme.border),
                ),
                child: Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.recipeName,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: o.status == 'cancelled'
                                ? KhoTheme.muted
                                : KhoTheme.ink,
                            decoration: o.status == 'cancelled'
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        Text(
                          '${fmtQty(o.quantity)} mẻ  ·  ${khoReportDayLabel(o.scheduledDate)}'
                          '${o.actualOutputQty != null ? '  ·  Thực thu ${fmtQty(o.actualOutputQty!)}' : ''}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            color: KhoTheme.muted,
                          ),
                        ),
                        if (o.reverseReason?.isNotEmpty == true)
                          Text(
                            'Hoàn tác: ${o.reverseReason}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: KhoTheme.red,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      statusLabel,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ),
                ]),
              );
            }),
          ],
        );
      },
    );
  }
}

// ── HELPERS ───────────────────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          color: KhoTheme.navy,
        ),
      );
}

class _StatItem extends StatelessWidget {
  final String label, value;
  final String? sub;
  final Color valueColor;
  const _StatItem({
    required this.label,
    required this.value,
    this.sub,
    this.valueColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              color: Colors.white70,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: valueColor,
              ),
            ),
          ),
          if (sub != null)
            Text(
              sub!,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10.5,
                color: Colors.white60,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      );
}

/// "2026-11-02" → "Thứ Hai, 02/11", cùng kiểu đầu trang Báo cáo.
String khoReportDayLabel(String day) {
  final d = DateTime.tryParse(day);
  return d == null ? day : DateFormat('EEEE, dd/MM', 'vi').format(d);
}

class _DayCostRow extends StatelessWidget {
  final String date;
  final double cost;
  const _DayCostRow({required this.date, required this.cost});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: KhoTheme.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: KhoTheme.border),
        ),
        child: Row(children: [
          Text(
            khoReportDayLabel(date),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              color: KhoTheme.muted,
            ),
          ),
          const Spacer(),
          Text(
            fmtMoney(cost),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: KhoTheme.violet,
            ),
          ),
        ]),
      );
}

class _KpiMini extends StatelessWidget {
  final String label, value;
  final Color color;
  final bool compact;
  const _KpiMini({
    required this.label,
    required this.value,
    required this.color,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.all(compact ? 10 : 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: compact ? 15 : 22,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      );
}

class _EmptyReport extends StatelessWidget {
  final String label;
  const _EmptyReport({required this.label});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(
            Icons.bar_chart_rounded,
            size: 56,
            color: KhoTheme.muted.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 12),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              color: KhoTheme.muted,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
        ]),
      );
}
