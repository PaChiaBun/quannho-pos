import '../../../core/utils/quantity_formatter.dart';
import '../../kho/repository/kho_repository.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// KHO CHUYÊN NGHIỆP v2 — Models & Pure Domain Helpers (F&B Operations)
// ─────────────────────────────────────────────────────────────────────────────

class KhoProPerms {
  final bool canViewCost;
  final bool canManageRecipe;
  final bool canProductionWaste;
  final bool canApproveCount;

  const KhoProPerms({
    required this.canViewCost,
    required this.canManageRecipe,
    required this.canProductionWaste,
    required this.canApproveCount,
  });

  static const full = KhoProPerms(
    canViewCost: true,
    canManageRecipe: true,
    canProductionWaste: true,
    canApproveCount: true,
  );

  static const restricted = KhoProPerms(
    canViewCost: false,
    canManageRecipe: false,
    canProductionWaste: true,
    canApproveCount: false,
  );

  factory KhoProPerms.fromActions(Set<String> actions) => KhoProPerms(
        canViewCost: actions.contains('kho_pro.view_cost'),
        canManageRecipe: actions.contains('kho_pro.manage_recipe'),
        canProductionWaste: actions.contains('kho_pro.production_waste') ||
            actions.contains('kho.edit_quantity'),
        canApproveCount: actions.contains('kho_pro.approve_count'),
      );
}

// ── 1. Báo cáo Đối soát (Actual vs Theoretical Variance & Food Cost %) ──────

class WasteReasonSummary {
  final String reason;
  final int count;
  final double totalValue;

  const WasteReasonSummary({
    required this.reason,
    required this.count,
    required this.totalValue,
  });

  factory WasteReasonSummary.fromMap(Map<String, dynamic> m) =>
      WasteReasonSummary(
        reason: m['reason'] as String? ?? 'waste',
        count: (m['count'] as num?)?.toInt() ?? 0,
        totalValue: (m['total_value'] as num?)?.toDouble() ?? 0,
      );
}

class VarianceItemRow {
  final String productId;
  final String productName;
  final String unit;
  final double conversionRate;
  final String conversionUnit;
  final double wasteQty;
  final double wasteValue;
  final double countDiffQty;
  final double countDiffValue;
  final double totalLossValue;

  const VarianceItemRow({
    required this.productId,
    required this.productName,
    required this.unit,
    this.conversionRate = 0,
    this.conversionUnit = '',
    required this.wasteQty,
    required this.wasteValue,
    required this.countDiffQty,
    required this.countDiffValue,
    required this.totalLossValue,
  });

  factory VarianceItemRow.fromMap(Map<String, dynamic> m) => VarianceItemRow(
        productId: (m['product_id'] ?? '').toString(),
        productName: m['product_name'] as String? ?? '(Đã xoá)',
        unit: m['unit'] as String? ?? '',
        conversionRate: (m['conversion_rate'] as num?)?.toDouble() ?? 0,
        conversionUnit: m['conversion_unit'] as String? ?? '',
        wasteQty: (m['waste_qty'] as num?)?.toDouble() ?? 0,
        wasteValue: (m['waste_value'] as num?)?.toDouble() ?? 0,
        countDiffQty: (m['count_diff_qty'] as num?)?.toDouble() ?? 0,
        countDiffValue: (m['count_diff_value'] as num?)?.toDouble() ?? 0,
        totalLossValue: (m['total_loss_value'] as num?)?.toDouble() ?? 0,
      );
}

class VarianceDayRow {
  final String day;
  final double revenue;
  final double theoreticalCogs;
  final double wasteValue;

  const VarianceDayRow({
    required this.day,
    required this.revenue,
    required this.theoreticalCogs,
    required this.wasteValue,
  });

  double get foodCostPct =>
      revenue > 0 ? (theoreticalCogs / revenue) * 100.0 : 0;

  factory VarianceDayRow.fromMap(Map<String, dynamic> m) => VarianceDayRow(
        day: m['day'] as String? ?? '',
        revenue: (m['revenue'] as num?)?.toDouble() ?? 0,
        theoreticalCogs: (m['theoretical_cogs'] as num?)?.toDouble() ?? 0,
        wasteValue: (m['waste_value'] as num?)?.toDouble() ?? 0,
      );
}

class VarianceReportModel {
  final double revenue;
  final double theoreticalCogs;
  final double theoreticalFoodCostPct;
  final double wasteTotal;
  final double countVarianceNet;
  final double countShortageValue;
  final double countSurplusValue;
  final double actualCogsEst;
  final double actualFoodCostPct;
  final List<WasteReasonSummary> wasteByReason;
  final List<VarianceItemRow> topVarianceItems;
  final List<VarianceDayRow> dailySeries;

  const VarianceReportModel({
    required this.revenue,
    required this.theoreticalCogs,
    required this.theoreticalFoodCostPct,
    required this.wasteTotal,
    required this.countVarianceNet,
    required this.countShortageValue,
    required this.countSurplusValue,
    required this.actualCogsEst,
    required this.actualFoodCostPct,
    this.wasteByReason = const [],
    this.topVarianceItems = const [],
    this.dailySeries = const [],
  });

  static const empty = VarianceReportModel(
    revenue: 0,
    theoreticalCogs: 0,
    theoreticalFoodCostPct: 0,
    wasteTotal: 0,
    countVarianceNet: 0,
    countShortageValue: 0,
    countSurplusValue: 0,
    actualCogsEst: 0,
    actualFoodCostPct: 0,
  );

  /// Chênh lệch tổng giữa Thực tế & Lý thuyết (dương = mất thêm ngoài định mức).
  double get totalVarianceGap => actualCogsEst - theoreticalCogs;

  /// Phần trăm chênh lệch Food Cost (điểm phần trăm).
  double get variancePctPoints => actualFoodCostPct - theoreticalFoodCostPct;

  factory VarianceReportModel.fromMap(Map<String, dynamic> m) =>
      VarianceReportModel(
        revenue: (m['revenue'] as num?)?.toDouble() ?? 0,
        theoreticalCogs: (m['theoretical_cogs'] as num?)?.toDouble() ?? 0,
        theoreticalFoodCostPct:
            (m['theoretical_food_cost_pct'] as num?)?.toDouble() ?? 0,
        wasteTotal: (m['waste_total'] as num?)?.toDouble() ?? 0,
        countVarianceNet: (m['count_variance_net'] as num?)?.toDouble() ?? 0,
        countShortageValue:
            (m['count_shortage_value'] as num?)?.toDouble() ?? 0,
        countSurplusValue: (m['count_surplus_value'] as num?)?.toDouble() ?? 0,
        actualCogsEst: (m['actual_cogs_est'] as num?)?.toDouble() ?? 0,
        actualFoodCostPct: (m['actual_food_cost_pct'] as num?)?.toDouble() ?? 0,
        wasteByReason: [
          for (final x in (m['waste_by_reason'] as List? ?? const []))
            WasteReasonSummary.fromMap(Map<String, dynamic>.from(x as Map)),
        ],
        topVarianceItems: [
          for (final x in (m['top_variance_items'] as List? ?? const []))
            VarianceItemRow.fromMap(Map<String, dynamic>.from(x as Map)),
        ],
        dailySeries: [
          for (final x in (m['daily_series'] as List? ?? const []))
            VarianceDayRow.fromMap(Map<String, dynamic>.from(x as Map)),
        ],
      );
}

// ── 2. Menu Engineering (Ma trận 4 nhóm F&B: Star / Plowhorse / Puzzle / Dog)

enum MenuEngineeringGroup { star, plowhorse, puzzle, dog }

class MenuEngineeringItem {
  final String productId;
  final String productName;
  final String category;
  final bool hasRecipe;
  final double qtySold;
  final double revenue;
  final double unitPrice;
  final double unitCost;
  final double unitMargin;
  final double totalProfit;
  final double foodCostPct;
  final MenuEngineeringGroup group;

  const MenuEngineeringItem({
    required this.productId,
    required this.productName,
    required this.category,
    required this.hasRecipe,
    required this.qtySold,
    required this.revenue,
    required this.unitPrice,
    required this.unitCost,
    required this.unitMargin,
    required this.totalProfit,
    required this.foodCostPct,
    required this.group,
  });

  String get groupLabel => switch (group) {
        MenuEngineeringGroup.star => 'Ngôi sao',
        MenuEngineeringGroup.plowhorse => 'Bò sữa',
        MenuEngineeringGroup.puzzle => 'Dấu hỏi',
        MenuEngineeringGroup.dog => 'Cần xem lại',
      };

  String get advice => switch (group) {
        MenuEngineeringGroup.star =>
          'Bán chạy + lãi cao — giữ ổn định chất lượng và vị trí nổi bật trên menu.',
        MenuEngineeringGroup.plowhorse =>
          'Bán chạy nhưng lãi/món thấp (FC ${foodCostPct.toStringAsFixed(0)}%) — cân nhắc tăng giá nhẹ hoặc rà lại định lượng.',
        MenuEngineeringGroup.puzzle =>
          'Lãi cao nhưng ít khách gọi — đẩy combo, ảnh đẹp hoặc nhắc nhân viên gợi ý.',
        MenuEngineeringGroup.dog =>
          'Bán chậm và lãi thấp — xem xét tối ưu công thức hoặc tinh gọn khỏi thực đơn.',
      };

  static MenuEngineeringGroup parseGroup(String raw) => switch (raw) {
        'star' => MenuEngineeringGroup.star,
        'plowhorse' => MenuEngineeringGroup.plowhorse,
        'puzzle' => MenuEngineeringGroup.puzzle,
        _ => MenuEngineeringGroup.dog,
      };

  factory MenuEngineeringItem.fromMap(Map<String, dynamic> m) =>
      MenuEngineeringItem(
        productId: (m['product_id'] ?? '').toString(),
        productName: m['product_name'] as String? ?? '',
        category: m['category'] as String? ?? 'Khác',
        hasRecipe: m['has_recipe'] as bool? ?? false,
        qtySold: (m['qty_sold'] as num?)?.toDouble() ?? 0,
        revenue: (m['revenue'] as num?)?.toDouble() ?? 0,
        unitPrice: (m['unit_price'] as num?)?.toDouble() ?? 0,
        unitCost: (m['unit_cost'] as num?)?.toDouble() ?? 0,
        unitMargin: (m['unit_margin'] as num?)?.toDouble() ?? 0,
        totalProfit: (m['total_profit'] as num?)?.toDouble() ?? 0,
        foodCostPct: (m['food_cost_pct'] as num?)?.toDouble() ?? 0,
        group: parseGroup(m['group'] as String? ?? 'dog'),
      );
}

class MenuEngineeringReport {
  final double popularityThreshold;
  final double marginThreshold;
  final List<MenuEngineeringItem> items;

  const MenuEngineeringReport({
    required this.popularityThreshold,
    required this.marginThreshold,
    required this.items,
  });

  static const empty = MenuEngineeringReport(
    popularityThreshold: 0,
    marginThreshold: 0,
    items: [],
  );

  int countBy(MenuEngineeringGroup g) => items.where((e) => e.group == g).length;

  factory MenuEngineeringReport.fromMap(Map<String, dynamic> m) =>
      MenuEngineeringReport(
        popularityThreshold:
            (m['popularity_threshold'] as num?)?.toDouble() ?? 0,
        marginThreshold: (m['margin_threshold'] as num?)?.toDouble() ?? 0,
        items: [
          for (final x in (m['items'] as List? ?? const []))
            MenuEngineeringItem.fromMap(Map<String, dynamic>.from(x as Map)),
        ],
      );
}

// ── 3. Lô sắp hết hạn (HSD / FEFO) ───────────────────────────────────────────

class ExpiringBatchItem {
  final String source; // 'purchase' | 'production'
  final String batchId;
  final String productId;
  final String productName;
  final String unit;
  final double currentStock;
  final double batchQty;
  final String expiryDate;
  final int daysLeft;
  final String referenceLabel;

  const ExpiringBatchItem({
    required this.source,
    required this.batchId,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.currentStock,
    required this.batchQty,
    required this.expiryDate,
    required this.daysLeft,
    required this.referenceLabel,
  });

  bool get isExpired => daysLeft < 0;
  bool get isToday => daysLeft == 0;
  bool get isUrgent => daysLeft <= 3;

  String get statusLabel {
    if (daysLeft < 0) return 'Quá hạn ${daysLeft.abs()} ngày';
    if (daysLeft == 0) return 'Hết hạn hôm nay';
    return 'Còn $daysLeft ngày';
  }

  factory ExpiringBatchItem.fromMap(Map<String, dynamic> m) =>
      ExpiringBatchItem(
        source: m['source'] as String? ?? 'purchase',
        batchId: (m['batch_id'] ?? '').toString(),
        productId: (m['product_id'] ?? '').toString(),
        productName: m['product_name'] as String? ?? '',
        unit: m['unit'] as String? ?? '',
        currentStock: (m['current_stock'] as num?)?.toDouble() ?? 0,
        batchQty: (m['batch_qty'] as num?)?.toDouble() ?? 0,
        expiryDate: (m['expiry_date'] ?? '').toString(),
        daysLeft: (m['days_left'] as num?)?.toInt() ?? 0,
        referenceLabel: m['reference_label'] as String? ?? '',
      );
}

// ── 4. Gợi ý đặt hàng (Par Level + Days of Supply) ──────────────────────────

class ReorderSuggestion {
  final StockItem item;
  final double dailyUsage;
  final double? daysOfSupply;
  final double suggestedQty;
  final double estimatedCost;

  const ReorderSuggestion({
    required this.item,
    required this.dailyUsage,
    required this.daysOfSupply,
    required this.suggestedQty,
    required this.estimatedCost,
  });

  static List<ReorderSuggestion> buildFrom({
    required List<StockItem> allStock,
    required Map<String, double> usage7DaysByProductId,
    String costMethod = 'latest',
  }) {
    final result = <ReorderSuggestion>[];
    for (final i in allStock) {
      if (!i.isActive) continue;
      final isKhoIng =
          i.productType == 'ingredient' || i.productType == 'semi_finished';
      if (!isKhoIng) continue;
      final hasMin = i.minStock > 0;
      final hasPar = i.parStock > 0;
      if (!hasMin && !hasPar) continue;

      final threshold = hasMin ? i.minStock : (i.parStock * 0.4);
      if (i.stockQty > threshold) continue;

      final dailyUsage = (usage7DaysByProductId[i.id] ?? 0) / 7.0;
      final double? dos = dailyUsage > 0.0001
          ? (i.stockQty > 0 ? i.stockQty / dailyUsage : 0.0)
          : null;

      final targetStock = hasPar
          ? i.parStock
          : (dailyUsage > 0 ? dailyUsage * 7.0 : i.minStock * 2.0);
      final rawNeed = targetStock - (i.stockQty > 0 ? i.stockQty : 0);
      final suggested = rawNeed > 0 ? rawNeed.ceilToDouble() : 1.0;
      final unitCost = effectiveUnitCost(
        i.costPriceLatest,
        i.costPrice,
        method: costMethod,
      );

      result.add(ReorderSuggestion(
        item: i,
        dailyUsage: dailyUsage,
        daysOfSupply: dos,
        suggestedQty: suggested,
        estimatedCost: suggested * unitCost,
      ));
    }

    result.sort((a, b) {
      if (a.item.stockQty <= 0 && b.item.stockQty > 0) return -1;
      if (b.item.stockQty <= 0 && a.item.stockQty > 0) return 1;
      final aDos = a.daysOfSupply ?? 999;
      final bDos = b.daysOfSupply ?? 999;
      return aDos.compareTo(bDos);
    });
    return result;
  }
}

// ── 5. Kiểm kê kho: Lịch sử phiên & Chi tiết dòng ───────────────────────────

class StockCountRecord {
  final String id;
  final String status;
  final bool isBlind;
  final String? note;
  final String? countedBy;
  final String? confirmedBy;
  final double totalVarianceValue;
  final String createdAt;
  final String? confirmedAt;

  const StockCountRecord({
    required this.id,
    required this.status,
    this.isBlind = false,
    this.note,
    this.countedBy,
    this.confirmedBy,
    this.totalVarianceValue = 0,
    required this.createdAt,
    this.confirmedAt,
  });

  factory StockCountRecord.fromMap(Map<String, dynamic> m) => StockCountRecord(
        id: m['id'] as String,
        status: m['status'] as String? ?? 'draft',
        isBlind: m['is_blind'] as bool? ?? false,
        note: m['note'] as String?,
        countedBy: m['counted_by'] as String?,
        confirmedBy: m['confirmed_by'] as String?,
        totalVarianceValue:
            (m['total_variance_value'] as num?)?.toDouble() ?? 0,
        createdAt: m['created_at'] as String? ?? '',
        confirmedAt: m['confirmed_at'] as String?,
      );
}

class StockCountItemDetail {
  final String id;
  final String productId;
  final String productName;
  final String unit;
  final double conversionRate;
  final String conversionUnit;
  final double systemQty;
  final double actualQty;
  final double unitCostSnapshot;
  final double varianceValue;

  const StockCountItemDetail({
    required this.id,
    required this.productId,
    required this.productName,
    required this.unit,
    this.conversionRate = 0,
    this.conversionUnit = '',
    required this.systemQty,
    required this.actualQty,
    required this.unitCostSnapshot,
    required this.varianceValue,
  });

  double get diff => actualQty - systemQty;
}

// ── 6. Modifier gắn định lượng công thức (Size M/L, Thêm shot...) ───────────

class ProductModifierRecipeRule {
  final String id;
  final String groupName;
  final String name;
  final double priceAdjust;
  final double? recipeMultiplier;
  final String? extraIngredientId;
  final double? extraIngredientQty;
  final String? extraIngredientUnit;

  const ProductModifierRecipeRule({
    required this.id,
    required this.groupName,
    required this.name,
    required this.priceAdjust,
    this.recipeMultiplier,
    this.extraIngredientId,
    this.extraIngredientQty,
    this.extraIngredientUnit,
  });

  bool get hasRule =>
      (recipeMultiplier != null && recipeMultiplier! > 0 && recipeMultiplier != 1.0) ||
      (extraIngredientId != null && (extraIngredientQty ?? 0) > 0);

  factory ProductModifierRecipeRule.fromMap(Map<String, dynamic> m) =>
      ProductModifierRecipeRule(
        id: m['id'] as String,
        groupName: m['group_name'] as String? ?? 'Mặc định',
        name: m['name'] as String? ?? '',
        priceAdjust: (m['price_adjust'] as num?)?.toDouble() ?? 0,
        recipeMultiplier: (m['recipe_multiplier'] as num?)?.toDouble(),
        extraIngredientId: m['extra_ingredient_id'] as String?,
        extraIngredientQty: (m['extra_ingredient_qty'] as num?)?.toDouble(),
        extraIngredientUnit: m['extra_ingredient_unit'] as String?,
      );
}

// ── 7. Tổng hợp nguyên liệu xuất bếp cho các lệnh SX trong ngày (Prep List) ─

class PrepIngredientSummary {
  final String ingredientId;
  final String ingredientName;
  final String stockUnit;
  final double conversionRate;
  final String conversionUnit;
  final double totalRequiredInStockUnit;
  final double availableStock;

  const PrepIngredientSummary({
    required this.ingredientId,
    required this.ingredientName,
    required this.stockUnit,
    this.conversionRate = 0,
    this.conversionUnit = '',
    required this.totalRequiredInStockUnit,
    required this.availableStock,
  });

  bool get isShortage => availableStock < totalRequiredInStockUnit;
  double get shortage =>
      isShortage ? totalRequiredInStockUnit - availableStock : 0;

  static List<PrepIngredientSummary> aggregate({
    required List<ProductionOrderModel> orders,
    required Map<String, RecipeModel> recipesById,
    required Map<String, StockItem> stockById,
  }) {
    final activeOrders = orders.where(
      (o) => o.status == 'pending' || o.status == 'in_progress',
    );
    final needById = <String, double>{};
    final nameById = <String, String>{};
    final unitById = <String, String>{};

    for (final order in activeOrders) {
      final recipe = recipesById[order.recipeId];
      if (recipe == null) continue;
      for (final ing in recipe.ingredients) {
        final ingId = ing.ingredientId;
        if (ingId == null || ingId.isEmpty) continue;
        final stock = stockById[ingId];
        final prodUnit = stock?.unit ?? ing.productUnit;
        final convRate = stock?.conversionRate ?? ing.conversionRate;
        final convUnit = stock?.conversionUnit ?? ing.conversionUnit;
        final need = convertRecipeIngredientQty(
          ing.actualQuantity * order.quantity,
          ing.unit,
          prodUnit.isEmpty ? ing.unit : prodUnit,
          conversionRate: convRate,
          conversionUnit: convUnit,
        );
        needById[ingId] = (needById[ingId] ?? 0) + need;
        nameById[ingId] = stock?.name ?? ing.ingredientName ?? 'Nguyên liệu';
        unitById[ingId] = prodUnit.isEmpty ? ing.unit : prodUnit;
      }
    }

    final list = <PrepIngredientSummary>[];
    needById.forEach((id, need) {
      final s = stockById[id];
      list.add(PrepIngredientSummary(
        ingredientId: id,
        ingredientName: nameById[id] ?? 'Nguyên liệu',
        stockUnit: unitById[id] ?? '',
        conversionRate: s?.conversionRate ?? 0,
        conversionUnit: s?.conversionUnit ?? '',
        totalRequiredInStockUnit: need,
        availableStock: s?.stockQty ?? 0,
      ));
    });
    list.sort((a, b) {
      if (a.isShortage != b.isShortage) return a.isShortage ? -1 : 1;
      return a.ingredientName.compareTo(b.ingredientName);
    });
    return list;
  }
}

// ── 8. Phiếu chuyển kho nội bộ giữa chi nhánh cùng Chủ quán ─────────────────

class StockTransferItemRecord {
  final String id;
  final String productName;
  final double quantity;
  final String unit;
  final double unitCost;
  final double subtotal;

  const StockTransferItemRecord({
    required this.id,
    required this.productName,
    required this.quantity,
    required this.unit,
    required this.unitCost,
    required this.subtotal,
  });

  factory StockTransferItemRecord.fromMap(Map<String, dynamic> m) =>
      StockTransferItemRecord(
        id: m['id'] as String,
        productName: m['product_name'] as String? ?? '',
        quantity: (m['quantity'] as num?)?.toDouble() ?? 0,
        unit: m['unit'] as String? ?? '',
        unitCost: (m['unit_cost'] as num?)?.toDouble() ?? 0,
        subtotal: (m['subtotal'] as num?)?.toDouble() ?? 0,
      );
}

class StockTransferRecord {
  final String id;
  final String fromStoreId;
  final String toStoreId;
  final String transferNumber;
  final String status;
  final double totalValue;
  final String? note;
  final String? createdBy;
  final String createdAt;
  final List<StockTransferItemRecord> items;

  const StockTransferRecord({
    required this.id,
    required this.fromStoreId,
    required this.toStoreId,
    required this.transferNumber,
    required this.status,
    required this.totalValue,
    this.note,
    this.createdBy,
    required this.createdAt,
    this.items = const [],
  });

  factory StockTransferRecord.fromMap(
    Map<String, dynamic> m, {
    List<StockTransferItemRecord> items = const [],
  }) =>
      StockTransferRecord(
        id: m['id'] as String,
        fromStoreId: m['from_store_id'] as String? ?? '',
        toStoreId: m['to_store_id'] as String? ?? '',
        transferNumber: m['transfer_number'] as String? ?? '',
        status: m['status'] as String? ?? 'completed',
        totalValue: (m['total_value'] as num?)?.toDouble() ?? 0,
        note: m['note'] as String?,
        createdBy: m['created_by'] as String?,
        createdAt: m['created_at'] as String? ?? '',
        items: items,
      );
}
