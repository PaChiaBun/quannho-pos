import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../kho/providers/kho_providers.dart';
import '../../kho/repository/kho_repository.dart';
import '../../kho/screens/phieu_nhap_hang_screen.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';
import 'ingredient_list_screen.dart';
import 'production_order_screen.dart';
import 'recipe_detail_screen.dart';
import 'recipe_form_screen.dart';
import 'recipe_list_screen.dart';
import 'stock_waste_screen.dart';

// ── palette ──────────────────────────────────────────────────────────────────
const _kNavy   = Color(0xFF1A1560);
const _kViolet = Color(0xFF7C3AED);
const _kGold   = Color(0xFFD97706);
const _kGreen  = Color(0xFF059669);
const _kRed    = Color(0xFFDC2626);
const _kBg     = Color(0xFFF4F1FB);
const _kCard   = Colors.white;
const _kInk    = Color(0xFF1A1207);
const _kMuted  = Color(0xFF9187A0);

/// Nguyên liệu / bán thành phẩm có đặt tồn tối thiểu và đã chạm mức đó (kể cả hết hàng).
bool _isLowIngredient(StockItem i) {
  final min = i.minStock;
  return (i.productType == 'ingredient' || i.productType == 'semi_finished') &&
      min > 0 &&
      i.stockQty <= min;
}

/// Hộp thoại chọn phương pháp tính giá vốn (`latest` vs `wac`) dùng chung cho Dashboard & AppBar.
Future<void> showKhoCostMethodDialog(BuildContext context, WidgetRef ref) async {
  final current = ref.read(khoCostMethodProvider).value ?? 'latest';
  String selected = current;

  final saved = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(children: [
          const Icon(Icons.calculate_rounded, color: _kViolet, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Phương pháp tính giá vốn',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: _kNavy,
              ),
            ),
          ),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CostMethodOption(
              selected: selected == 'latest',
              title: 'Giá nhập gần nhất (Latest)',
              desc:
                  'Tính giá vốn theo đơn giá lần nhập mới nhất — phản ánh ngay biến động giá thị trường.',
              onTap: () => setS(() => selected = 'latest'),
            ),
            const SizedBox(height: 10),
            _CostMethodOption(
              selected: selected == 'wac',
              title: 'Bình quân gia quyền (WAC)',
              desc:
                  'Tự bình quân giá vốn mỗi lần nhập hàng — chuẩn kế toán F&B, hạn chế giật giá khi nhập nhiều lô.',
              onTap: () => setS(() => selected = 'wac'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Đóng'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, selected),
            child: const Text('Áp dụng'),
          ),
        ],
      ),
    ),
  );

  if (saved == null || saved == current) return;
  try {
    await ref.read(khoProRepositoryProvider).setCostMethod(saved);
    ref.invalidate(khoCostMethodProvider);
    ref.invalidate(reorderSuggestionsProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved == 'wac'
                ? 'Đã chuyển sang Bình quân gia quyền (WAC)'
                : 'Đã chuyển sang Giá nhập gần nhất',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kGreen,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không đổi được phương pháp giá vốn: $e'),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }
}

class _CostMethodOption extends StatelessWidget {
  final bool selected;
  final String title;
  final String desc;
  final VoidCallback onTap;

  const _CostMethodOption({
    required this.selected,
    required this.title,
    required this.desc,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? _kViolet.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? _kViolet : const Color(0xFFE5E0F5),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? _kViolet : _kMuted,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: _kInk,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    desc,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11.5,
                      color: _kMuted,
                      height: 1.35,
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
}

class KhoProDashboardScreen extends ConsumerWidget {
  final ValueChanged<int>? onOpenTab;
  const KhoProDashboardScreen({super.key, this.onOpenTab});

  void _openReorderPo(
    BuildContext context,
    List<ReorderSuggestion> list,
    String costMethod,
  ) {
    final lines = list.map((s) {
      final cost = effectiveUnitCost(
        s.item.costPriceLatest,
        s.item.costPrice,
        method: costMethod,
      );
      return PurchaseOrderLine(
        productId: s.item.id,
        productName: s.item.name,
        unit: s.item.unit,
        quantity: s.suggestedQty,
        unitCost: cost,
      );
    }).toList();

    final firstSup = list
        .map((e) => e.item.preferredSupplierId)
        .firstWhere((id) => id != null && id.isNotEmpty, orElse: () => null);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PhieuNhapHangScreen(
          initialLines: lines,
          initialSupplierId: firstSup,
          initialNote: 'Đặt bổ sung theo định mức tồn (Kho Chuyên Nghiệp)',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recipesAsync     = ref.watch(recipesProvider);
    final todayOrdersAsync = ref.watch(todayProductionOrdersProvider);
    final allStockAsync    = ref.watch(allStockProvider);
    final perms            = ref.watch(khoProPermsProvider);
    final costMethod       = ref.watch(khoCostMethodProvider).value ?? 'latest';
    final expiringAsync    = ref.watch(expiringBatchesProvider);
    final reorderAsync     = ref.watch(reorderSuggestionsProvider);
    final unlinked         = ref.watch(unlinkedPosProductsProvider);

    return Container(
      color: _kBg,
      child: RefreshIndicator(
        color: _kViolet,
        onRefresh: () async {
          ref.invalidate(recipesProvider);
          ref.invalidate(todayProductionOrdersProvider);
          ref.invalidate(expiringBatchesProvider);
          ref.invalidate(reorderSuggestionsProvider);
        },
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          slivers: [
            // ── Hero banner ──────────────────────────────────────────────
            SliverToBoxAdapter(
              child: _buildHeroBanner(
                context,
                ref,
                recipesAsync,
                todayOrdersAsync,
                allStockAsync,
                perms,
                costMethod,
              ),
            ),

            // ── Banner món POS chưa gắn công thức ───────────────────────
            if (perms.canManageRecipe && unlinked.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      if (onOpenTab != null) {
                        onOpenTab!(2);
                      } else {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const RecipeListScreen(),
                          ),
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _kNavy.withValues(alpha: 0.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.link_off_rounded,
                            color: _kNavy,
                            size: 19,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${unlinked.length} món POS chưa có công thức — chưa tự trừ kho khi bán',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _kNavy,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Gắn ngay →',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _kViolet,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // ── Cảnh báo hạn sử dụng (HSD / FEFO) ───────────────────────
            ...expiringAsync.whenOrNull(
                  data: (batches) {
                    if (batches.isEmpty) return null;
                    return [
                      SliverToBoxAdapter(
                        child: _SectionHeader(
                          icon: Icons.event_busy_rounded,
                          iconColor: _kRed,
                          label: 'Cảnh báo HSD (${batches.length})',
                          actionLabel: 'Ghi huỷ',
                          onAction: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const StockWasteScreen(),
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (_, i) => _ExpiringBatchTile(
                              batch: batches[i],
                              onWaste: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => StockWasteScreen(
                                    initialProductId: batches[i].productId,
                                    initialReason: 'expired',
                                  ),
                                ),
                              ),
                            ),
                            childCount: batches.take(6).length,
                          ),
                        ),
                      ),
                    ];
                  },
                ) ??
                const [],

            // ── Gợi ý đặt hàng thông minh (Par Level + Days of Supply) ──
            ...reorderAsync.whenOrNull(
                  data: (suggestions) {
                    if (suggestions.isEmpty) return null;
                    return [
                      SliverToBoxAdapter(
                        child: _SectionHeader(
                          icon: Icons.shopping_cart_checkout_rounded,
                          iconColor: _kRed,
                          label: 'Cần đặt hàng (${suggestions.length})',
                          actionLabel: 'Tạo phiếu nhập',
                          onAction: () => _openReorderPo(
                            context,
                            suggestions,
                            costMethod,
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (_, i) => _ReorderSuggestionTile(
                              suggestion: suggestions[i],
                              canViewCost: perms.canViewCost,
                              onOrderOne: () => _openReorderPo(
                                context,
                                [suggestions[i]],
                                costMethod,
                              ),
                            ),
                            childCount: suggestions.take(8).length,
                          ),
                        ),
                      ),
                    ];
                  },
                ) ??
                const [],

            // ── Lệnh SX hôm nay ─────────────────────────────────────────
            SliverToBoxAdapter(
              child: _SectionHeader(
                icon: Icons.precision_manufacturing_rounded,
                iconColor: _kGold,
                label: 'Lệnh sản xuất hôm nay',
                actionLabel: '+ Thêm',
                onAction: () {
                  if (onOpenTab != null) {
                    onOpenTab!(3);
                  } else {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const ProductionOrderScreen(),
                      ),
                    );
                  }
                },
              ).animate(delay: 140.ms).fadeIn(duration: 240.ms),
            ),

            todayOrdersAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(color: _kViolet),
                  ),
                ),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text('Lỗi: $e', style: const TextStyle(color: _kRed)),
                ),
              ),
              data: (orders) => orders.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: _EmptyCard(
                          icon: Icons.precision_manufacturing_rounded,
                          iconColor: _kGold,
                          label: 'Tạo lệnh sản xuất hôm nay',
                          onTap: () {
                            if (onOpenTab != null) {
                              onOpenTab!(3);
                            } else {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const ProductionOrderScreen(),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    )
                  : SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => _ProductionTile(
                            order: orders[i],
                            onTap: () {
                              if (onOpenTab != null) {
                                onOpenTab!(3);
                              } else {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const ProductionOrderScreen(),
                                  ),
                                );
                              }
                            },
                          ),
                          childCount: orders.length,
                        ),
                      ),
                    ),
            ),

            // ── Công thức gần đây ───────────────────────────────────────
            SliverToBoxAdapter(
              child: _SectionHeader(
                icon: Icons.menu_book_rounded,
                iconColor: _kViolet,
                label: 'Công thức gần đây',
                actionLabel: perms.canManageRecipe ? '+ Tạo mới' : 'Xem tất cả',
                onAction: () {
                  if (perms.canManageRecipe) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RecipeFormScreen(),
                      ),
                    );
                  } else if (onOpenTab != null) {
                    onOpenTab!(2);
                  } else {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const RecipeListScreen(),
                      ),
                    );
                  }
                },
              ),
            ),

            recipesAsync.when(
              loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
              error: (_, _) =>
                  const SliverToBoxAdapter(child: SizedBox.shrink()),
              data: (recipes) => recipes.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: _EmptyCard(
                          icon: Icons.menu_book_rounded,
                          iconColor: _kViolet,
                          label: 'Chưa có công thức nào. Tạo ngay!',
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const RecipeFormScreen(),
                            ),
                          ),
                        ),
                      ),
                    )
                  : SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => _RecipeTile(
                            recipe: recipes[i],
                            canViewCost: perms.canViewCost,
                          ),
                          childCount: recipes.take(5).length,
                        ),
                      ),
                    ),
            ),

            const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
          ],
        ),
      ),
    );
  }

  // ── Hero banner — 4 KPI cards + chip Phương pháp giá vốn ──────────────────
  Widget _buildHeroBanner(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<RecipeModel>> recipesAsync,
    AsyncValue<List<ProductionOrderModel>> todayOrdersAsync,
    AsyncValue<List<StockItem>> allStockAsync,
    KhoProPerms perms,
    String costMethod,
  ) {
    final recipeCount = recipesAsync.whenOrNull(data: (r) => r.length) ?? 0;
    final todayCount  = todayOrdersAsync.whenOrNull(data: (o) => o.length) ?? 0;
    final pendingCount = todayOrdersAsync.whenOrNull(
          data: (o) => o.where((x) => x.isPending).length,
        ) ??
        0;
    final ingredientCount = allStockAsync.whenOrNull(
          data: (items) => items
              .where((i) =>
                  i.productType == 'ingredient' ||
                  i.productType == 'semi_finished')
              .length,
        ) ??
        0;
    final lowCount = allStockAsync.whenOrNull(
          data: (items) => items.where(_isLowIngredient).length,
        ) ??
        0;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        children: [
          // Row 1 — đồng đều chiều cao
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _GradientKpiCard(
                    label: 'Công thức',
                    value: '$recipeCount',
                    icon: Icons.menu_book_rounded,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF1A1560), Color(0xFF2D2B8A)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    delay: 60,
                    onTap: () => onOpenTab?.call(2),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _GradientKpiCard(
                    label: 'SX hôm nay',
                    value: '$todayCount',
                    subtitle: '$pendingCount chờ',
                    icon: Icons.precision_manufacturing_rounded,
                    gradient: const LinearGradient(
                      colors: [Color(0xFFE85D20), Color(0xFFF97316)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    delay: 100,
                    onTap: () => onOpenTab?.call(3),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Row 2
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _GradientKpiCard(
                    label: 'NL & Bán TP',
                    value: '$ingredientCount',
                    icon: Icons.egg_alt_rounded,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0369A1), Color(0xFF0284C7)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    delay: 140,
                    onTap: () {
                      if (onOpenTab != null) {
                        onOpenTab!(1);
                      } else {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const IngredientListScreen(),
                          ),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _GradientKpiCard(
                    label: 'Sắp hết kho',
                    value: '$lowCount',
                    icon: Icons.warning_amber_rounded,
                    gradient: lowCount > 0
                        ? const LinearGradient(
                            colors: [Color(0xFFB91C1C), Color(0xFFDC2626)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : const LinearGradient(
                            colors: [Color(0xFF065F46), Color(0xFF059669)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                    delay: 180,
                    onTap: () => onOpenTab?.call(1),
                  ),
                ),
              ],
            ),
          ),
          if (perms.canViewCost) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => showKhoCostMethodDialog(context, ref),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _kViolet.withValues(alpha: 0.22),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calculate_rounded,
                        size: 16, color: _kViolet),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        costMethod == 'wac'
                            ? 'Giá vốn: Bình quân gia quyền (WAC)'
                            : 'Giá vốn: Giá nhập gần nhất (Latest)',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                        ),
                      ),
                    ),
                    Text(
                      'Đổi',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: _kViolet,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GRADIENT KPI CARD
// ─────────────────────────────────────────────────────────────────────────────
class _GradientKpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;
  final IconData icon;
  final LinearGradient gradient;
  final int delay;
  final VoidCallback? onTap;

  const _GradientKpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.gradient,
    required this.delay,
    this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: gradient.colors.first.withValues(alpha: 0.34),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              right: -14,
              bottom: -14,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.10),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, color: Colors.white, size: 19),
                ),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    value,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      height: 1.0,
                      letterSpacing: -0.8,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.84),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 1),
                  Text(
                    subtitle!,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      color: Colors.white.withValues(alpha: 0.68),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    )
        .animate(delay: delay.ms)
        .fadeIn(duration: 260.ms)
        .slideY(begin: 0.10, end: 0, curve: Curves.easeOutCubic);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION HEADER
// ─────────────────────────────────────────────────────────────────────────────
class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String actionLabel;
  final VoidCallback onAction;

  const _SectionHeader({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: iconColor, size: 16),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: _kInk,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                onAction();
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  actionLabel,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: iconColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// EXPIRING BATCH TILE (HSD / FEFO)
// ─────────────────────────────────────────────────────────────────────────────
class _ExpiringBatchTile extends StatelessWidget {
  final ExpiringBatchItem batch;
  final VoidCallback onWaste;

  const _ExpiringBatchTile({required this.batch, required this.onWaste});

  @override
  Widget build(BuildContext context) {
    final c = batch.isExpired
        ? _kRed
        : batch.isUrgent
            ? _kGold
            : const Color(0xFF0369A1);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.withValues(alpha: 0.35), width: 1.3),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: c.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              batch.source == 'production'
                  ? Icons.soup_kitchen_rounded
                  : Icons.event_busy_rounded,
              color: c,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  batch.productName,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kInk,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${batch.source == 'production' ? 'Mẻ SX' : 'Lô nhập'} ${batch.referenceLabel} · Tồn ${fmtQty(batch.currentStock)} ${batch.unit}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: _kMuted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  batch.statusLabel,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: c,
                  ),
                ),
              ),
              if (batch.isExpired) ...[
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: onWaste,
                  child: Text(
                    'Huỷ ngay →',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: _kRed,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// REORDER SUGGESTION TILE (Par Level + Days of Supply + 1-Tap PO)
// ─────────────────────────────────────────────────────────────────────────────
class _ReorderSuggestionTile extends StatelessWidget {
  final ReorderSuggestion suggestion;
  final bool canViewCost;
  final VoidCallback onOrderOne;

  const _ReorderSuggestionTile({
    required this.suggestion,
    required this.canViewCost,
    required this.onOrderOne,
  });

  @override
  Widget build(BuildContext context) {
    final item = suggestion.item;
    final qty = item.stockQty;
    final min = item.minStock;
    final par = item.parStock;
    final isOut = qty <= 0;
    final refTarget = par > 0 ? par : (min > 0 ? min : 1);
    final pct = (qty / refTarget).clamp(0.0, 1.0);
    final urgentColor = isOut ? _kRed : _kGold;
    final dos = suggestion.daysOfSupply;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(14),
        border:
            Border.all(color: urgentColor.withValues(alpha: 0.35), width: 1.4),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: urgentColor.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isOut
                  ? Icons.remove_shopping_cart_rounded
                  : Icons.warning_amber_rounded,
              color: urgentColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.name,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (dos != null)
                      Container(
                        margin: const EdgeInsets.only(left: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: urgentColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          dos <= 0
                              ? 'Hết'
                              : 'Đủ ~${dos < 1 ? '<1' : dos.toStringAsFixed(0)} ngày',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: urgentColor,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 5,
                    backgroundColor: urgentColor.withValues(alpha: 0.12),
                    valueColor: AlwaysStoppedAnimation(urgentColor),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Còn ${fmtQty(qty)} ${item.unit}'
                  '${par > 0 ? ' · Par ${fmtQty(par)}' : ' · Min ${fmtQty(min)}'}'
                  ' · Đặt ${fmtQty(suggestion.suggestedQty)} ${item.unit}'
                  '${canViewCost && suggestion.estimatedCost > 0 ? ' (~${fmtMoney(suggestion.estimatedCost)})' : ''}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: urgentColor,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: onOrderOne,
            borderRadius: BorderRadius.circular(9),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              decoration: BoxDecoration(
                color: _kViolet.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '+ Đặt',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: _kViolet,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PRODUCTION ORDER TILE (unit = 'mẻ' + actual yield + reversed + HSD)
// ─────────────────────────────────────────────────────────────────────────────
class _ProductionTile extends StatelessWidget {
  final ProductionOrderModel order;
  final VoidCallback onTap;
  const _ProductionTile({required this.order, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDone     = order.isCompleted;
    final isPending  = order.isPending;
    final isReversed = order.isReversed;
    final color = isReversed
        ? _kMuted
        : isDone
            ? _kGreen
            : isPending
                ? _kGold
                : _kViolet;
    final label = isReversed
        ? 'Hoàn tác'
        : isDone
            ? 'Xong ✓'
            : isPending
                ? 'Chờ'
                : 'Đang làm';
    final expDt = order.expiresAt != null
        ? DateTime.tryParse(order.expiresAt!)?.toLocal()
        : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 42,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.precision_manufacturing_rounded,
                    color: color,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order.recipeName,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: _kInk,
                          decoration:
                              isReversed ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${fmtQty(order.quantity)} mẻ'
                        '${order.actualOutputQty != null ? ' · Thực thu ${fmtQty(order.actualOutputQty!)}' : ''}'
                        '${expDt != null ? ' · HSD ${DateFormat('dd/MM HH:mm').format(expDt)}' : ''}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: _kMuted,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    label,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RECIPE TILE
// ─────────────────────────────────────────────────────────────────────────────
class _RecipeTile extends StatelessWidget {
  final RecipeModel recipe;
  final bool canViewCost;
  const _RecipeTile({required this.recipe, required this.canViewCost});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: _kCard,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => RecipeDetailScreen(recipe: recipe),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 4,
                    height: 42,
                    decoration: BoxDecoration(
                      color: _kViolet,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF7C3AED), Color(0xFF9D5CF6)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: _kViolet.withValues(alpha: 0.30),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.menu_book_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          recipe.name,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: _kInk,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${recipe.ingredients.length} NL  ·  ${fmtQty(recipe.servingSize)} ${recipe.servingUnit}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: _kMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canViewCost)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          fmtMoney(recipe.costPerSingleUnit),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: _kViolet,
                          ),
                        ),
                        Text(
                          '/${recipe.servingUnit}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: _kMuted,
                          ),
                        ),
                      ],
                    )
                  else
                    const Icon(Icons.chevron_right_rounded, color: _kMuted),
                ],
              ),
            ),
          ),
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// EMPTY CARD
// ─────────────────────────────────────────────────────────────────────────────
class _EmptyCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;
  const _EmptyCard({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
          decoration: BoxDecoration(
            color: _kCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: iconColor.withValues(alpha: 0.25),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 18),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: iconColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}
