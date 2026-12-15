import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../core/theme/kho_theme.dart';
import '../../../core/utils/chain_compare.dart' show fmtPct;
import '../../../core/utils/money_formatter.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../kho/providers/kho_providers.dart' show allStockProvider;
import '../providers/kho_chuyen_nghiep_providers.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';
import '../repository/recipe_product_ids.dart' show recipeMakesStock;
import 'recipe_form_screen.dart';

/// Chi tiết công thức v2:
/// - Chế độ Bếp / Bar (SOP): ẩn giá vốn, nhân nhanh định lượng ×1/×2/×3/×5/×10, tích từng bước chế biến.
/// - Chế độ Quản trị (khi có kho_pro.view_cost): đầy đủ giá vốn, Food Cost Ratio, biên lãi gộp.
class RecipeDetailScreen extends ConsumerStatefulWidget {
  final RecipeModel recipe;
  final double sellPrice;
  const RecipeDetailScreen({
    super.key,
    required this.recipe,
    this.sellPrice = 0,
  });

  @override
  ConsumerState<RecipeDetailScreen> createState() => _RecipeDetailScreenState();
}

class _RecipeDetailScreenState extends ConsumerState<RecipeDetailScreen> {
  bool _kitchenMode = false;
  bool _modeInit = false;
  double _batchScale = 1.0;
  final Set<int> _checkedSteps = {};

  static const _scales = [1.0, 2.0, 3.0, 5.0, 10.0];

  @override
  Widget build(BuildContext context) {
    final recipe = widget.recipe;
    final perms = ref.watch(khoProPermsProvider);
    if (!_modeInit) {
      _modeInit = true;
      if (!perms.canViewCost) _kitchenMode = true;
    }

    final showMoney = perms.canViewCost && !_kitchenMode;
    final makesStock = recipeMakesStock(
      (ref.watch(allStockProvider).value ?? const [])
          .where((s) => s.id == recipe.posProductId)
          .firstOrNull
          ?.productType,
    );
    final unitCostForProfit =
        makesStock ? recipe.costPerServing : recipe.costPerSingleUnit;

    return Scaffold(
      backgroundColor: KhoTheme.bg,
      appBar: AppBar(
        backgroundColor: KhoTheme.navy,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          recipe.name,
          style: GoogleFonts.plusJakartaSans(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        actions: [
          if (perms.canViewCost)
            IconButton(
              tooltip: _kitchenMode
                  ? 'Đang ở chế độ Bếp/SOP — chạm để xem Giá vốn'
                  : 'Chuyển sang chế độ Bếp/SOP (ẩn giá vốn)',
              icon: Icon(
                _kitchenMode
                    ? Icons.restaurant_rounded
                    : Icons.soup_kitchen_outlined,
                color: _kitchenMode ? const Color(0xFF4ADE80) : Colors.white,
              ),
              onPressed: () => setState(() => _kitchenMode = !_kitchenMode),
            ),
          if (perms.canManageRecipe)
            IconButton(
              tooltip: 'Chỉnh sửa công thức',
              icon: const Icon(Icons.edit_rounded, color: Colors.white),
              onPressed: () async {
                final updated = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RecipeFormScreen(existing: recipe),
                  ),
                );
                if (updated == true && context.mounted) {
                  ref.invalidate(recipesProvider);
                  Navigator.pop(context);
                }
              },
            ),
        ],
      ),
      body: FutureBuilder<double>(
        future: ref.read(khoProRepositoryProvider).getMaxServings(recipe),
        builder: (context, snap) {
          final maxServings = snap.data ?? 0;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // ── Header card ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [KhoTheme.navy, KhoTheme.navyLight],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(KhoTheme.radiusCardLg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                        child: Text(
                          recipe.name,
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _kitchenMode
                              ? const Color(0xFF16A34A).withValues(alpha: 0.35)
                              : KhoTheme.violet.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _kitchenMode
                              ? 'Chế độ Bếp / SOP'
                              : (recipe.category ?? 'Món ăn'),
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ]),
                    if (recipe.description?.isNotEmpty == true) ...[
                      const SizedBox(height: 6),
                      Text(
                        recipe.description!,
                        style: GoogleFonts.plusJakartaSans(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ],
                    if (recipe.shelfLifeHours != null &&
                        recipe.shelfLifeHours! > 0) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: KhoTheme.amber.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Hạn sử dụng sau khi nấu/pha: ${fmtQty(recipe.shelfLifeHours!)} giờ',
                          style: const TextStyle(
                            color: Color(0xFFFEF3C7),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(children: [
                      if (showMoney) ...[
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Giá vốn/${recipe.yieldLabel}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 10,
                                    color: Colors.white60,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  fmtMoney(recipe.costPerServing * _batchScale),
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tồn kho đủ nấu',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  color: Colors.white60,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                snap.connectionState == ConnectionState.waiting
                                    ? '...'
                                    : '${fmtQty(maxServings * recipe.servingSize, maxDecimals: 1)} ${recipe.servingUnit}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: maxServings > 5
                                      ? const Color(0xFF4ADE80)
                                      : const Color(0xFFFBBF24),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // ── Thanh nhân định lượng nhanh (×1 / ×2 / ×3 / ×5 / ×10) ────
              Row(
                children: [
                  Text(
                    'Nhân định lượng:',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: KhoTheme.navy,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _scales.map((s) {
                          final sel = _batchScale == s;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text('×${fmtQty(s)}'),
                              selected: sel,
                              onSelected: (_) => setState(() => _batchScale = s),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // ── Bảng định lượng nguyên liệu ──────────────────────────────
              _sectionHeader(
                'Định lượng cho ${fmtQty(recipe.servingSize * _batchScale)} ${recipe.servingUnit}',
                Icons.egg_alt_rounded,
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  color: KhoTheme.card,
                  borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
                  border: Border.all(color: KhoTheme.border),
                  boxShadow: KhoTheme.subtleShadow,
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: const BoxDecoration(
                        color: KhoTheme.bg,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(KhoTheme.radiusCard),
                        ),
                      ),
                      child: Row(children: [
                        Expanded(
                          flex: 3,
                          child: Text(
                            'Nguyên liệu',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: KhoTheme.muted,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'Định lượng',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: KhoTheme.muted,
                            ),
                            textAlign: showMoney ? TextAlign.center : TextAlign.right,
                          ),
                        ),
                        if (showMoney)
                          Expanded(
                            flex: 2,
                            child: Text(
                              'Chi phí',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: KhoTheme.muted,
                              ),
                              textAlign: TextAlign.right,
                            ),
                          ),
                      ]),
                    ),
                    ...recipe.ingredients.asMap().entries.map((e) {
                      final i = e.value;
                      final isLast = e.key == recipe.ingredients.length - 1;
                      final scaledQty = i.quantity * _batchScale;
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          border: isLast
                              ? null
                              : const Border(
                                  bottom: BorderSide(color: KhoTheme.border),
                                ),
                        ),
                        child: Row(children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  i.displayName,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: _kitchenMode ? 15 : 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: KhoTheme.ink,
                                  ),
                                ),
                                if (i.wastePct > 0)
                                  Text(
                                    'Hao phí ${i.wastePct.toInt()}% (lấy ${fmtQty(i.actualQuantity * _batchScale)} ${i.unit})',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: KhoTheme.amber,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              '${fmtQty(scaledQty)} ${i.unit}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: _kitchenMode ? 16 : 13.5,
                                fontWeight: _kitchenMode
                                    ? FontWeight.w900
                                    : FontWeight.w600,
                                color: _kitchenMode
                                    ? KhoTheme.navy
                                    : KhoTheme.muted,
                              ),
                              textAlign:
                                  showMoney ? TextAlign.center : TextAlign.right,
                            ),
                          ),
                          if (showMoney)
                            Expanded(
                              flex: 2,
                              child: Text(
                                i.lineCost > 0
                                    ? fmtMoney(i.lineCost * _batchScale)
                                    : '—',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: KhoTheme.violet,
                                ),
                                textAlign: TextAlign.right,
                              ),
                            ),
                        ]),
                      );
                    }),
                    if (showMoney)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: KhoTheme.violet.withValues(alpha: 0.05),
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(KhoTheme.radiusCard),
                          ),
                          border: Border(
                            top: BorderSide(
                              color: KhoTheme.violet.withValues(alpha: 0.2),
                            ),
                          ),
                        ),
                        child: Row(children: [
                          Text(
                            'Tổng giá vốn / ${fmtQty(recipe.servingSize * _batchScale)} ${recipe.servingUnit}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: KhoTheme.navy,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            fmtMoney(recipe.costPerServing * _batchScale),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: KhoTheme.violet,
                            ),
                          ),
                        ]),
                      ),
                  ],
                ),
              ),

              // ── Các bước chế biến SOP (tích chọn hoàn thành cho Bếp/Bar) ─
              if (recipe.sopSteps.isNotEmpty) ...[
                const SizedBox(height: 16),
                _sectionHeader(
                  'Quy trình chế biến (SOP)',
                  Icons.checklist_rounded,
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
                    border: Border.all(color: KhoTheme.border),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < recipe.sopSteps.length; i++)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: _checkedSteps.contains(i),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              _checkedSteps.add(i);
                            } else {
                              _checkedSteps.remove(i);
                            }
                          }),
                          title: Text(
                            'Bước ${i + 1}: ${recipe.sopSteps[i]}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: _kitchenMode ? 14.5 : 13,
                              fontWeight: FontWeight.w600,
                              decoration: _checkedSteps.contains(i)
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: _checkedSteps.contains(i)
                                  ? KhoTheme.muted
                                  : KhoTheme.ink,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],

              if (recipe.posProductId?.isNotEmpty == true) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: KhoTheme.green.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
                    border: Border.all(
                      color: KhoTheme.green.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(children: [
                    const Icon(
                      Icons.link_rounded,
                      color: KhoTheme.green,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        makesStock
                            ? 'Hoàn thành lệnh sản xuất → trừ nguyên liệu, cộng thành phẩm vào kho (không bán ở quầy)'
                            : 'Khi POS bán món này → tự động trừ nguyên liệu theo định lượng',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          color: KhoTheme.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ]),
                ),
              ],

              if (showMoney && widget.sellPrice > 0 && !makesStock) ...[
                const SizedBox(height: 16),
                _sectionHeader('Phân tích lợi nhuận / 1 phần', Icons.bar_chart_rounded),
                const SizedBox(height: 8),
                _ProfitCard(cost: unitCostForProfit, sellPrice: widget.sellPrice),
              ],

              const SizedBox(height: 80),
            ],
          );
        },
      ),
    );
  }

  Widget _sectionHeader(String label, IconData icon) => Row(children: [
        Icon(icon, size: 15, color: KhoTheme.violet),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: KhoTheme.navy,
          ),
        ),
      ]);
}

class _ProfitCard extends StatelessWidget {
  final double cost;
  final double sellPrice;
  const _ProfitCard({required this.cost, required this.sellPrice});

  @override
  Widget build(BuildContext context) {
    final profit = sellPrice - cost;
    final margin = profit / sellPrice;
    final foodCostPct = cost / sellPrice;

    Color marginColor;
    String grade;
    if (margin >= 0.6) {
      marginColor = KhoTheme.green;
      grade = 'Xuất sắc';
    } else if (margin >= 0.4) {
      marginColor = KhoTheme.green;
      grade = 'Tốt';
    } else if (margin >= 0.3) {
      marginColor = KhoTheme.amber;
      grade = 'Trung bình';
    } else {
      marginColor = KhoTheme.red;
      grade = 'Cần xem lại';
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: KhoTheme.card,
        borderRadius: BorderRadius.circular(KhoTheme.radiusCard),
        border: Border.all(color: KhoTheme.border),
        boxShadow: KhoTheme.subtleShadow,
      ),
      child: Column(children: [
        Row(children: [
          _ProfitStat(label: 'Giá bán', value: fmtMoney(sellPrice), color: KhoTheme.navy),
          _ProfitStat(label: 'Giá vốn', value: fmtMoney(cost), color: KhoTheme.violet),
          _ProfitStat(
            label: 'Lãi gộp',
            value: fmtMoney(profit),
            color: profit > 0 ? KhoTheme.green : KhoTheme.red,
          ),
        ]),
        const SizedBox(height: 14),
        const Divider(height: 1),
        const SizedBox(height: 12),
        Row(children: [
          Text(
            'Food Cost Ratio',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: KhoTheme.muted,
            ),
          ),
          const Spacer(),
          Text(
            fmtPct(foodCostPct * 100),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: marginColor,
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: marginColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              grade,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: marginColor,
              ),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Row(
            children: [
              Expanded(
                flex: (foodCostPct * 100).round().clamp(1, 99),
                child: Container(
                  height: 10,
                  color: marginColor.withValues(alpha: 0.75),
                ),
              ),
              Expanded(
                flex: (margin * 100).round().clamp(1, 99),
                child: Container(
                  height: 10,
                  color: KhoTheme.green.withValues(alpha: 0.25),
                ),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

class _ProfitStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _ProfitStat({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          children: [
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                color: KhoTheme.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      );
}
