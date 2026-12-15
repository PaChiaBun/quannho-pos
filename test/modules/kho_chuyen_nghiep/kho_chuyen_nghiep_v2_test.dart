import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quannho_pos/core/models/product_model.dart';
import 'package:quannho_pos/core/providers/app_providers.dart';
import 'package:quannho_pos/core/repositories/core_product_repository.dart';
import 'package:quannho_pos/core/services/staff_service.dart';
import 'package:quannho_pos/core/utils/quantity_formatter.dart';
import 'package:quannho_pos/modules/kho/providers/kho_providers.dart';
import 'package:quannho_pos/modules/kho/repository/kho_repository.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/providers/kho_chuyen_nghiep_providers.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/repository/kho_chuyen_nghiep_repository.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/ingredient_list_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/kho_chuyen_nghiep_dashboard_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/kho_chuyen_nghiep_report_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/kho_chuyen_nghiep_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/production_order_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/recipe_detail_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/recipe_form_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/recipe_list_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/stock_count_history_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/stock_count_screen.dart';
import 'package:quannho_pos/modules/kho_chuyen_nghiep/screens/stock_waste_screen.dart';

class _FakeKhoProRepository extends KhoProRepository {
  _FakeKhoProRepository() : super(CoreProductRepository.instance);

  @override
  Future<double> getMaxServings(RecipeModel recipe) async => 12;

  @override
  Future<String> fetchCostMethod() async => 'wac';

  @override
  Future<List<RecipeModel>> fetchRecipes() async => [_sampleRecipe()];

  @override
  Future<List<ProductionOrderModel>> fetchProductionOrders({
    String? status,
    DateTime? date,
    DateTime? from,
    DateTime? to,
  }) async =>
      [_sampleOrder()];

  @override
  Future<List<ExpiringBatchItem>> fetchExpiringBatches({
    int daysAhead = 7,
  }) async =>
      [_sampleExpiring()];

  @override
  Future<Map<String, double>> fetchUsage7DaysByProduct() async => {
        'ing-milk': 14.0,
      };

  @override
  Future<({StockCountRecord count, List<Map<String, dynamic>> items})?>
      fetchLatestDraftStockCount() async => null;

  @override
  Future<List<Map<String, dynamic>>> fetchRecentWaste({int limit = 20}) async =>
      const [];

  @override
  Future<List<ProductModifierRecipeRule>> fetchProductModifiers(
    String productId,
  ) async =>
      const [];

  @override
  Future<VarianceReportModel> fetchVarianceReport({
    required DateTime from,
    required DateTime to,
  }) async =>
      VarianceReportModel.empty;

  @override
  Future<MenuEngineeringReport> fetchMenuEngineering({
    required DateTime from,
    required DateTime to,
  }) async =>
      MenuEngineeringReport.empty;

  @override
  Future<List<StockCountRecord>> fetchStockCountRecords({
    int limit = 40,
  }) async =>
      [
        const StockCountRecord(
          id: 'sc-1',
          status: 'confirmed',
          isBlind: true,
          note: 'Kiểm cuối tuần',
          countedBy: 'Minh Bếp',
          confirmedBy: 'Chủ quán',
          totalVarianceValue: -125000,
          createdAt: '2026-12-13T05:00:00Z',
          confirmedAt: '2026-12-13T05:30:00Z',
        ),
        const StockCountRecord(
          id: 'sc-2',
          status: 'draft',
          isBlind: true,
          note: 'Nhân viên gửi chờ duyệt',
          countedBy: 'Lan Bar',
          createdAt: '2026-12-13T06:00:00Z',
        ),
      ];
}

StockItem _sampleIngredient({
  String id = 'ing-milk',
  String name = 'Sữa tươi nguyên kem',
  double stockQty = 2.0,
  double minStock = 5.0,
  double parStock = 12.0,
  double costPrice = 32000,
  double costPriceLatest = 35000,
  double conversionRate = 1000,
  String conversionUnit = 'ml',
}) =>
    StockItem(
      id: id,
      name: name,
      unit: 'hộp',
      productType: 'ingredient',
      stockQty: stockQty,
      minStock: minStock,
      parStock: parStock,
      sellPrice: 0,
      costPrice: costPrice,
      costPriceLatest: costPriceLatest,
      conversionRate: conversionRate,
      conversionUnit: conversionUnit,
      isActive: true,
    );

StockItem _samplePosDrink() => const StockItem(
      id: 'pos-latte',
      name: 'Latte Nóng',
      unit: 'ly',
      productType: 'finished',
      stockQty: 0,
      minStock: 0,
      sellPrice: 45000,
      costPrice: 12000,
      isActive: true,
    );

RecipeModel _sampleRecipe() => RecipeModel(
      id: 'rec-1',
      storeId: 'store-1',
      name: 'Cốt trà đen đặc biệt',
      category: 'Đồ uống',
      servingSize: 10,
      servingUnit: 'lít',
      posProductId: 'semi-tea',
      sopSteps: const [
        'Đun sôi 10 lít nước ở 95°C',
        'Ủ 500g trà đen trong 12 phút rồi lọc bã',
        'Làm nguội nhanh và dán nhãn HSD 24 giờ',
      ],
      shelfLifeHours: 24,
      createdAt: '2026-12-13T00:00:00Z',
      ingredients: const [
        RecipeIngredientModel(
          id: 'ri-1',
          recipeId: 'rec-1',
          ingredientId: 'ing-milk',
          ingredientName: 'Trà đen khô',
          quantity: 500,
          unit: 'g',
          yieldFactor: 1.0,
          ingredientCostLatest: 80000,
          productUnit: 'gói',
          conversionRate: 500,
          conversionUnit: 'g',
        ),
      ],
    );

ProductionOrderModel _sampleOrder({String status = 'pending'}) =>
    ProductionOrderModel(
      id: 'po-1',
      storeId: 'store-1',
      recipeId: 'rec-1',
      recipeName: 'Cốt trà đen đặc biệt',
      quantity: 2,
      status: status,
      scheduledDate: '2026-12-13',
      createdAt: DateTime.now().toIso8601String(),
    );

ExpiringBatchItem _sampleExpiring() => const ExpiringBatchItem(
      source: 'purchase',
      batchId: 'b-1',
      productId: 'ing-milk',
      productName: 'Sữa tươi nguyên kem',
      unit: 'hộp',
      currentStock: 2,
      batchQty: 5,
      expiryDate: '2026-12-15',
      daysLeft: 2,
      referenceLabel: 'PO-261213',
    );

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('KhoProPerms & StaffService phân quyền chi tiết', () {
    test('Owner và Manager có đủ 4 quyền kho_pro (kể cả view_cost & approve_count)', () {
      final ownerPerms = KhoProPerms.fromActions(
        kDefaultActionPerms['owner']!.toSet(),
      );
      final managerPerms = KhoProPerms.fromActions(
        kDefaultActionPerms['manager']!.toSet(),
      );

      expect(ownerPerms.canViewCost, isTrue);
      expect(ownerPerms.canManageRecipe, isTrue);
      expect(ownerPerms.canProductionWaste, isTrue);
      expect(ownerPerms.canApproveCount, isTrue);

      expect(managerPerms.canViewCost, isTrue);
      expect(managerPerms.canApproveCount, isTrue);
    });

    test('Bếp/Bar/Kho KHÔNG mặc định xem được giá vốn hay duyệt kiểm kê', () {
      for (final role in ['kitchen', 'barista', 'stock']) {
        final derived = StaffService.deriveActionPermsFromModules(
          ['kho', 'kho_pro'],
          roleName: role,
        );
        final perms = KhoProPerms.fromActions(derived);
        expect(perms.canProductionWaste, isTrue, reason: '$role làm SX/hao hụt');
        expect(perms.canViewCost, isFalse, reason: '$role phải ẩn giá vốn');
        expect(perms.canApproveCount, isFalse, reason: '$role phải kiểm mù');
      }
    });
  });

  group('QuantityFormatter v2 (WAC/Latest, 2 đơn vị kiểm kê, cảnh báo tăng giá)', () {
    test('effectiveUnitCost chọn đúng theo phương pháp và fallback an toàn', () {
      expect(effectiveUnitCost(35000, 30000, method: 'latest'), 35000);
      expect(effectiveUnitCost(35000, 30000, method: 'wac'), 30000);
      expect(effectiveUnitCost(0, 30000, method: 'latest'), 30000);
      expect(effectiveUnitCost(35000, 0, method: 'wac'), 35000);
    });

    test('splitStockUnits và combineStockUnits khép kín không sai số', () {
      final parts = splitStockUnits(2.5, 1000);
      expect(parts.whole, 2);
      expect(parts.sub, closeTo(500, 0.01));
      expect(
        combineStockUnits(parts.whole.toDouble(), parts.sub, 1000),
        closeTo(2.5, 0.001),
      );
    });

    test('purchasePriceChangePct tính chính xác % tăng/giảm giá nhập', () {
      expect(purchasePriceChangePct(100000, 115000), closeTo(15.0, 0.01));
      expect(purchasePriceChangePct(100000, 85000), closeTo(-15.0, 0.01));
      expect(purchasePriceChangePct(0, 50000), isNull);
    });
  });

  group('Models nghiệp vụ Kho Pro v2', () {
    test('RecipeModel.costPerSingleUnit chia đúng theo khẩu phần mẻ', () {
      final r = _sampleRecipe(); // 500g = 1 gói = 80,000đ / 10 lít -> 8,000đ/lít
      expect(r.costPerServing, closeTo(80000, 0.01));
      expect(r.costPerSingleUnit, closeTo(8000, 0.01));
    });

    test('ReorderSuggestion.buildFrom tính Days-of-Supply và số đặt theo Par Level', () {
      final milk = _sampleIngredient(stockQty: 2, minStock: 5, parStock: 12);
      final pos = _samplePosDrink();
      final list = ReorderSuggestion.buildFrom(
        allStock: [milk, pos],
        usage7DaysByProductId: {'ing-milk': 14.0}, // 2 hộp/ngày
        costMethod: 'wac',
      );
      expect(list, hasLength(1));
      final s = list.first;
      expect(s.item.id, 'ing-milk');
      expect(s.dailyUsage, closeTo(2.0, 0.01));
      expect(s.daysOfSupply, closeTo(1.0, 0.01)); // 2 / 2 = 1 ngày
      expect(s.suggestedQty, 10); // Par 12 - tồn 2 = 10
      expect(s.estimatedCost, 320000); // 10 * 32,000 WAC
    });

    test('PrepIngredientSummary.aggregate gom đúng lệnh pending và báo thiếu NL', () {
      final r = _sampleRecipe(); // 500g trà = 1 gói / mẻ
      final orders = [
        _sampleOrder(status: 'pending'), // 2 mẻ = 2 gói
        _sampleOrder(status: 'done'), // bỏ qua
      ];
      final stock = [
        _sampleIngredient(
          id: 'ing-milk',
          name: 'Trà đen khô',
          stockQty: 1.5,
          conversionRate: 500,
          conversionUnit: 'g',
        ),
      ];
      final summary = PrepIngredientSummary.aggregate(
        orders: orders,
        recipesById: {r.id: r},
        stockById: {stock.first.id: stock.first},
      );
      expect(summary, hasLength(1));
      expect(summary.first.totalRequiredInStockUnit, closeTo(2.0, 0.01));
      expect(summary.first.isShortage, isTrue);
    });

    test('VarianceReportModel & MenuEngineeringReport parse đúng payload RPC', () {
      final vr = VarianceReportModel.fromMap({
        'revenue': 1000000,
        'theoretical_cogs': 280000,
        'theoretical_food_cost_pct': 28.0,
        'waste_total': 15000,
        'count_variance_net': -20000,
        'count_shortage_value': 20000,
        'count_surplus_value': 0,
        'actual_cogs_est': 315000,
        'actual_food_cost_pct': 31.5,
        'waste_by_reason': [
          {'reason': 'expired', 'count': 2, 'total_value': 15000},
        ],
        'top_variance_items': [
          {
            'product_id': 'ing-milk',
            'product_name': 'Sữa tươi',
            'unit': 'hộp',
            'waste_qty': 0.5,
            'waste_value': 15000,
            'count_diff_qty': -0.5,
            'count_diff_value': -20000,
            'total_loss_value': 35000,
          },
        ],
      });
      expect(vr.revenue, 1000000);
      expect(vr.totalVarianceGap, 35000);
      expect(vr.actualFoodCostPct, 31.5);
      expect(vr.wasteByReason, hasLength(1));
      expect(vr.topVarianceItems.first.productName, 'Sữa tươi');

      final bcg = MenuEngineeringReport.fromMap({
        'popularity_threshold': 10,
        'margin_threshold': 20000,
        'items': [
          {
            'product_id': 'p1',
            'product_name': 'Trà Sữa Signature',
            'qty_sold': 30,
            'revenue': 1200000,
            'unit_price': 40000,
            'unit_cost': 12000,
            'unit_margin': 28000,
            'total_profit': 840000,
            'food_cost_pct': 30.0,
            'group': 'star',
          },
          {
            'product_id': 'p2',
            'product_name': 'Nước Suối',
            'qty_sold': 4,
            'revenue': 40000,
            'unit_price': 10000,
            'unit_cost': 7000,
            'unit_margin': 3000,
            'total_profit': 12000,
            'food_cost_pct': 70.0,
            'group': 'dog',
          },
        ],
      });
      expect(bcg.countBy(MenuEngineeringGroup.star), 1);
      expect(bcg.countBy(MenuEngineeringGroup.dog), 1);
    });
  });

  group('Responsive & Permission Widget Tests (Mobile 360px & Tablet 1024px)', () {
    List<dynamic> baseOverrides({required KhoProPerms perms}) {
      final milk = _sampleIngredient();
      final pos = _samplePosDrink();
      return [
        khoProRepositoryProvider.overrideWithValue(_FakeKhoProRepository()),
        khoProPermsProvider.overrideWithValue(perms),
        khoCostMethodProvider.overrideWith((ref) async => 'wac'),
        recipesProvider.overrideWith((ref) async => [_sampleRecipe()]),
        todayProductionOrdersProvider.overrideWith((ref) async => [_sampleOrder()]),
        productionOrdersByDateProvider.overrideWith((ref) async => [_sampleOrder()]),
        allStockProvider.overrideWith((ref) => Stream.value([milk, pos])),
        allProductsProvider.overrideWith(
          (ref) => Stream.value([
            ProductModel(
              id: pos.id,
              storeId: 'store-1',
              name: pos.name,
              unit: pos.unit,
              productType: pos.productType,
              stockQty: pos.stockQty,
              minStock: pos.minStock,
              sellPrice: pos.sellPrice,
              costPrice: pos.costPrice,
              stationCode: 'bep_bar',
              isAvailable: true,
              isActive: true,
              isDeleted: false,
            ),
          ]),
        ),
        expiringBatchesProvider.overrideWith((ref) async => [_sampleExpiring()]),
        reorderSuggestionsProvider.overrideWith(
          (ref) async => ReorderSuggestion.buildFrom(
            allStock: [milk, pos],
            usage7DaysByProductId: {'ing-milk': 14.0},
            costMethod: 'wac',
          ),
        ),
        sellPriceMapProvider.overrideWith((ref) async => {'pos-latte': 45000}),
        recipeProductIdsProvider.overrideWith((ref) async => const <String>{}),
        stockCountRecordsProvider.overrideWith(
          (ref) async => _FakeKhoProRepository().fetchStockCountRecords(),
        ),
      ];
    }

    testWidgets('KhoProDashboardScreen mobile 360px không overflow, hiện HSD & Par Level', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.full).cast(),
          child: const MaterialApp(home: Scaffold(body: KhoProDashboardScreen())),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Cảnh báo HSD'), findsOneWidget);
      expect(find.textContaining('Cần đặt hàng'), findsOneWidget);
      expect(find.textContaining('2 mẻ'), findsOneWidget);
      expect(find.textContaining('Giá vốn: Bình quân gia quyền (WAC)'), findsOneWidget);
    });

    testWidgets('KhoProScreen tablet 1024px hiện panel phải tương tác, không overflow', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.full).cast(),
          child: const MaterialApp(home: KhoProScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Thao tác nhanh'), findsOneWidget);
      expect(find.text('Tình trạng kho'), findsOneWidget);
      expect(find.text('Chuyển kho chuỗi'), findsOneWidget);
    });

    testWidgets('KhoProReportScreen khoá tab giá vốn khi nhân viên không có kho_pro.view_cost', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.restricted).cast(),
          child: const MaterialApp(home: KhoProReportScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Giá vốn & Food Cost đang được bảo vệ'), findsOneWidget);
    });

    testWidgets('RecipeDetailScreen mặc định chế độ Bếp/SOP và ẩn giá vốn khi thiếu quyền', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.restricted).cast(),
          child: MaterialApp(
            home: RecipeDetailScreen(recipe: _sampleRecipe(), sellPrice: 45000),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('×2'), findsOneWidget);
      expect(find.textContaining('Đun sôi 10 lít nước'), findsOneWidget);
      expect(find.text('Food Cost Ratio'), findsNothing);
    });

    testWidgets('IngredientListScreen, RecipeListScreen, RecipeFormScreen, ProductionOrderScreen 360px 0 overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      for (final screen in [
        const Scaffold(body: IngredientListScreen()),
        const Scaffold(body: RecipeListScreen()),
        RecipeFormScreen(existing: _sampleRecipe()),
        const Scaffold(body: ProductionOrderScreen()),
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: baseOverrides(perms: KhoProPerms.full).cast(),
            child: MaterialApp(home: screen),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'No overflow in ${screen.runtimeType}');
      }
    });

    testWidgets('StockCountScreen (2-unit + blind), StockCountHistoryScreen, StockWasteScreen 360px 0 overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // 1. StockCountScreen với nhân viên bị ép Kiểm mù
      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.restricted).cast(),
          child: const MaterialApp(home: StockCountScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Kiểm mù'), findsWidgets);

      // 2. StockCountHistoryScreen với Chủ quán (có cả phiếu đã chốt lẫn nháp chờ duyệt)
      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.full).cast(),
          child: const MaterialApp(home: StockCountHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Đã chốt'), findsOneWidget);
      expect(find.text('Nháp'), findsOneWidget);

      // 3. StockWasteScreen prefill từ HSD hết hạn
      await tester.pumpWidget(
        ProviderScope(
          overrides: baseOverrides(perms: KhoProPerms.full).cast(),
          child: const MaterialApp(
            home: StockWasteScreen(
              initialProductId: 'ing-milk',
              initialReason: 'expired',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Sữa tươi nguyên kem'), findsOneWidget);
    });
  });
}
