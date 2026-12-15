import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/stagger.dart';
import '../../kho/providers/kho_providers.dart' show allStockProvider;
import '../../kho/repository/kho_repository.dart' show StockItem;
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// PRODUCTION ORDER SCREEN v2 — Lệnh sản xuất hằng ngày:
// - Nhập Sản lượng thực thu khi bấm Hoàn thành
// - Tổng hợp NL xuất bếp hôm nay cho toàn bộ lệnh Chờ / Đang làm
// - Hoàn tác lệnh SX đã hoàn thành (Quản lý/Chủ quán, bắt buộc lý do)
// - Hiển thị HSD mẻ nấu & ẩn giá vốn nếu không có kho_pro.view_cost
// ─────────────────────────────────────────────────────────────────────────────

class ProductionOrderScreen extends ConsumerStatefulWidget {
  const ProductionOrderScreen({super.key});

  @override
  ConsumerState<ProductionOrderScreen> createState() =>
      _ProductionOrderScreenState();
}

class _ProductionOrderScreenState extends ConsumerState<ProductionOrderScreen> {
  DateTime _selectedDate = DateTime.now();
  String? _filterStatus;

  @override
  Widget build(BuildContext context) {
    final ordersAsync = ref.watch(productionOrdersByDateProvider);
    final recipesAsync = ref.watch(recipesProvider);
    final stock = ref.watch(allStockProvider).value ?? const <StockItem>[];
    final perms = ref.watch(khoProPermsProvider);
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: canPop
          ? AppBar(
              title: Text(
                'Lệnh sản xuất',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.bold,
                  color: KhoTheme.navy,
                ),
              ),
              backgroundColor: Colors.white,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(
                  Icons.arrow_back_ios_new_rounded,
                  color: KhoTheme.navy,
                ),
                onPressed: () => Navigator.pop(context),
              ),
            )
          : null,
      body: CustomScrollView(
        slivers: [
          // ── Date selector + Nút Tổng hợp NL xuất bếp ───────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Icon(
                        Icons.calendar_today_rounded,
                        size: 16,
                        color: KhoTheme.violet,
                      ),
                      Text(
                        _formatDate(_selectedDate),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: KhoTheme.navy,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => _pickDate(context),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: KhoTheme.violet.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Đổi ngày',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: KhoTheme.violet,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: KhoTheme.navy,
                    side: const BorderSide(color: KhoTheme.border),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 32),
                  ),
                  onPressed: () {
                    final orders = ordersAsync.value ?? const <ProductionOrderModel>[];
                    final recipes = recipesAsync.value ?? const <RecipeModel>[];
                    _showPrepListSheet(orders, recipes, stock);
                  },
                  icon: const Icon(Icons.list_alt_rounded, size: 15),
                  label: const Text(
                    'Tổng hợp NL',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ]),
            ),
          ),

          // ── Filter chips ───────────────────────────────────────────────
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 0, 4),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  _FilterChip(
                    label: 'Tất cả',
                    value: null,
                    selected: _filterStatus,
                    onTap: (v) => setState(() => _filterStatus = v),
                  ),
                  _FilterChip(
                    label: 'Chờ',
                    value: 'pending',
                    selected: _filterStatus,
                    onTap: (v) => setState(() => _filterStatus = v),
                  ),
                  _FilterChip(
                    label: 'Đang làm',
                    value: 'in_progress',
                    selected: _filterStatus,
                    onTap: (v) => setState(() => _filterStatus = v),
                  ),
                  _FilterChip(
                    label: 'Hoàn thành',
                    value: 'done',
                    selected: _filterStatus,
                    onTap: (v) => setState(() => _filterStatus = v),
                  ),
                  _FilterChip(
                    label: 'Đã hủy',
                    value: 'cancelled',
                    selected: _filterStatus,
                    onTap: (v) => setState(() => _filterStatus = v),
                  ),
                  const SizedBox(width: 16),
                ]),
              ),
            ),
          ),

          // ── Production orders list ─────────────────────────────────────
          ordersAsync.when(
            loading: () => const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Lỗi: $e'),
              ),
            ),
            data: (orders) {
              final filtered = _filterStatus == null
                  ? orders
                  : orders.where((o) => o.status == _filterStatus).toList();
              if (filtered.isEmpty) {
                return SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.precision_manufacturing_rounded,
                          size: 64,
                          color: KhoTheme.muted.withValues(alpha: 0.4),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Không có lệnh SX ngày ${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            color: KhoTheme.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => recipesAsync.when(
                      loading: () => const SizedBox.shrink(),
                      error: (_, _) => const SizedBox.shrink(),
                      data: (recipes) {
                        final recipe = recipes
                            .where((r) => r.id == filtered[i].recipeId)
                            .firstOrNull;
                        return _ProductionCard(
                          order: filtered[i],
                          recipe: recipe,
                          canViewCost: perms.canViewCost,
                          canReverse: perms.canApproveCount,
                          onStatusChanged: (newStatus) =>
                              _updateStatus(filtered[i], recipe, newStatus),
                          onCancel: () => _cancelOrder(filtered[i]),
                          onReverse: () => _reverseOrder(filtered[i]),
                        )
                            .animate(delay: staggerDelay(i, 50))
                            .fadeIn(duration: 250.ms)
                            .slideY(begin: 0.04, end: 0);
                      },
                    ),
                    childCount: filtered.length,
                  ),
                ),
              );
            },
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
        ],
      ),
      floatingActionButton: perms.canProductionWaste
          ? FloatingActionButton.extended(
              heroTag: 'production_order_fab',
              onPressed: () => recipesAsync.whenData(
                (recipes) => _showCreateSheet(context, recipes, perms.canViewCost),
              ),
              backgroundColor: KhoTheme.violet,
              icon: const Icon(Icons.add_rounded, color: Colors.white),
              label: Text(
                'Tạo lệnh SX',
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : null,
    );
  }

  void _showPrepListSheet(
    List<ProductionOrderModel> orders,
    List<RecipeModel> recipes,
    List<StockItem> stock,
  ) {
    final prep = PrepIngredientSummary.aggregate(
      orders: orders,
      recipesById: {for (final r in recipes) r.id: r},
      stockById: {for (final s in stock) s.id: s},
    );
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.68,
        maxChildSize: 0.92,
        minChildSize: 0.4,
        builder: (_, ctrl) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tổng hợp nguyên liệu xuất bếp',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: KhoTheme.navy,
                            ),
                          ),
                          Text(
                            'Gom toàn bộ lệnh Chờ & Đang làm ngày ${_formatDate(_selectedDate)}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11.5,
                              color: KhoTheme.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: prep.isEmpty
                    ? Center(
                        child: Text(
                          'Không có lệnh Chờ / Đang làm nào để tổng hợp.',
                          style: GoogleFonts.plusJakartaSans(
                            color: KhoTheme.muted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: ctrl,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: prep.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, idx) {
                          final item = prep[idx];
                          final needStr = fmtStock(
                            item.totalRequiredInStockUnit,
                            item.stockUnit,
                            conversionRate: item.conversionRate,
                            conversionUnit: item.conversionUnit,
                          );
                          final availStr = fmtStock(
                            item.availableStock,
                            item.stockUnit,
                            conversionRate: item.conversionRate,
                            conversionUnit: item.conversionUnit,
                          );
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              item.isShortage
                                  ? Icons.warning_amber_rounded
                                  : Icons.check_circle_outline_rounded,
                              color: item.isShortage ? KhoTheme.red : KhoTheme.green,
                            ),
                            title: Text(
                              item.ingredientName,
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            subtitle: Text(
                              'Kho hiện có: $availStr',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: item.isShortage
                                    ? KhoTheme.red
                                    : KhoTheme.muted,
                              ),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  needStr,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    color: KhoTheme.navy,
                                  ),
                                ),
                                Text(
                                  item.isShortage ? 'Thiếu hàng' : 'Đủ xuất',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: item.isShortage
                                        ? KhoTheme.red
                                        : KhoTheme.green,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickDate(BuildContext context) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime.now().subtract(const Duration(days: 90)),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
      ref.read(productionSelectedDateProvider.notifier).setDate(picked);
    }
  }

  String _formatDate(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      return 'Hôm nay, ${d.day}/${d.month}/${d.year}';
    }
    return '${d.day}/${d.month}/${d.year}';
  }

  Future<void> _updateStatus(
    ProductionOrderModel order,
    RecipeModel? recipe,
    String newStatus,
  ) async {
    if (newStatus == 'done' && recipe == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Công thức của lệnh này không còn tồn tại, không thể hoàn thành.'),
        ));
      }
      return;
    }

    if (newStatus == 'done' && recipe != null) {
      final warnings = await ref
          .read(khoProRepositoryProvider)
          .checkStock(recipe, order.quantity);
      if (!mounted) return;
      final expectedYield = recipe.servingSize * order.quantity;
      final actualYield = await _showCompleteDialog(
        order: order,
        recipe: recipe,
        expectedYield: expectedYield,
        warnings: warnings,
      );
      if (actualYield == null) return;

      final msg = await ref.read(khoProRepositoryProvider).completeProductionOrder(
            order,
            recipe,
            actualOutputQty: (actualYield - expectedYield).abs() > 0.001
                ? actualYield
                : null,
          );
      if (msg != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msg),
          backgroundColor: KhoTheme.green,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } else {
      await ref
          .read(khoProRepositoryProvider)
          .updateProductionStatus(order.id, newStatus);
    }
    ref.invalidate(productionOrdersByDateProvider);
    ref.invalidate(productionOrdersProvider);
    ref.invalidate(expiringBatchesProvider);
  }

  Future<double?> _showCompleteDialog({
    required ProductionOrderModel order,
    required RecipeModel recipe,
    required double expectedYield,
    required List<StockWarning> warnings,
  }) async {
    final yieldCtrl = TextEditingController(text: fmtQty(expectedYield));
    return showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Hoàn thành lệnh SX',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${order.recipeName} × ${fmtQty(order.quantity)} ${_batchUnit(recipe)}',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  color: KhoTheme.navy,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: yieldCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Sản lượng thực thu (${recipe.servingUnit})',
                  helperText:
                      'Định mức chuẩn: ${fmtQty(expectedYield)} ${recipe.servingUnit}. Nếu bay hơi/hao hụt, nhập số thực thu để tính đúng giá vốn.',
                  helperMaxLines: 3,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: KhoTheme.red.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: KhoTheme.red.withValues(alpha: 0.3)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kho đang thiếu nguyên liệu:',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: KhoTheme.red,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final w in warnings)
                        Text(
                          '• ${w.ingredientName}: cần ${fmtQty(w.required)} ${w.unit}, có ${fmtQty(w.available)}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            color: KhoTheme.red,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: KhoTheme.green),
            onPressed: () {
              final v =
                  double.tryParse(yieldCtrl.text.trim().replaceAll(',', '.'));
              if (v == null || v <= 0) return;
              Navigator.pop(ctx, v);
            },
            child: const Text('Xác nhận hoàn thành'),
          ),
        ],
      ),
    );
  }

  Future<void> _reverseOrder(ProductionOrderModel order) async {
    final reasonCtrl = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Hoàn tác lệnh sản xuất?',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Hệ thống sẽ cộng hoàn lại nguyên liệu và trừ lại bán thành phẩm đã nhập của lệnh "${order.recipeName}" (ghi bút toán bù minh bạch).',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5,
                color: KhoTheme.muted,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Lý do hoàn tác *',
                hintText: 'VD: Nhập nhầm 10 mẻ thay vì 1 mẻ',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: KhoTheme.red),
            onPressed: () {
              if (reasonCtrl.text.trim().length < 2) return;
              Navigator.pop(ctx, reasonCtrl.text.trim());
            },
            child: const Text('Hoàn tác ngay'),
          ),
        ],
      ),
    );
    if (reason == null || reason.isEmpty) return;
    try {
      final n = await ref
          .read(khoProRepositoryProvider)
          .reverseProductionOrder(order.id, reason);
      ref.invalidate(productionOrdersByDateProvider);
      ref.invalidate(productionOrdersProvider);
      ref.invalidate(expiringBatchesProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Đã hoàn tác lệnh "${order.recipeName}" ($n bút toán bù kho)'),
          backgroundColor: KhoTheme.amber,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Lỗi hoàn tác: ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: KhoTheme.red,
        ));
      }
    }
  }

  Future<void> _cancelOrder(ProductionOrderModel order) async {
    if (!mounted) return;
    final ok = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(
              'Hủy lệnh sản xuất?',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
            ),
            content: Text(
              'Lệnh "${order.recipeName}" sẽ được đánh dấu Đã hủy.\nKho không bị thay đổi.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: KhoTheme.muted,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Không'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                style: FilledButton.styleFrom(backgroundColor: KhoTheme.red),
                child: const Text('Hủy lệnh'),
              ),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    await ref.read(khoProRepositoryProvider).cancelProductionOrder(order.id);
    ref.invalidate(productionOrdersByDateProvider);
    ref.invalidate(productionOrdersProvider);
  }

  Future<void> _showCreateSheet(
    BuildContext context,
    List<RecipeModel> recipes,
    bool canViewCost,
  ) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreateProductionSheet(
        recipes: recipes,
        initialDate: _selectedDate,
        canViewCost: canViewCost,
        onCreated: () {
          ref.invalidate(productionOrdersByDateProvider);
          ref.invalidate(productionOrdersProvider);
        },
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final String? value;
  final String? selected;
  final void Function(String?) onTap;
  const _FilterChip({
    required this.label,
    required this.value,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = selected == value;
    return GestureDetector(
      onTap: () => onTap(value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? KhoTheme.violet : KhoTheme.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? KhoTheme.violet : KhoTheme.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12.5,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : KhoTheme.muted,
          ),
        ),
      ),
    );
  }
}

class _ProductionCard extends StatelessWidget {
  final ProductionOrderModel order;
  final RecipeModel? recipe;
  final bool canViewCost;
  final bool canReverse;
  final void Function(String) onStatusChanged;
  final VoidCallback onCancel;
  final VoidCallback onReverse;

  const _ProductionCard({
    required this.order,
    required this.recipe,
    required this.canViewCost,
    required this.canReverse,
    required this.onStatusChanged,
    required this.onCancel,
    required this.onReverse,
  });

  @override
  Widget build(BuildContext context) {
    final isCancelled = order.status == 'cancelled';
    final statusColor = isCancelled
        ? KhoTheme.muted
        : order.status == 'done'
            ? KhoTheme.green
            : order.status == 'in_progress'
                ? KhoTheme.violet
                : KhoTheme.amber;
    final statusLabel = order.isReversed
        ? 'Đã hoàn tác'
        : isCancelled
            ? 'Đã hủy'
            : order.status == 'done'
                ? 'Hoàn thành'
                : order.status == 'in_progress'
                    ? 'Đang làm'
                    : 'Chờ';
    final expDt = DateTime.tryParse(order.expiresAt ?? '');

    return Opacity(
      opacity: isCancelled ? 0.65 : 1.0,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: KhoTheme.card,
          borderRadius: BorderRadius.circular(KhoTheme.radiusCardLg),
          border: Border.all(color: KhoTheme.border),
          boxShadow: isCancelled ? [] : KhoTheme.cardShadow,
        ),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  isCancelled
                      ? Icons.cancel_outlined
                      : Icons.precision_manufacturing_rounded,
                  color: statusColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.recipeName,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: isCancelled ? KhoTheme.muted : KhoTheme.ink,
                        decoration:
                            isCancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    Text(
                      '${fmtQty(order.quantity)} ${_batchUnit(recipe)}'
                      '${order.actualOutputQty != null ? ' · Thực thu ${fmtQty(order.actualOutputQty!)}' : ''}'
                      '${canViewCost && recipe != null ? ' · Giá vốn ${fmtMoney(recipe!.costPerServing * order.quantity)}' : ''}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: KhoTheme.muted,
                      ),
                    ),
                    if (expDt != null && order.status == 'done')
                      Text(
                        'HSD: ${DateFormat('HH:mm dd/MM').format(expDt.toLocal())}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: expDt.isBefore(DateTime.now())
                              ? KhoTheme.red
                              : KhoTheme.amber,
                        ),
                      ),
                    if (order.reverseReason?.isNotEmpty == true)
                      Text(
                        'Hoàn tác (${order.reversedBy ?? 'Quản lý'}): ${order.reverseReason}',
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
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  statusLabel,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ]),
          ),
          if (!isCancelled && order.status != 'done')
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(children: [
                Row(children: [
                  if (order.status == 'pending')
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => onStatusChanged('in_progress'),
                        icon: const Icon(Icons.play_arrow_rounded, size: 16),
                        label: const Text('Bắt đầu'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: KhoTheme.violet,
                          side: const BorderSide(color: KhoTheme.violet),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  if (order.status == 'pending') const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => onStatusChanged('done'),
                      icon: const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Hoàn thành'),
                      style: FilledButton.styleFrom(
                        backgroundColor: KhoTheme.green,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: onCancel,
                    icon: const Icon(Icons.cancel_outlined, size: 15),
                    label: const Text('Hủy lệnh'),
                    style: TextButton.styleFrom(foregroundColor: KhoTheme.red),
                  ),
                ),
              ]),
            ),
          if (order.status == 'done' && canReverse)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onReverse,
                  icon: const Icon(Icons.undo_rounded, size: 15),
                  label: const Text('Hoàn tác lệnh SX'),
                  style: TextButton.styleFrom(
                    foregroundColor: KhoTheme.red,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _CreateProductionSheet extends ConsumerStatefulWidget {
  final List<RecipeModel> recipes;
  final VoidCallback onCreated;
  final DateTime initialDate;
  final bool canViewCost;
  const _CreateProductionSheet({
    required this.recipes,
    required this.onCreated,
    required this.initialDate,
    required this.canViewCost,
  });

  @override
  ConsumerState<_CreateProductionSheet> createState() =>
      _CreateProductionSheetState();
}

class _CreateProductionSheetState
    extends ConsumerState<_CreateProductionSheet> {
  RecipeModel? _selected;
  final _qtyCtrl = TextEditingController(text: '1');
  final _noteCtrl = TextEditingController();
  late DateTime _date;
  List<StockWarning> _warnings = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _date = widget.initialDate;
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkStock(RecipeModel r) async {
    final q = double.tryParse(_qtyCtrl.text.replaceAll(',', '.')) ?? 1;
    if (q <= 0) return;
    final w = await ref.read(khoProRepositoryProvider).checkStock(r, q);
    if (mounted) setState(() => _warnings = w);
  }

  Future<void> _submit() async {
    if (_selected == null) return;
    final qty = double.tryParse(_qtyCtrl.text.replaceAll(',', '.')) ?? 1;
    if (qty <= 0) return;
    setState(() => _loading = true);
    try {
      await ref.read(khoProRepositoryProvider).createProductionOrder(
            recipeId: _selected!.id,
            recipeName: _selected!.name,
            quantity: qty,
            scheduledDate: _date,
            note: _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
          );
      HapticFeedback.mediumImpact();
      widget.onCreated();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi: $e'), backgroundColor: KhoTheme.red),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.78,
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(children: [
        const SizedBox(height: 10),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: KhoTheme.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Row(children: [
            Text(
              'Tạo lệnh sản xuất',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: KhoTheme.ink,
              ),
            ),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.close_rounded, color: KhoTheme.muted),
              onPressed: () => Navigator.pop(context),
            ),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              DropdownButtonFormField<RecipeModel>(
                initialValue: _selected,
                hint: Text(
                  'Chọn công thức...',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: KhoTheme.muted,
                  ),
                ),
                decoration: KhoTheme.inputDecoration(hint: '').copyWith(
                  labelText: 'Công thức *',
                ),
                isExpanded: true,
                items: widget.recipes
                    .map((r) => DropdownMenuItem(
                          value: r,
                          child: Text(
                            '${r.name} (${fmtQty(r.servingSize)} ${r.servingUnit}/mẻ)',
                            style: GoogleFonts.plusJakartaSans(fontSize: 13),
                          ),
                        ))
                    .toList(),
                onChanged: (v) async {
                  setState(() {
                    _selected = v;
                    _warnings = [];
                  });
                  if (v != null) await _checkStock(v);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _qtyCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) async {
                  setState(() {});
                  if (_selected != null) await _checkStock(_selected!);
                },
                decoration: KhoTheme.inputDecoration(
                  hint: 'Số mẻ',
                  suffix: Text(
                    _batchUnit(_selected),
                    style: GoogleFonts.plusJakartaSans(color: KhoTheme.muted),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noteCtrl,
                decoration: KhoTheme.inputDecoration(hint: 'Ghi chú (tuỳ chọn)'),
              ),
              if (_warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: KhoTheme.amber.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: KhoTheme.amber.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Thiếu nguyên liệu:',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: KhoTheme.amber,
                        ),
                      ),
                      const SizedBox(height: 4),
                      ..._warnings.map((w) => Text(
                            '• ${w.ingredientName}: thiếu ${fmtQty(w.shortage)} ${w.unit}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: KhoTheme.amber,
                            ),
                          )),
                    ],
                  ),
                ),
              ],
              if (widget.canViewCost && _selected != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: KhoTheme.violet.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: KhoTheme.violet.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(children: [
                    Text(
                      'Tổng giá vốn ước tính:',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: KhoTheme.navy,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      fmtMoney(
                        _selected!.costPerServing *
                            (double.tryParse(_qtyCtrl.text.replaceAll(',', '.')) ??
                                1),
                      ),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: KhoTheme.violet,
                      ),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 48,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: KhoTheme.violet),
                  onPressed: (_selected != null && !_loading) ? _submit : null,
                  child: _loading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text('Tạo lệnh sản xuất'),
                ),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

String _batchUnit(RecipeModel? r) {
  if (r == null) return 'mẻ';
  return r.servingSize > 1 ? 'mẻ' : r.servingUnit;
}
