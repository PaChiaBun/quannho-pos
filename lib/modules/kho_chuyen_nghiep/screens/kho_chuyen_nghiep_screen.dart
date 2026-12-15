import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/providers/app_providers.dart'; // navTabProvider
import '../../../core/theme/kho_theme.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import 'ingredient_list_screen.dart';
import 'kho_chuyen_nghiep_dashboard_screen.dart';
import 'kho_chuyen_nghiep_report_screen.dart';
import 'production_order_screen.dart';
import 'recipe_list_screen.dart';
import 'stock_count_history_screen.dart';
import 'stock_count_screen.dart';
import 'stock_transfer_screen.dart';
import 'stock_waste_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// KHO HÀNG CHUYÊN NGHIỆP — Entry Screen v2
// ─────────────────────────────────────────────────────────────────────────────

class KhoProScreen extends ConsumerStatefulWidget {
  const KhoProScreen({super.key});

  @override
  ConsumerState<KhoProScreen> createState() => _KhoProScreenState();
}

class _KhoProScreenState extends ConsumerState<KhoProScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabCtrl;
  int _currentTab = 0;

  static const _tabs = [
    (icon: Icons.dashboard_rounded, label: 'Tổng quan'),
    (icon: Icons.egg_alt_rounded, label: 'Nguyên liệu'),
    (icon: Icons.menu_book_rounded, label: 'Công thức'),
    (icon: Icons.precision_manufacturing_rounded, label: 'Sản xuất'),
    (icon: Icons.bar_chart_rounded, label: 'Báo cáo'),
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: _tabs.length, vsync: this);
    _tabCtrl.addListener(() {
      if (_tabCtrl.indexIsChanging) return;
      if (mounted) setState(() => _currentTab = _tabCtrl.index);
    });
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  void _selectTab(int idx) {
    if (idx < 0 || idx >= _tabs.length) return;
    HapticFeedback.selectionClick();
    _tabCtrl.animateTo(idx);
    setState(() => _currentTab = idx);
  }

  @override
  Widget build(BuildContext context) {
    final mainBody = NestedScrollView(
      headerSliverBuilder: (_, _) => [_buildAppBar()],
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          KhoProDashboardScreen(onOpenTab: _selectTab),
          const IngredientListScreen(),
          const RecipeListScreen(),
          const ProductionOrderScreen(),
          const KhoProReportScreen(),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 700) {
            return Row(
              children: [
                Expanded(flex: 3, child: mainBody),
                SizedBox(
                  width: 280,
                  child: _KhoProRightPanel(
                    currentTab: _currentTab,
                    onSelectTab: _selectTab,
                  ),
                ),
              ],
            );
          }
          return mainBody;
        },
      ),
    );
  }

  Widget _buildAppBar() {
    final perms = ref.watch(khoProPermsProvider);
    return SliverAppBar(
      pinned: true,
      expandedHeight: 110,
      backgroundColor: KhoTheme.navy,
      elevation: 0,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: GestureDetector(
          onTap: () {
            HapticFeedback.lightImpact();
            ref.read(navTabProvider.notifier).goTo(0);
          },
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 15,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
      title: Text(
        'Kho Chuyên Nghiệp',
        style: GoogleFonts.plusJakartaSans(
          color: Colors.white,
          fontSize: 19,
          fontWeight: FontWeight.w900,
          letterSpacing: -0.4,
        ),
      ),
      titleSpacing: 6,
      actions: [
        IconButton(
          tooltip: 'Kiểm kê kho',
          icon: const Icon(Icons.fact_check_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const StockCountScreen()),
          ),
        ),
        IconButton(
          tooltip: 'Ghi hao hụt',
          icon: const Icon(Icons.delete_sweep_rounded, color: Colors.white),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const StockWasteScreen()),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'Tiện ích kho',
          icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
          onSelected: (v) {
            if (v == 'count_history') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const StockCountHistoryScreen(),
                ),
              );
            } else if (v == 'transfer') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const StockTransferScreen(),
                ),
              );
            } else if (v == 'cost_method') {
              showKhoCostMethodDialog(context, ref);
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'count_history',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.history_rounded, size: 20),
                title: Text('Lịch sử kiểm kê'),
              ),
            ),
            const PopupMenuItem(
              value: 'transfer',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.local_shipping_rounded, size: 20),
                title: Text('Chuyển kho chuỗi'),
              ),
            ),
            if (perms.canViewCost)
              const PopupMenuItem(
                value: 'cost_method',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.calculate_rounded, size: 20),
                  title: Text('Phương pháp giá vốn'),
                ),
              ),
          ],
        ),
        const SizedBox(width: 2),
      ],
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.pin,
        background: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [KhoTheme.navy, KhoTheme.navyLight],
            ),
          ),
          alignment: Alignment.bottomLeft,
          padding: const EdgeInsets.fromLTRB(72, 0, 20, 14),
          child: Text(
            'Định lượng, đối soát & giá vốn nhà hàng',
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white54,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(44),
        child: Container(
          color: KhoTheme.navy,
          child: TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white38,
            indicatorColor: const Color(0xFFE85D20),
            indicatorWeight: 3,
            labelPadding: const EdgeInsets.symmetric(horizontal: 14),
            padding: EdgeInsets.zero,
            tabs: _tabs
                .map(
                  (t) => Tab(
                    height: 44,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(t.icon, size: 15),
                        const SizedBox(width: 5),
                        Text(
                          t.label,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLET / PC RIGHT PANEL — Interactive Navigation + Quick Actions + Live Alerts
// ─────────────────────────────────────────────────────────────────────────────
class _KhoProRightPanel extends ConsumerWidget {
  final int currentTab;
  final ValueChanged<int> onSelectTab;

  const _KhoProRightPanel({
    required this.currentTab,
    required this.onSelectTab,
  });

  static const _tabInfo = [
    (
      icon: Icons.dashboard_rounded,
      title: 'Tổng quan',
      desc: 'Cảnh báo HSD, đặt hàng & SX',
    ),
    (
      icon: Icons.egg_alt_rounded,
      title: 'Nguyên liệu',
      desc: 'Thẻ kho, nhập nhanh & Par Level',
    ),
    (
      icon: Icons.menu_book_rounded,
      title: 'Công thức',
      desc: 'Định lượng, SOP & size/extra',
    ),
    (
      icon: Icons.precision_manufacturing_rounded,
      title: 'Sản xuất',
      desc: 'Mẻ sơ chế, Prep List & HSD',
    ),
    (
      icon: Icons.bar_chart_rounded,
      title: 'Báo cáo',
      desc: 'Đối soát hao hụt & BCG thực đơn',
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perms       = ref.watch(khoProPermsProvider);
    final costMethod  = ref.watch(khoCostMethodProvider).value ?? 'latest';
    final reorderCnt  = ref.watch(reorderSuggestionsProvider).value?.length ?? 0;
    final expiringCnt = ref.watch(expiringBatchesProvider).value?.length ?? 0;
    final unlinkedCnt = ref.watch(unlinkedPosProductsProvider).length;

    return Container(
      color: const Color(0xFFF5F0EA),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 80),
        children: [
          // ── Điều hướng nhanh (interactive) ────────────────────────────
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: KhoTheme.navy.withValues(alpha: 0.07),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.precision_manufacturing_rounded,
                        size: 16,
                        color: KhoTheme.navy,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Kho Chuyên Nghiệp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: KhoTheme.navy,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: List.generate(_tabInfo.length, (i) {
                      final t = _tabInfo[i];
                      final isActive = i == currentTab;
                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () => onSelectTab(i),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? KhoTheme.navy.withValues(alpha: 0.09)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  t.icon,
                                  size: 16,
                                  color: isActive
                                      ? KhoTheme.navy
                                      : const Color(0xFF9E9085),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        t.title,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: isActive
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          color: isActive
                                              ? KhoTheme.navy
                                              : const Color(0xFF1A1207),
                                        ),
                                      ),
                                      Text(
                                        t.desc,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 10,
                                          color: const Color(0xFF9E9085),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isActive)
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: const BoxDecoration(
                                      color: KhoTheme.navy,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // ── Thao tác nhanh ────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: KhoTheme.navy.withValues(alpha: 0.06),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Thao tác nhanh',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: KhoTheme.navy,
                  ),
                ),
                const SizedBox(height: 8),
                _QuickBtn(
                  icon: Icons.fact_check_rounded,
                  color: KhoTheme.navy,
                  label: 'Kiểm kê kho',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StockCountScreen(),
                    ),
                  ),
                ),
                _QuickBtn(
                  icon: Icons.delete_sweep_rounded,
                  color: KhoTheme.red,
                  label: 'Ghi hao hụt / Huỷ',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StockWasteScreen(),
                    ),
                  ),
                ),
                _QuickBtn(
                  icon: Icons.history_rounded,
                  color: KhoTheme.violet,
                  label: 'Lịch sử kiểm kê',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StockCountHistoryScreen(),
                    ),
                  ),
                ),
                _QuickBtn(
                  icon: Icons.local_shipping_rounded,
                  color: KhoTheme.green,
                  label: 'Chuyển kho chuỗi',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const StockTransferScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // ── Tín hiệu cần chú ý ────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: KhoTheme.navy.withValues(alpha: 0.06),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tình trạng kho',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: KhoTheme.navy,
                  ),
                ),
                const SizedBox(height: 8),
                _AlertRow(
                  label: 'Cần đặt hàng',
                  count: reorderCnt,
                  color: reorderCnt > 0 ? KhoTheme.red : KhoTheme.green,
                  onTap: () => onSelectTab(0),
                ),
                _AlertRow(
                  label: 'Lô sắp hết hạn (HSD)',
                  count: expiringCnt,
                  color: expiringCnt > 0 ? KhoTheme.amber : KhoTheme.green,
                  onTap: () => onSelectTab(0),
                ),
                _AlertRow(
                  label: 'Món POS chưa có CT',
                  count: unlinkedCnt,
                  color: unlinkedCnt > 0 ? KhoTheme.violet : KhoTheme.green,
                  onTap: () => onSelectTab(2),
                ),
                if (perms.canViewCost) ...[
                  const Divider(height: 16),
                  InkWell(
                    onTap: () => showKhoCostMethodDialog(context, ref),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.calculate_rounded,
                            size: 15,
                            color: KhoTheme.violet,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              costMethod == 'wac'
                                  ? 'Giá vốn: WAC'
                                  : 'Giá vốn: Gần nhất',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: KhoTheme.ink,
                              ),
                            ),
                          ),
                          Text(
                            'Đổi',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: KhoTheme.violet,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _QuickBtn({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 15, color: color),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: KhoTheme.ink,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  size: 16, color: KhoTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlertRow extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final VoidCallback onTap;

  const _AlertRow({
    required this.label,
    required this.count,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5,
                  color: KhoTheme.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$count',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
