import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/stagger.dart';
import '../../../core/utils/string_utils.dart';
import '../../../modules/kho/providers/kho_providers.dart';
import '../../../modules/kho/repository/kho_repository.dart';
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';
import 'recipe_detail_screen.dart';
import 'stock_waste_screen.dart';

/// Tab Nguyên liệu & Bán thành phẩm tương tác đầy đủ:
/// - Lọc nhanh: Tất cả · Nguyên liệu · Bán TP · Sắp hết · Hết hàng
/// - Chạm vào từng mặt hàng để xem Thẻ kho, Công thức đang dùng, Nhập nhanh & Sửa định mức Min/Par/HSD.
class IngredientListScreen extends ConsumerStatefulWidget {
  const IngredientListScreen({super.key});

  @override
  ConsumerState<IngredientListScreen> createState() =>
      _IngredientListScreenState();
}

class _IngredientListScreenState extends ConsumerState<IngredientListScreen> {
  String _query = '';
  String _filter = 'all'; // all | ingredient | semi_finished | low | out

  @override
  Widget build(BuildContext context) {
    final stockAsync = ref.watch(allStockProvider);
    final perms = ref.watch(khoProPermsProvider);
    final recipes = ref.watch(recipesProvider).value ?? const <RecipeModel>[];
    final costMethod = ref.watch(khoCostMethodProvider).value ?? 'latest';

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      body: stockAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Lỗi: $e')),
        data: (items) {
          final base = items
              .where((i) =>
                  i.isActive &&
                  (i.productType == 'ingredient' ||
                      i.productType == 'semi_finished'))
              .toList();

          final filtered = base.where((i) {
            if (_query.isNotEmpty && !i.name.containsSearch(_query)) return false;
            if (_filter == 'ingredient') return i.productType == 'ingredient';
            if (_filter == 'semi_finished') {
              return i.productType == 'semi_finished';
            }
            if (_filter == 'low') {
              return i.minStock > 0 && i.stockQty > 0 && i.stockQty <= i.minStock;
            }
            if (_filter == 'out') {
              return i.minStock > 0 && i.stockQty <= 0;
            }
            return true;
          }).toList();

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        onChanged: (v) => setState(() => _query = v),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          color: KhoTheme.ink,
                        ),
                        decoration: KhoTheme.inputDecoration(
                          hint: 'Tìm nguyên liệu / bán thành phẩm...',
                          prefix: const Icon(
                            Icons.search_rounded,
                            color: KhoTheme.muted,
                            size: 20,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in const [
                              ('all', 'Tất cả'),
                              ('ingredient', 'Nguyên liệu'),
                              ('semi_finished', 'Bán TP'),
                              ('low', 'Sắp hết'),
                              ('out', 'Hết hàng'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(f.$2),
                                  selected: _filter == f.$1,
                                  onSelected: (_) =>
                                      setState(() => _filter = f.$1),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Chạm vào từng dòng để xem thẻ kho, công thức liên quan, nhập nhanh hoặc chỉnh định mức Min/Par.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: KhoTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (filtered.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Text(
                      'Không tìm thấy nguyên liệu phù hợp.',
                      style: GoogleFonts.plusJakartaSans(color: KhoTheme.muted),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) {
                        final item = filtered[i];
                        final usedInCount = recipes
                            .where((r) =>
                                r.ingredients.any((ing) => ing.ingredientId == item.id))
                            .length;
                        return _IngredientCard(
                          item: item,
                          usedInRecipes: usedInCount,
                          canViewCost: perms.canViewCost,
                          costMethod: costMethod,
                          onTap: () => _openIngredientDetail(
                            item,
                            recipes,
                            perms,
                            costMethod,
                          ),
                        )
                            .animate(delay: staggerDelay(i, 40))
                            .fadeIn(duration: 200.ms)
                            .slideY(begin: 0.04);
                      },
                      childCount: filtered.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _openIngredientDetail(
    StockItem item,
    List<RecipeModel> allRecipes,
    KhoProPerms perms,
    String costMethod,
  ) {
    final usedIn = allRecipes
        .where((r) => r.ingredients.any((ing) => ing.ingredientId == item.id))
        .toList();
    final unitCost = effectiveUnitCost(
      item.costPriceLatest,
      item.costPrice,
      method: costMethod,
    );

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
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: ListView(
            controller: ctrl,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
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
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: KhoTheme.navy,
                          ),
                        ),
                        Text(
                          'Tồn: ${item.stockLabel}'
                          '${item.minStock > 0 ? ' · Min: ${fmtQty(item.minStock)} ${item.unit}' : ''}'
                          '${item.parStock > 0 ? ' · Par: ${fmtQty(item.parStock)} ${item.unit}' : ''}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: KhoTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (perms.canViewCost && unitCost > 0)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          fmtMoney(unitCost),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: KhoTheme.violet,
                          ),
                        ),
                        Text(
                          '/${item.unit} (${costMethod == 'wac' ? 'WAC' : 'gần nhất'})',
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: KhoTheme.muted,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 12),
              // Nút thao tác nhanh
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (perms.canProductionWaste)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: KhoTheme.green,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showQuickReceiveDialog(
                          item,
                          unitCost,
                          canViewCost: perms.canViewCost,
                        );
                      },
                      icon: const Icon(Icons.add_box_rounded, size: 16),
                      label: const Text('Nhập nhanh'),
                    ),
                  if (perms.canProductionWaste)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => StockWasteScreen(initialItem: item),
                          ),
                        );
                      },
                      icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                      label: const Text('Ghi hao hụt'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showEditLimitsDialog(item);
                    },
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text('Sửa Min / Par / HSD'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Công thức liên quan
              Text(
                'Đang dùng trong ${usedIn.length} công thức',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: KhoTheme.navy,
                ),
              ),
              const SizedBox(height: 6),
              if (usedIn.isEmpty)
                Text(
                  'Chưa gắn vào công thức nào.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: KhoTheme.muted,
                  ),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: usedIn
                      .map((r) => ActionChip(
                            label: Text(r.name),
                            onPressed: () {
                              Navigator.pop(ctx);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => RecipeDetailScreen(recipe: r),
                                ),
                              );
                            },
                          ))
                      .toList(),
                ),
              const SizedBox(height: 16),
              // Thẻ kho (lịch sử biến động gần nhất)
              Text(
                'Thẻ kho (biến động gần đây)',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: KhoTheme.navy,
                ),
              ),
              const SizedBox(height: 6),
              StreamBuilder<List<StockMovementModel>>(
                stream: ref.read(khoRepositoryProvider).watchMovements(item.id),
                builder: (_, snap) {
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  final moves = snap.data!.take(20).toList();
                  if (moves.isEmpty) {
                    return Text(
                      'Chưa có biến động kho nào.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: KhoTheme.muted,
                      ),
                    );
                  }
                  return Column(
                    children: [
                      for (final m in moves)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${reasonLabel(m.reason)}${m.note?.isNotEmpty == true ? ' · ${m.note}' : ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            _fmtIso(m.createdAt),
                            style: const TextStyle(
                              fontSize: 11,
                              color: KhoTheme.muted,
                            ),
                          ),
                          trailing: Text(
                            item.formatDelta(m.delta),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: m.delta >= 0 ? KhoTheme.green : KhoTheme.red,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _fmtIso(String iso) {
    final dt = DateTime.tryParse(iso);
    return dt == null ? iso : DateFormat('HH:mm dd/MM/yy').format(dt.toLocal());
  }

  Future<void> _showQuickReceiveDialog(
    StockItem item,
    double oldCost, {
    required bool canViewCost,
  }) async {
    final qtyCtrl = TextEditingController(text: '1');
    final costCtrl = TextEditingController(
      text: canViewCost && oldCost > 0 ? oldCost.toStringAsFixed(0) : '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final newCost =
              double.tryParse(costCtrl.text.replaceAll(',', '').replaceAll('.', '')) ??
                  0;
          final pct =
              canViewCost ? purchasePriceChangePct(oldCost, newCost) : null;
          return AlertDialog(
            title: Text(
              'Nhập nhanh: ${item.name}',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: qtyCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: 'Số lượng nhập (${item.unit})',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (canViewCost) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: costCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setD(() {}),
                    decoration: InputDecoration(
                      labelText: 'Đơn giá nhập (đ / ${item.unit})',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                if (canViewCost && pct != null && pct >= 10) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: KhoTheme.amber.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Cảnh báo: Giá nhập tăng +${pct.toStringAsFixed(0)}% so với giá cũ (${fmtMoney(oldCost)}) — sẽ làm tăng giá vốn các món dùng nguyên liệu này.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: KhoTheme.amber,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Huỷ'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Nhập kho'),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true) return;
    final qty = double.tryParse(qtyCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    final cost =
        double.tryParse(costCtrl.text.replaceAll(',', '').replaceAll('.', '')) ??
            0;
    if (qty <= 0) return;
    try {
      await ref.read(khoProRepositoryProvider).quickReceiveStock(
            productId: item.id,
            productName: item.name,
            qty: qty,
            unitCost: cost,
          );
      ref.invalidate(reorderSuggestionsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Đã nhập +${fmtQty(qty)} ${item.unit} ${item.name}'),
          backgroundColor: KhoTheme.green,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi: $e'), backgroundColor: KhoTheme.red),
        );
      }
    }
  }

  Future<void> _showEditLimitsDialog(StockItem item) async {
    final minCtrl = TextEditingController(
      text: item.minStock > 0 ? fmtQty(item.minStock) : '',
    );
    final parCtrl = TextEditingController(
      text: item.parStock > 0 ? fmtQty(item.parStock) : '',
    );
    final shelfCtrl = TextEditingController(
      text: (item.shelfLifeHours ?? 0) > 0 ? fmtQty(item.shelfLifeHours!) : '',
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Định mức tồn: ${item.name}',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: minCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Tồn tối thiểu cảnh báo (${item.unit})',
                hintText: '0 = không cảnh báo',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: parCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Tồn mục tiêu / Par Level (${item.unit})',
                hintText: 'VD: 20 — dùng gợi ý SL cần đặt hàng',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: shelfCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Hạn dùng sau pha/mở (giờ, tuỳ chọn)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Lưu định mức'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final minVal =
        double.tryParse(minCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    final parVal =
        double.tryParse(parCtrl.text.trim().replaceAll(',', '.')) ?? 0;
    final shelfVal =
        double.tryParse(shelfCtrl.text.trim().replaceAll(',', '.'));
    await ref.read(khoProRepositoryProvider).updateProductStockSettings(
          productId: item.id,
          minStock: minVal,
          parStock: parVal,
          shelfLifeHours: (shelfVal != null && shelfVal > 0) ? shelfVal : null,
          updateShelfLife: true,
        );
    ref.invalidate(reorderSuggestionsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Đã cập nhật định mức tồn cho "${item.name}"'),
          backgroundColor: KhoTheme.green,
        ),
      );
    }
  }
}

class _IngredientCard extends StatelessWidget {
  final StockItem item;
  final int usedInRecipes;
  final bool canViewCost;
  final String costMethod;
  final VoidCallback onTap;

  const _IngredientCard({
    required this.item,
    required this.usedInRecipes,
    required this.canViewCost,
    required this.costMethod,
    required this.onTap,
  });

  static ({Color color, IconData icon, String label}) _typeStyle(String t) =>
      switch (t) {
        'semi_finished' => (
            color: const Color(0xFF1565C0),
            icon: Icons.blender_rounded,
            label: 'Bán TP',
          ),
        _ => (
            color: KhoTheme.violet,
            icon: Icons.egg_alt_rounded,
            label: 'Nguyên liệu',
          ),
      };

  @override
  Widget build(BuildContext context) {
    final qty = item.stockQty;
    final min = item.minStock;
    final untracked = min <= 0;
    final isLow = !untracked && qty <= min;
    final isOut = !untracked && qty <= 0;
    final statusColor = untracked
        ? KhoTheme.muted
        : isOut
            ? KhoTheme.red
            : isLow
                ? KhoTheme.amber
                : KhoTheme.green;
    final ts = _typeStyle(item.productType);
    final unitCost = effectiveUnitCost(
      item.costPriceLatest,
      item.costPrice,
      method: costMethod,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: KhoTheme.card,
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
        border: Border.all(
          color: isLow ? statusColor.withValues(alpha: 0.35) : KhoTheme.border,
        ),
        boxShadow: KhoTheme.subtleShadow,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(13),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: ts.color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(ts.icon, color: ts.color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: KhoTheme.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: ts.color.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          ts.label,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: ts.color,
                          ),
                        ),
                      ),
                      if (!(untracked && qty < 0))
                        Text(
                          'Tồn: ${item.stockLabel}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: KhoTheme.muted,
                          ),
                        ),
                      if (item.parStock > 0)
                        Text(
                          'Par: ${fmtQty(item.parStock)}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: KhoTheme.navy,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (usedInRecipes > 0)
                        Text(
                          '$usedInRecipes CT',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: KhoTheme.violet,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  untracked
                      ? 'Không theo dõi'
                      : isOut
                          ? 'Hết'
                          : isLow
                              ? 'Sắp hết'
                              : 'Còn',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
              if (canViewCost && unitCost > 0) ...[
                const SizedBox(height: 3),
                Text(
                  '${fmtMoney(unitCost)}/${item.unit}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5,
                    color: KhoTheme.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}
