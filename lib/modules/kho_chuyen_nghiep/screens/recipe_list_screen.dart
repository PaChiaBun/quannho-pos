import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/stagger.dart';
import '../../../core/utils/string_utils.dart';
import '../../kho/providers/kho_providers.dart' show allStockProvider;
import '../../kho/repository/kho_repository.dart' show StockItem;
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';
import '../repository/recipe_product_ids.dart' show recipeMakesStock;
import 'recipe_detail_screen.dart';
import 'recipe_form_screen.dart';

// ─────────────────────────────────────────────────────────────────────────────
// RECIPE LIST SCREEN v2 — Danh sách công thức + Món POS chưa có công thức
// + Nhân bản công thức + Bảo vệ giá vốn theo quyền kho_pro.view_cost
// ─────────────────────────────────────────────────────────────────────────────

class RecipeListScreen extends ConsumerStatefulWidget {
  const RecipeListScreen({super.key});

  @override
  ConsumerState<RecipeListScreen> createState() => _RecipeListScreenState();
}

class _RecipeListScreenState extends ConsumerState<RecipeListScreen> {
  String _query = '';
  String? _categoryFilter;

  static const _categories = [
    'Tất cả',
    'Món chính',
    'Khai vị',
    'Tráng miệng',
    'Đồ uống',
    'Súp & Cháo',
    'Bán thành phẩm',
    '🧋 Topping',
    'Khác',
  ];

  @override
  Widget build(BuildContext context) {
    final recipesAsync = ref.watch(recipesProvider);
    final priceMap = ref.watch(sellPriceMapProvider).value ?? const <String, double>{};
    final perms = ref.watch(khoProPermsProvider);
    final unlinkedPos = ref.watch(unlinkedPosProductsProvider);
    final lowStockMap = ref.watch(recipeLowStockMapProvider);
    final typeById = {
      for (final s in ref.watch(allStockProvider).value ?? const [])
        s.id: s.productType,
    };

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      body: recipesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Lỗi: $e')),
        data: (all) {
          final filtered = all.where((r) {
            final matchQ = _query.isEmpty || r.name.containsSearch(_query);
            final matchCat = _categoryFilter == null ||
                _categoryFilter == 'Tất cả' ||
                r.category == _categoryFilter;
            return matchQ && matchCat;
          }).toList();

          return CustomScrollView(
            slivers: [
              // ── Banner món POS chưa có công thức ────────────────────────
              if (unlinkedPos.isNotEmpty && perms.canManageRecipe)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: InkWell(
                      onTap: () => _showUnlinkedPosSheet(unlinkedPos),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: KhoTheme.amber.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: KhoTheme.amber.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              color: KhoTheme.amber,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Còn ${unlinkedPos.length} món menu POS chưa gắn công thức trừ kho',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: KhoTheme.ink,
                                ),
                              ),
                            ),
                            Text(
                              'Xem ›',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: KhoTheme.amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

              // ── Search bar ────────────────────────────────────────────────
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      color: KhoTheme.ink,
                    ),
                    decoration: KhoTheme.inputDecoration(
                      hint: 'Tìm công thức...',
                      prefix: const Icon(
                        Icons.search_rounded,
                        color: KhoTheme.muted,
                        size: 20,
                      ),
                    ),
                  ),
                ),
              ),

              // ── Category chips ────────────────────────────────────────────
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 36,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    scrollDirection: Axis.horizontal,
                    itemCount: _categories.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final cat = _categories[i];
                      final sel = (_categoryFilter ?? 'Tất cả') == cat;
                      return GestureDetector(
                        onTap: () => setState(() =>
                            _categoryFilter = cat == 'Tất cả' ? null : cat),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: sel ? KhoTheme.violet : KhoTheme.card,
                            borderRadius: BorderRadius.circular(
                              KhoTheme.radiusChip,
                            ),
                            border: Border.all(
                              color: sel ? KhoTheme.violet : KhoTheme.border,
                            ),
                          ),
                          child: Text(
                            cat,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: sel ? Colors.white : KhoTheme.muted,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 8)),

              if (filtered.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.menu_book_rounded,
                          size: 64,
                          color: KhoTheme.muted.withValues(alpha: 0.4),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Chưa có công thức nào',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            color: KhoTheme.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (perms.canManageRecipe) ...[
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: () => _openForm(context),
                            icon: const Icon(Icons.add_rounded),
                            label: Text(
                              'Tạo công thức đầu tiên',
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: KhoTheme.violet,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) {
                        final r = filtered[i];
                        final sellPrice = r.posProductId != null
                            ? (priceMap[r.posProductId] ?? 0.0)
                            : 0.0;
                        final lowServings = r.posProductId != null
                            ? lowStockMap[r.posProductId]
                            : null;
                        return _RecipeCard(
                          recipe: r,
                          sellPrice: sellPrice,
                          makesStock: recipeMakesStock(typeById[r.posProductId]),
                          canViewCost: perms.canViewCost,
                          canManageRecipe: perms.canManageRecipe,
                          lowServings: lowServings,
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => RecipeDetailScreen(
                                recipe: r,
                                sellPrice: sellPrice,
                              ),
                            ),
                          ),
                          onEdit: () => _openForm(context, recipe: r),
                          onDuplicate: () => _duplicate(r),
                          onDelete: () => _delete(r),
                        )
                            .animate(delay: staggerDelay(i, 50))
                            .fadeIn(duration: 250.ms)
                            .slideY(begin: 0.05, end: 0);
                      },
                      childCount: filtered.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      floatingActionButton: perms.canManageRecipe
          ? FloatingActionButton.extended(
              heroTag: 'recipe_list_fab',
              onPressed: () => _openForm(context),
              backgroundColor: KhoTheme.violet,
              icon: const Icon(Icons.add_rounded, color: Colors.white),
              label: Text(
                'Tạo công thức',
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : null,
    );
  }

  void _showUnlinkedPosSheet(List<StockItem> unlinked) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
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
                      child: Text(
                        'Món POS chưa có công thức (${unlinked.length})',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: KhoTheme.navy,
                        ),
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
                child: ListView.separated(
                  controller: ctrl,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: unlinked.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final item = unlinked[idx];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        item.name,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        '${item.category ?? 'Menu'} · Giá bán ${fmtMoney(item.sellPrice)}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: KhoTheme.muted,
                        ),
                      ),
                      trailing: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: KhoTheme.violet,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 34),
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openForm(context, initialPosProductId: item.id);
                        },
                        child: const Text('+ Tạo CT', style: TextStyle(fontSize: 12)),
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

  Future<void> _openForm(
    BuildContext context, {
    RecipeModel? recipe,
    String? initialPosProductId,
  }) async {
    RecipeModel? toEdit = recipe;
    if (recipe != null) {
      try {
        toEdit = await ref
                .read(khoProRepositoryProvider)
                .fetchRecipeById(recipe.id) ??
            recipe;
      } catch (_) {
        toEdit = recipe;
      }
    }
    if (!context.mounted) return;
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => RecipeFormScreen(
          existing: toEdit,
          initialPosProductId: initialPosProductId,
        ),
      ),
    );
    if (result == true) ref.invalidate(recipesProvider);
  }

  Future<void> _duplicate(RecipeModel recipe) async {
    try {
      await ref.read(khoProRepositoryProvider).duplicateRecipe(recipe);
      ref.invalidate(recipesProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã nhân bản "${recipe.name} (bản sao)"'),
            backgroundColor: KhoTheme.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi nhân bản: $e'), backgroundColor: KhoTheme.red),
        );
      }
    }
  }

  Future<void> _delete(RecipeModel recipe) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(
          'Xoá công thức?',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Xoá "${recipe.name}" — không thể khôi phục.',
          style: GoogleFonts.plusJakartaSans(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: KhoTheme.red),
            child: const Text('Xoá'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(khoProRepositoryProvider).deleteRecipe(recipe.id);
      ref.invalidate(recipesProvider);
    }
  }
}

class _RecipeCard extends StatelessWidget {
  final RecipeModel recipe;
  final double sellPrice;
  final bool makesStock;
  final bool canViewCost;
  final bool canManageRecipe;
  final double? lowServings;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  const _RecipeCard({
    required this.recipe,
    required this.sellPrice,
    this.makesStock = false,
    required this.canViewCost,
    required this.canManageRecipe,
    this.lowServings,
    required this.onTap,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final hasPos = recipe.posProductId?.isNotEmpty == true;
    final cost = makesStock ? recipe.costPerServing : recipe.costPerSingleUnit;
    final hasSell = sellPrice > 0 && !makesStock;
    final profit = hasSell ? sellPrice - cost : 0.0;
    final margin = hasSell && sellPrice > 0 ? profit / sellPrice : 0.0;
    final foodCostPct = hasSell && sellPrice > 0 ? cost / sellPrice : 0.0;

    Color marginColor;
    String marginLabel;
    if (!hasSell) {
      marginColor = KhoTheme.muted;
      marginLabel = makesStock ? 'Bán thành phẩm' : 'Chưa gắn giá';
    } else if (margin >= 0.6) {
      marginColor = KhoTheme.green;
      marginLabel = '${(margin * 100).toStringAsFixed(0)}% lãi';
    } else if (margin >= 0.3) {
      marginColor = KhoTheme.amber;
      marginLabel = '${(margin * 100).toStringAsFixed(0)}% lãi';
    } else {
      marginColor = KhoTheme.red;
      marginLabel = '${(margin * 100).toStringAsFixed(0)}% lãi';
    }

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: KhoTheme.card,
          borderRadius: BorderRadius.circular(KhoTheme.radiusCardLg),
          border: Border.all(
            color: (lowServings != null && lowServings! <= 0)
                ? KhoTheme.red.withValues(alpha: 0.4)
                : KhoTheme.border,
          ),
          boxShadow: KhoTheme.cardShadow,
        ),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
            decoration: const BoxDecoration(
              color: KhoTheme.bg,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(KhoTheme.radiusCardLg),
              ),
            ),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: KhoTheme.violet.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.menu_book_rounded,
                  color: KhoTheme.violet,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recipe.name,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: KhoTheme.ink,
                      ),
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (recipe.category?.isNotEmpty == true)
                          Text(
                            recipe.category!,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: KhoTheme.muted,
                            ),
                          ),
                        if (hasPos && (canViewCost || makesStock))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: marginColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              marginLabel,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: marginColor,
                              ),
                            ),
                          ),
                        if (recipe.sopSteps.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0284C7)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'SOP ${recipe.sopSteps.length} bước',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0284C7),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (canManageRecipe)
                PopupMenuButton<String>(
                  icon: const Icon(
                    Icons.more_vert_rounded,
                    color: KhoTheme.muted,
                    size: 20,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (v) {
                    if (v == 'edit') onEdit();
                    if (v == 'duplicate') onDuplicate();
                    if (v == 'delete') onDelete();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'edit',
                      child: Row(children: [
                        const Icon(Icons.edit_rounded, size: 16),
                        const SizedBox(width: 8),
                        Text('Chỉnh sửa', style: GoogleFonts.plusJakartaSans()),
                      ]),
                    ),
                    PopupMenuItem(
                      value: 'duplicate',
                      child: Row(children: [
                        const Icon(Icons.copy_rounded, size: 16),
                        const SizedBox(width: 8),
                        Text('Nhân bản', style: GoogleFonts.plusJakartaSans()),
                      ]),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: Row(children: [
                        const Icon(
                          Icons.delete_rounded,
                          size: 16,
                          color: KhoTheme.red,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Xoá',
                          style: GoogleFonts.plusJakartaSans(color: KhoTheme.red),
                        ),
                      ]),
                    ),
                  ],
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.egg_alt_rounded,
                              size: 13,
                              color: KhoTheme.muted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${recipe.ingredients.length} NL',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: KhoTheme.muted,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.people_rounded,
                              size: 13,
                              color: KhoTheme.muted,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${fmtQty(recipe.servingSize)} ${recipe.servingUnit}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: KhoTheme.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (canViewCost) ...[
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          makesStock
                              ? 'Giá vốn/${recipe.yieldLabel}'
                              : 'Giá vốn/phần',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: KhoTheme.muted,
                          ),
                        ),
                        Text(
                          fmtMoney(cost),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: KhoTheme.violet,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              if (lowServings != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: (lowServings! <= 0 ? KhoTheme.red : KhoTheme.amber)
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    lowServings! <= 0
                        ? 'Cảnh báo: Đã hết nguyên liệu theo dõi — không đủ nấu thêm'
                        : 'Cảnh báo: Tồn nguyên liệu chỉ đủ nấu khoảng ${lowServings!.floor()} phần',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: lowServings! <= 0 ? KhoTheme.red : KhoTheme.amber,
                    ),
                  ),
                ),
              ],
              if (canViewCost && hasSell) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Giá bán',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: KhoTheme.muted,
                          ),
                        ),
                        Text(
                          fmtMoney(sellPrice),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: KhoTheme.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Lãi gộp',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: KhoTheme.muted,
                          ),
                        ),
                        Text(
                          fmtMoney(profit),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: profit > 0 ? KhoTheme.green : KhoTheme.red,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Food Cost',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            color: KhoTheme.muted,
                          ),
                        ),
                        Text(
                          '${(foodCostPct * 100).toStringAsFixed(0)}%',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: marginColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ]),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: foodCostPct.clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: KhoTheme.green.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation(marginColor),
                  ),
                ),
              ],
            ]),
          ),
          if (hasPos)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: KhoTheme.green.withValues(alpha: 0.06),
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(KhoTheme.radiusCardLg),
                ),
                border: Border(
                  top: BorderSide(color: KhoTheme.green.withValues(alpha: 0.2)),
                ),
              ),
              child: Row(children: [
                const Icon(Icons.link_rounded, size: 13, color: KhoTheme.green),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    makesStock
                        ? 'Gắn kho — hoàn thành lệnh sản xuất cộng vào kho'
                        : 'Đã gắn menu POS — Tự trừ kho khi bán',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11.5,
                      color: KhoTheme.green,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}
