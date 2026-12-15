import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/providers/permission_provider.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../kho/providers/kho_providers.dart';
import '../../kho/repository/kho_repository.dart';
import '../repository/kho_chuyen_nghiep_repository.dart';

// ─────────────────────────────────────────────────────────────────────────────
// PROVIDERS — Kho Hàng Chuyên Nghiệp v2
// ─────────────────────────────────────────────────────────────────────────────

final khoProRepositoryProvider = Provider<KhoProRepository>((ref) {
  final productRepo = ref.watch(productRepositoryProvider);
  return KhoProRepository(productRepo);
});

/// Quyền chi tiết Kho Chuyên Nghiệp (ẩn giá vốn với nhân viên thường)
final khoProPermsProvider = Provider<KhoProPerms>((ref) {
  final permsAsync = ref.watch(userActionPermsProvider);
  return permsAsync.when(
    data: (actions) => KhoProPerms.fromActions(actions),
    loading: () => KhoProPerms.restricted,
    error: (_, _) => KhoProPerms.restricted,
  );
});

/// Phương pháp tính giá vốn của quán ('latest' | 'wac')
final khoCostMethodProvider = FutureProvider.autoDispose<String>((ref) {
  return ref.read(khoProRepositoryProvider).fetchCostMethod();
});

final recipesProvider = FutureProvider.autoDispose<List<RecipeModel>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchRecipes();
});

final productionOrdersProvider =
    FutureProvider.autoDispose<List<ProductionOrderModel>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchProductionOrders();
});

/// Notifier giữ ngày đang chọn trong ProductionOrderScreen
class _ProductionDateNotifier extends Notifier<DateTime> {
  @override
  DateTime build() => DateTime.now();

  void setDate(DateTime date) => state = date;
}

/// Provider ngày — dùng NotifierProvider (Riverpod v3)
final productionSelectedDateProvider =
    NotifierProvider<_ProductionDateNotifier, DateTime>(
  _ProductionDateNotifier.new,
);

/// Provider fetch lệnh SX theo ngày đang chọn
final productionOrdersByDateProvider =
    FutureProvider<List<ProductionOrderModel>>((ref) {
  final date = ref.watch(productionSelectedDateProvider);
  return ref.read(khoProRepositoryProvider).fetchProductionOrders(date: date);
});

/// Alias giữ tương thích với các nơi đã dùng todayProductionOrdersProvider
final todayProductionOrdersProvider =
    FutureProvider.autoDispose<List<ProductionOrderModel>>((ref) {
  return ref.read(khoProRepositoryProvider)
      .fetchProductionOrders(date: DateTime.now());
});

/// Map posProductId → sell_price — dùng cho tính margin công thức
final sellPriceMapProvider =
    FutureProvider.autoDispose<Map<String, double>>((ref) async {
  final recipes = await ref.watch(recipesProvider.future);
  final ids = recipes
      .where((r) => r.posProductId?.isNotEmpty == true)
      .map((r) => r.posProductId!)
      .toList();
  return ref.read(khoProRepositoryProvider).fetchSellPriceMap(ids);
});

/// Production logs theo khoảng ngày (family provider)
final productionLogsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, ({DateTime? from, DateTime? to, String? orderId})>(
  (ref, args) {
    return ref.read(khoProRepositoryProvider).fetchProductionLogs(
      orderId: args.orderId,
      from:    args.from,
      to:      args.to,
    );
  },
);

/// Danh sách phiên kiểm kê (raw — giữ tương thích)
final stockCountsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchStockCounts();
});

/// Danh sách phiên kiểm kê dạng model chuẩn (kèm tổng tiền lệch, kiểm mù, người duyệt)
final stockCountRecordsProvider =
    FutureProvider.autoDispose<List<StockCountRecord>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchStockCountRecords();
});

/// Cảnh báo lô nhập & mẻ SX sắp hết hạn / quá hạn trong 7 ngày tới
final expiringBatchesProvider =
    FutureProvider.autoDispose<List<ExpiringBatchItem>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchExpiringBatches(daysAhead: 7);
});

/// Gợi ý đặt hàng thông minh (Par Level + Days of Supply dựa trên tiêu thụ 7 ngày)
final reorderSuggestionsProvider =
    FutureProvider.autoDispose<List<ReorderSuggestion>>((ref) async {
  final stock = await ref.watch(allStockProvider.future);
  final repo = ref.read(khoProRepositoryProvider);
  final usage7d = await repo.fetchUsage7DaysByProduct();
  final method = await repo.fetchCostMethod();
  return ReorderSuggestion.buildFrom(
    allStock: stock,
    usage7DaysByProductId: usage7d,
    costMethod: method,
  );
});

/// Danh sách món bán POS đang bật nhưng CHƯA có công thức gắn vào
final unlinkedPosProductsProvider = Provider<List<StockItem>>((ref) {
  final stock = ref.watch(allStockProvider).value ?? const <StockItem>[];
  final recipes = ref.watch(recipesProvider).value ?? const <RecipeModel>[];
  final linkedIds = {
    for (final r in recipes)
      if (r.posProductId != null && r.posProductId!.isNotEmpty) r.posProductId!,
  };
  return stock.where((s) {
    final isSellable = s.isActive &&
        s.productType != 'ingredient' &&
        s.productType != 'semi_finished' &&
        !s.isTopping;
    return isSellable && !linkedIds.contains(s.id);
  }).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
});

/// Cảnh báo 86'd mềm cho POS/Bàn (tính hoàn toàn trong RAM, 0 query bổ sung khi quán không có công thức):
/// Trả về Map posProductId → số phần tối đa đủ nấu (chỉ gồm các món có nguyên liệu tracked sắp/đã hết <= 5 phần).
final recipeLowStockMapProvider = Provider<Map<String, double>>((ref) {
  final recipeIds = ref.watch(recipeProductIdsProvider).value;
  if (recipeIds == null || recipeIds.isEmpty) return const {};
  final stock = ref.watch(allStockProvider).value;
  final recipes = ref.watch(recipesProvider).value;
  if (stock == null || recipes == null || recipes.isEmpty) return const {};

  final stockById = {for (final s in stock) s.id: s};
  final result = <String, double>{};

  for (final r in recipes) {
    final pid = r.posProductId;
    if (pid == null || pid.isEmpty || r.ingredients.isEmpty) continue;
    final linked = stockById[pid];
    if (linked == null ||
        linked.productType == 'ingredient' ||
        linked.productType == 'semi_finished') {
      continue;
    }

    double minServings = double.infinity;
    bool hasTrackedIng = false;
    final servingDiv = r.servingSize > 1 ? r.servingSize : 1.0;

    for (final ing in r.ingredients) {
      if (ing.ingredientId == null || ing.quantity <= 0) continue;
      final s = stockById[ing.ingredientId!];
      if (s == null || s.minStock <= 0) continue; // chỉ cảnh báo NL có theo dõi tồn
      hasTrackedIng = true;
      final perServingInStock = convertRecipeIngredientQty(
        ing.actualQuantity / servingDiv,
        ing.unit,
        s.unit,
        conversionRate: s.conversionRate,
        conversionUnit: s.conversionUnit,
      );
      if (perServingInStock <= 0) continue;
      final available = s.stockQty > 0 ? s.stockQty : 0.0;
      final canMake = available / perServingInStock;
      if (canMake < minServings) minServings = canMake;
    }

    if (hasTrackedIng && minServings <= 5.0) {
      result[pid] = minServings;
    }
  }
  return result;
});

/// Lịch sử phiếu chuyển kho nội bộ giữa các chi nhánh
final stockTransfersProvider =
    FutureProvider.autoDispose<List<StockTransferRecord>>((ref) {
  return ref.read(khoProRepositoryProvider).fetchStockTransfers();
});
