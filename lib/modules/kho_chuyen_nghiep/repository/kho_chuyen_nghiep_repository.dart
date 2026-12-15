import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/store_auth_service.dart';
import '../../../core/repositories/core_product_repository.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../../core/utils/server_time.dart';
import '../../../core/utils/chain_compare.dart' show ymd;
import '../../../core/utils/paged_query.dart';
import '../../kho/repository/kho_repository.dart' show StockItem;
import '../models/kho_pro_models.dart';

export '../models/kho_pro_models.dart';

// ─────────────────────────────────────────────────────────────────────────────
// MODELS & REPOSITORY — Kho Hàng Chuyên Nghiệp
// ─────────────────────────────────────────────────────────────────────────────

class RecipeIngredientModel {
  final String id;
  final String recipeId;
  final String? ingredientId;   // FK mềm → products.id
  final String? subRecipeId;    // FK mềm → recipes.id (lồng nhau)
  final double quantity;
  final String unit;
  final String? note;
  final int sortOrder;

  /// Tỷ lệ sử dụng được sau sơ chế (0.0–1.0).
  /// VD: rau 20% hao phí → yieldFactor = 0.8
  /// Số lượng thực tế trừ kho = quantity / yieldFactor
  final double yieldFactor;

  // Snapshot fields (populated at read time)
  final String? ingredientName;
  final String? subRecipeName;
  final double? subRecipeCostPerUnit;

  /// Giá vốn theo ĐƠN VỊ KHO của nguyên liệu (VD: 50.000đ/gói, 55.000đ/kg).
  /// Giá cho 1 đơn vị công thức được suy ra qua [costPerRecipeUnit].
  final double? ingredientCostLatest;
  final String productUnit;        // đơn vị kho
  final double conversionRate;     // quy cách: 1 [productUnit] = N [conversionUnit]
  final String conversionUnit;

  const RecipeIngredientModel({
    required this.id,
    required this.recipeId,
    this.ingredientId,
    this.subRecipeId,
    required this.quantity,
    required this.unit,
    this.note,
    this.sortOrder = 0,
    this.yieldFactor = 1.0,
    this.ingredientName,
    this.subRecipeName,
    this.subRecipeCostPerUnit,
    this.ingredientCostLatest,
    this.productUnit = '',
    this.conversionRate = 0,
    this.conversionUnit = '',
  });

  /// Tên hiển thị ưu tiên nguyên liệu, fallback tên công thức con
  String get displayName =>
      (ingredientName?.isNotEmpty == true ? ingredientName : subRecipeName) ?? '—';

  bool get isSubRecipe => (ingredientId == null || ingredientId!.isEmpty) &&
      (subRecipeId != null && subRecipeId!.isNotEmpty);

  /// % hao phí để hiển thị trên UI (VD: 0.8 → 20.0)
  double get wastePct => ((1.0 - yieldFactor) * 100).roundToDouble();

  /// Số lượng thực tế cần lấy từ kho (đã tính hao phí)
  double get actualQuantity => yieldFactor > 0 ? quantity / yieldFactor : quantity;

  /// Giá vốn của 1 đơn vị công thức (đã quy đổi theo đơn vị kho + quy cách).
  double get costPerRecipeUnit {
    if (isSubRecipe && (subRecipeCostPerUnit ?? 0) > 0) {
      return subRecipeCostPerUnit!;
    }
    return recipeUnitCost(
      costPerStockUnit: ingredientCostLatest ?? 0,
      recipeUnit: unit,
      productUnit: productUnit.isEmpty ? unit : productUnit,
      conversionRate: conversionRate,
      conversionUnit: conversionUnit,
    );
  }

  /// Chi phí 1 dòng nguyên liệu — quy đổi đơn vị như trừ kho + tính hao phí
  double get lineCost => costPerRecipeUnit * actualQuantity;

  factory RecipeIngredientModel.fromMap(Map<String, dynamic> m) =>
      RecipeIngredientModel(
        id:            m['id'] as String,
        recipeId:      m['recipe_id'] as String,
        ingredientId:  m['ingredient_id'] as String?,
        subRecipeId:   m['sub_recipe_id'] as String?,
        quantity:      (m['quantity'] as num).toDouble(),
        unit:          m['unit'] as String,
        note:          m['note'] as String?,
        sortOrder:     (m['sort_order'] as int?) ?? 0,
        yieldFactor:   (m['yield_factor'] as num?)?.toDouble() ?? 1.0,
      );

  Map<String, dynamic> toInsertMap(String recipeId) => {
    'id':            id,
    'recipe_id':     recipeId,
    'ingredient_id': ingredientId,
    'sub_recipe_id': subRecipeId,
    'quantity':      quantity,
    'unit':          unit,
    'note':          note,
    'sort_order':    sortOrder,
    'yield_factor':  yieldFactor,
  };
}

class RecipeModel {
  final String id;
  final String storeId;
  final String name;
  final String? description;
  final String? category;
  final double servingSize;
  final String servingUnit;
  final String? posProductId;   // FK mềm → products.id (POS item)
  final String? imageUrl;
  final List<String> sopSteps;  // Các bước chế biến (SOP bếp/bar)
  final double? shelfLifeHours; // Hạn dùng mỗi mẻ bán thành phẩm (giờ)
  final bool isActive;
  final String createdAt;
  final List<RecipeIngredientModel> ingredients;

  const RecipeModel({
    required this.id,
    required this.storeId,
    required this.name,
    this.description,
    this.category,
    required this.servingSize,
    this.servingUnit = 'phần',
    this.posProductId,
    this.imageUrl,
    this.sopSteps = const [],
    this.shelfLifeHours,
    this.isActive = true,
    required this.createdAt,
    this.ingredients = const [],
  });

  /// Giá vốn của cả công thức (1 mẻ nấu, hoặc 1 phần nếu servingSize == 1).
  double get costPerServing =>
      ingredients.fold(0.0, (sum, i) => sum + i.lineCost);

  /// Giá vốn cho ĐÚNG 1 đơn vị khẩu phần (chia cho servingSize nếu > 1) — dùng khi đối chiếu giá bán POS.
  double get costPerSingleUnit =>
      servingSize > 1 ? costPerServing / servingSize : costPerServing;

  /// Một mẻ công thức: "phần" (món 1 phần) hoặc "16 lít" (cốt nấu theo mẻ). [costPerServing] là giá của cả
  /// mẻ — trước ghi "/phần" cho cả cốt trà 16 lít.
  String get yieldLabel =>
      servingSize == 1 ? servingUnit : fmtStock(servingSize, servingUnit);

  factory RecipeModel.fromMap(Map<String, dynamic> m) {
    final rawSteps = m['sop_steps'];
    final parsedSteps = <String>[];
    if (rawSteps is List) {
      for (final s in rawSteps) {
        final t = s?.toString().trim() ?? '';
        if (t.isNotEmpty) parsedSteps.add(t);
      }
    }
    return RecipeModel(
      id:             m['id'] as String,
      storeId:        m['store_id'] as String,
      name:           m['name'] as String,
      description:    m['description'] as String?,
      category:       m['category'] as String?,
      servingSize:    (m['serving_size'] as num?)?.toDouble() ?? 1,
      servingUnit:    m['serving_unit'] as String? ?? 'phần',
      posProductId:   m['pos_product_id'] as String?,
      imageUrl:       m['image_url'] as String?,
      sopSteps:       parsedSteps,
      shelfLifeHours: (m['shelf_life_hours'] as num?)?.toDouble(),
      isActive:       m['is_active'] as bool? ?? true,
      createdAt:      m['created_at'] as String? ?? '',
      ingredients:    (m['__ingredients'] as List<RecipeIngredientModel>?) ?? [],
    );
  }
}

class ProductionOrderModel {
  final String id;
  final String storeId;
  final String recipeId;
  final String recipeName;
  final double quantity;
  final double? actualOutputQty;
  final String status;   // pending / in_progress / done / cancelled
  final String scheduledDate;
  final String? note;
  final String? completedAt;
  final String? expiresAt;
  final String? reversedAt;
  final String? reversedBy;
  final String? reverseReason;
  final String createdAt;

  const ProductionOrderModel({
    required this.id,
    required this.storeId,
    required this.recipeId,
    required this.recipeName,
    required this.quantity,
    this.actualOutputQty,
    required this.status,
    required this.scheduledDate,
    this.note,
    this.completedAt,
    this.expiresAt,
    this.reversedAt,
    this.reversedBy,
    this.reverseReason,
    required this.createdAt,
  });

  bool get isPending   => status == 'pending';
  bool get isCompleted => status == 'done';
  bool get isReversed  => reversedAt != null && reversedAt!.isNotEmpty;

  factory ProductionOrderModel.fromMap(Map<String, dynamic> m) =>
      ProductionOrderModel(
        id:              m['id'] as String,
        storeId:         m['store_id'] as String,
        recipeId:        m['recipe_id'] as String,
        recipeName:      m['recipe_name'] as String,
        quantity:        (m['quantity'] as num).toDouble(),
        actualOutputQty: (m['actual_output_qty'] as num?)?.toDouble(),
        status:          m['status'] as String? ?? 'pending',
        scheduledDate:   m['scheduled_date'] as String,
        note:            m['note'] as String?,
        completedAt:     m['completed_at'] as String?,
        expiresAt:       m['expires_at'] as String?,
        reversedAt:      m['reversed_at'] as String?,
        reversedBy:      m['reversed_by'] as String?,
        reverseReason:   m['reverse_reason'] as String?,
        createdAt:       m['created_at'] as String? ?? '',
      );
}

class StockWarning {
  final String ingredientId;
  final String ingredientName;
  final double required;
  final double available;
  final String unit;

  const StockWarning({
    required this.ingredientId,
    required this.ingredientName,
    required this.required,
    required this.available,
    required this.unit,
  });

  double get shortage => required - available;
  bool get isShortage => available < required;
}

// ─────────────────────────────────────────────────────────────────────────────
// KHO PRO REPOSITORY
// ─────────────────────────────────────────────────────────────────────────────

class KhoProRepository {
  static SupabaseClient get _sb => Supabase.instance.client;
  final CoreProductRepository _productRepo;
  final _uuid = const Uuid();

  KhoProRepository(this._productRepo);

  // ── Helper ────────────────────────────────────────────────────────────────
  Future<String?> _storeId() async {
    final info = await StoreAuthService.getStoreInfo();
    final id = info['store_id'] as String?;
    if (id != null && id.isNotEmpty) {
      _sb.rest.headers['x-store-id'] = id;
    }
    return id;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // RECIPES
  // ═══════════════════════════════════════════════════════════════════════════

  Future<List<RecipeModel>> fetchRecipes() async {
    final storeId = await _storeId();
    if (storeId == null) return [];

    // 1. Fetch recipes
    final recipeRows = await _sb
        .from('recipes')
        .select()
        .eq('store_id', storeId)
        .eq('is_deleted', false)
        .order('created_at', ascending: false);

    if ((recipeRows as List).isEmpty) return [];

    // 2. Fetch all ingredients for these recipes
    final recipeIds = recipeRows.map((r) => (r as Map)['id'] as String).toList();
    final ingRows = await _sb
        .from('recipe_ingredients')
        .select()
        .inFilter('recipe_id', recipeIds)
        .order('sort_order');

    // 3. Fetch ingredient details (products table) for cost
    final ingredientIds = (ingRows as List)
        .map((r) => (r as Map)['ingredient_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();

    Map<String, Map<String, dynamic>> productMap = {};
    if (ingredientIds.isNotEmpty) {
      final prodRows = await _sb
          .from('products')
          .select('id, name, cost_price_latest, cost_price, unit, conversion_rate, conversion_unit')
          .inFilter('id', ingredientIds);
      for (final row in (prodRows as List)) {
        final r = row as Map<String, dynamic>;
        productMap[r['id'] as String] = r;
      }
    }

    final costMethod = await fetchCostMethod();

    // 4. Build ingredient models with cost snapshots (1st pass: direct ingredients)
    final recipeRowById = <String, Map<String, dynamic>>{
      for (final row in recipeRows) (row as Map)['id'] as String: Map<String, dynamic>.from(row),
    };
    final ingByRecipe = <String, List<RecipeIngredientModel>>{};
    for (final row in ingRows) {
      final r = row as Map<String, dynamic>;
      final recipeId = r['recipe_id'] as String;
      final ingId = r['ingredient_id'] as String?;
      final subId = r['sub_recipe_id'] as String?;
      final prodData = ingId != null ? productMap[ingId] : null;
      final subData = subId != null ? recipeRowById[subId] : null;

      ingByRecipe.putIfAbsent(recipeId, () => []).add(
        RecipeIngredientModel(
          id:                    r['id'] as String,
          recipeId:              recipeId,
          ingredientId:          ingId,
          subRecipeId:           subId,
          quantity:              (r['quantity'] as num).toDouble(),
          unit:                  r['unit'] as String,
          note:                  r['note'] as String?,
          sortOrder:             (r['sort_order'] as int?) ?? 0,
          yieldFactor:           (r['yield_factor'] as num?)?.toDouble() ?? 1.0,
          ingredientName:        prodData?['name'] as String?,
          subRecipeName:         subData?['name'] as String?,
          ingredientCostLatest: effectiveUnitCost(
            (prodData?['cost_price_latest'] as num?) ?? 0,
            (prodData?['cost_price'] as num?) ?? 0,
            method: costMethod,
          ),
          productUnit:    (prodData?['unit'] as String?) ?? '',
          conversionRate: (prodData?['conversion_rate'] as num?)?.toDouble() ?? 0,
          conversionUnit: (prodData?['conversion_unit'] as String?) ?? '',
        ),
      );
    }

    // 2nd pass: điền giá vốn cho các dòng sub_recipe_id (1 tầng)
    final baseCostByRecipeId = <String, ({double cost, double size, String unit})>{};
    for (final entry in recipeRowById.entries) {
      final list = ingByRecipe[entry.key] ?? const [];
      final baseCost = list.fold<double>(0, (s, i) => s + (i.isSubRecipe ? 0 : i.lineCost));
      baseCostByRecipeId[entry.key] = (
        cost: baseCost,
        size: (entry.value['serving_size'] as num?)?.toDouble() ?? 1.0,
        unit: (entry.value['serving_unit'] as String?) ?? 'phần',
      );
    }
    ingByRecipe.forEach((rid, list) {
      for (var idx = 0; idx < list.length; idx++) {
        final item = list[idx];
        if (!item.isSubRecipe) continue;
        final subInfo = baseCostByRecipeId[item.subRecipeId];
        if (subInfo == null || subInfo.size <= 0) continue;
        final subPerRecipeUnit = recipeUnitCost(
          costPerStockUnit: subInfo.cost / subInfo.size,
          recipeUnit: item.unit,
          productUnit: subInfo.unit,
        );
        list[idx] = RecipeIngredientModel(
          id: item.id,
          recipeId: item.recipeId,
          ingredientId: item.ingredientId,
          subRecipeId: item.subRecipeId,
          quantity: item.quantity,
          unit: item.unit,
          note: item.note,
          sortOrder: item.sortOrder,
          yieldFactor: item.yieldFactor,
          ingredientName: item.ingredientName,
          subRecipeName: item.subRecipeName,
          subRecipeCostPerUnit: subPerRecipeUnit,
          ingredientCostLatest: item.ingredientCostLatest,
          productUnit: item.productUnit,
          conversionRate: item.conversionRate,
          conversionUnit: item.conversionUnit,
        );
      }
    });

    // 5. Assemble final models
    return recipeRows.map((row) {
      final r = row as Map<String, dynamic>;
      final id = r['id'] as String;
      return RecipeModel.fromMap(
          {...r, '__ingredients': ingByRecipe[id] ?? <RecipeIngredientModel>[]});
    }).toList();
  }

  Future<RecipeModel?> fetchRecipeById(String recipeId) async {
    final rows = await fetchRecipes();
    try {
      return rows.firstWhere((r) => r.id == recipeId);
    } catch (_) {
      return null;
    }
  }

  /// Lấy công thức có đầy đủ ingredients theo pos_product_id
  /// QUAN TRỌNG: phải dùng fetchRecipes() thay vì query thẳng
  /// vì recipe cần join recipe_ingredients để có ingredients list
  Future<RecipeModel?> fetchRecipeByPosProductId(String posProductId) async {
    final all = await fetchRecipes();
    try {
      return all.firstWhere((r) => r.posProductId == posProductId);
    } catch (_) {
      return null; // không tìm thấy công thức nào gắn với sản phẩm này
    }
  }

  Future<String> createRecipe({
    required String name,
    String? description,
    String? category,
    double servingSize = 1,
    String servingUnit = 'phần',
    String? posProductId,
    String? imageUrl,
    List<String> sopSteps = const [],
    double? shelfLifeHours,
    required List<RecipeIngredientModel> ingredients,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    final id  = _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _sb.from('recipes').insert({
      'id':               id,
      'store_id':         storeId,
      'name':             name,
      'description':      description,
      'category':         category,
      'serving_size':     servingSize,
      'serving_unit':     servingUnit,
      'pos_product_id':   posProductId,
      'image_url':        imageUrl,
      'sop_steps':        sopSteps,
      'shelf_life_hours': shelfLifeHours,
      'created_at':       now,
      'updated_at':       now,
    });

    await _saveIngredients(id, ingredients);
    return id;
  }

  Future<void> updateRecipe(String id, {
    String? name,
    String? description,
    String? category,
    double? servingSize,
    String? servingUnit,
    String? posProductId,
    String? imageUrl,
    List<String>? sopSteps,
    double? shelfLifeHours,
    bool updateShelfLife = false,
    List<RecipeIngredientModel>? ingredients,
  }) async {
    final updates = <String, dynamic>{
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (name != null)          updates['name']           = name;
    if (description != null)   updates['description']    = description;
    if (category != null)      updates['category']       = category;
    if (servingSize != null)   updates['serving_size']   = servingSize;
    if (servingUnit != null)   updates['serving_unit']   = servingUnit;
    // FIX: luôn ghi pos_product_id — kể cả null (để xoá liên kết POS)
    updates['pos_product_id'] = posProductId;
    if (imageUrl != null)      updates['image_url']      = imageUrl;
    if (sopSteps != null)      updates['sop_steps']      = sopSteps;
    if (updateShelfLife || shelfLifeHours != null) {
      updates['shelf_life_hours'] = shelfLifeHours;
    }

    await _sb.from('recipes').update(updates).eq('id', id);
    if (ingredients != null) await _saveIngredients(id, ingredients);
  }

  /// Nhân bản nhanh 1 công thức (bỏ gắn món POS để tránh trùng liên kết 1-1).
  Future<String> duplicateRecipe(RecipeModel source, {String? newName}) async {
    return createRecipe(
      name: newName?.trim().isNotEmpty == true
          ? newName!.trim()
          : '${source.name} (bản sao)',
      description: source.description,
      category: source.category,
      servingSize: source.servingSize,
      servingUnit: source.servingUnit,
      posProductId: null,
      imageUrl: source.imageUrl,
      sopSteps: source.sopSteps,
      shelfLifeHours: source.shelfLifeHours,
      ingredients: source.ingredients,
    );
  }

  Future<void> deleteRecipe(String id) async {
    await _sb.from('recipes')
        .update({'is_deleted': true, 'is_active': false})
        .eq('id', id);
  }

  Future<void> _saveIngredients(
      String recipeId, List<RecipeIngredientModel> ingredients) async {
    try {
      await _sb.from('recipe_ingredients').delete().eq('recipe_id', recipeId);
      if (ingredients.isEmpty) return;
      final rows = ingredients
          .asMap()
          .entries
          .map((e) => e.value.toInsertMap(recipeId)
            ..['id'] = _uuid.v4()
            ..['sort_order'] = e.key)
          .toList();
      await _sb.from('recipe_ingredients').insert(rows);
    } catch (e, st) {
      rethrow;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // STOCK CHECK & DEDUCTION
  // ═══════════════════════════════════════════════════════════════════════════

  /// Chuyển đổi số lượng từ đơn vị công thức sang đơn vị sản phẩm.
  /// Public — dùng bởi POS cancelOrder để reverse deductIngredients
  double convertToProductUnit(
    double qty,
    String recipeUnit,
    String productUnit, {
    double conversionRate = 0,
    String conversionUnit = '',
  }) {
    return _convertToProductUnit(qty, recipeUnit, productUnit,
        conversionRate: conversionRate, conversionUnit: conversionUnit);
  }

  /// Dùng chung một bộ quy đổi với trừ kho khi bán (khớp hàm SQL convert_recipe_ingredient_qty_v1).
  double _convertToProductUnit(
    double qty,
    String recipeUnit,
    String productUnit, {
    double conversionRate = 0,
    String conversionUnit = '',
  }) =>
      convertRecipeIngredientQty(
        qty,
        recipeUnit,
        productUnit,
        conversionRate: conversionRate,
        conversionUnit: conversionUnit,
      );

  /// Kiểm tra tồn kho đủ nấu bao nhiêu phần
  Future<double> getMaxServings(RecipeModel recipe) async {
    final storeId = await _storeId();
    if (storeId == null || recipe.ingredients.isEmpty) return 0;

    final ingIds = recipe.ingredients
        .where((i) => i.ingredientId != null)
        .map((i) => i.ingredientId!)
        .toList();
    if (ingIds.isEmpty) return 0;

    // Fetch stock_qty + unit của sản phẩm
    final stockRows = await _sb
        .from('products')
        .select('id, stock_qty, unit, conversion_rate, conversion_unit')
        .eq('store_id', storeId)
        .inFilter('id', ingIds);

    final stockMap = <String, Map<String, dynamic>>{};
    for (final row in (stockRows as List)) {
      final r = row as Map<String, dynamic>;
      stockMap[r['id'] as String] = r;
    }

    double maxServings = double.infinity;
    for (final ing in recipe.ingredients.where((i) => i.ingredientId != null)) {
      final data = stockMap[ing.ingredientId];
      final available = (data?['stock_qty'] as num?)?.toDouble() ?? 0;
      final prodUnit  = data?['unit'] as String? ?? ing.unit;
      if (ing.quantity <= 0) continue;
      // Đổi actualQuantity/serving sang đơn vị sản phẩm (có tính hao phí)
      final qtyPerServing = _convertToProductUnit(
        ing.actualQuantity, ing.unit, prodUnit,
        conversionRate: (data?['conversion_rate'] as num?)?.toDouble() ?? 0,
        conversionUnit: data?['conversion_unit'] as String? ?? '',
      );
      final servings = qtyPerServing > 0 ? available / qtyPerServing : double.infinity;
      if (servings < maxServings) maxServings = servings;
    }
    return maxServings == double.infinity ? 0 : maxServings;
  }

  /// Kiểm tra cảnh báo khi tạo lệnh sản xuất
  Future<List<StockWarning>> checkStock(RecipeModel recipe, double qty) async {
    final storeId = await _storeId();
    if (storeId == null) return [];

    final ingIds = recipe.ingredients
        .where((i) => i.ingredientId != null)
        .map((i) => i.ingredientId!)
        .toList();
    if (ingIds.isEmpty) return [];

    final stockRows = await _sb
        .from('products')
        .select('id, name, stock_qty, unit, conversion_rate, conversion_unit')
        .eq('store_id', storeId)
        .inFilter('id', ingIds);

    final stockMap = <String, Map<String, dynamic>>{};
    for (final row in (stockRows as List)) {
      final r = row as Map<String, dynamic>;
      stockMap[r['id'] as String] = r;
    }

    final warnings = <StockWarning>[];
    for (final ing in recipe.ingredients.where((i) => i.ingredientId != null)) {
      final stockData = stockMap[ing.ingredientId];
      final prodUnit  = stockData?['unit'] as String? ?? ing.unit;
      final available = (stockData?['stock_qty'] as num?)?.toDouble() ?? 0;

      // Tính số lượng cần: actualQuantity đã tính hao phí (÷ yieldFactor)
      final neededInProdUnit = _convertToProductUnit(
        ing.actualQuantity * qty, ing.unit, prodUnit,
        conversionRate: (stockData?['conversion_rate'] as num?)?.toDouble() ?? 0,
        conversionUnit: stockData?['conversion_unit'] as String? ?? '',
      );

      if (available < neededInProdUnit) {
        warnings.add(StockWarning(
          ingredientId:   ing.ingredientId!,
          ingredientName: ing.ingredientName ?? stockData?['name'] as String? ?? '?',
          required:       neededInProdUnit,
          available:      available,
          unit:           prodUnit,
        ));
      }
    }
    return warnings;
  }

  /// Trừ kho theo công thức (gọi khi bán POS hoặc hoàn thành lệnh sản xuất)
  /// Đồng thời ghi finance_record expense cho COGS (silent fail)
  Future<void> deductIngredients({
    required RecipeModel recipe,
    required double quantity,   // số phần
    String reason = 'recipe_usage',
    String? note,
    String? referenceId,        // orderId — để trace về đơn hàng
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return;
    final now = DateTime.now().toUtc().toIso8601String();

    // Fetch đơn vị + giá vốn để quy đổi và tính COGS
    final ingIds = recipe.ingredients
        .where((i) => i.ingredientId != null)
        .map((i) => i.ingredientId!)
        .toList();
    final productRows = ingIds.isEmpty ? [] : (await _sb
        .from('products')
        .select('id, unit, cost_price_latest, cost_price, conversion_rate, conversion_unit')
        .inFilter('id', ingIds)) as List;
    final unitMap      = <String, String>{};
    final costPriceMap = <String, double>{};
    final convRateMap  = <String, double>{};
    final convUnitMap  = <String, String>{};
    for (final row in productRows) {
      final r = row as Map<String, dynamic>;
      final id = r['id'] as String;
      final prodUnit = r['unit'] as String? ?? 'gram';
      unitMap[id] = prodUnit;
      convRateMap[id] = (r['conversion_rate'] as num?)?.toDouble() ?? 0;
      convUnitMap[id] = r['conversion_unit'] as String? ?? '';
      // Ưu tiên cost_price_latest nếu > 0, fallback về cost_price
      costPriceMap[id] = effectiveUnitCost(
        (r['cost_price_latest'] as num?) ?? 0,
        (r['cost_price'] as num?) ?? 0,
      ); // giá theo đơn vị kho
    }

    double totalCogs = 0;

    for (final ing in recipe.ingredients) {
      if (ing.ingredientId == null) continue;
      final prodUnit = unitMap[ing.ingredientId] ?? ing.unit;

      // Số lượng thực tế cần lấy từ kho = quantity (phần) × actualQuantity/phần
      // actualQuantity đã tính hao phí: quantity / yieldFactor
      final actualPerBatch = ing.actualQuantity * quantity;

      // Quy đổi sang đơn vị sản phẩm (kg/lít/lon/hộp...)
      final stockDelta = _convertToProductUnit(
        actualPerBatch,
        ing.unit,
        prodUnit,
        conversionRate: convRateMap[ing.ingredientId] ?? 0,
        conversionUnit: convUnitMap[ing.ingredientId] ?? '',
      );

      // Ghi stock_movement — delta âm (xuất kho), giữ precision 3 chữ số
      final wasteNote = ing.yieldFactor < 1.0
          ? ' (hao phí ${ing.wastePct.toInt()}%)'
          : '';
      final deltaVal = double.parse((-stockDelta).toStringAsFixed(3));

      // Trừ stock_qty — thực hiện trước, không block nếu log fail
      try {
        await _productRepo.updateStockQty(ing.ingredientId!, -stockDelta);
      } catch (e) {
        debugPrint('[KhoCN] ❌ updateStockQty err: ${ing.ingredientId} $e');
      }

      // Ghi stock_movement log — silent fail
      try {
        await _sb.from('stock_movements').insert({
          'id':         _uuid.v4(),
          'store_id':   storeId,
          'product_id': ing.ingredientId,
          'delta':      deltaVal,
          'reason':     reason,
          'note':       note ?? 'Công thức: ${recipe.name} × $quantity phần$wasteNote',
          'created_at': now,
        });
      } catch (e) {
        debugPrint('[KhoCN] ⚠️ stock_movements log err: $e');
      }

      // Cộng dồn COGS
      final unitCost = costPriceMap[ing.ingredientId] ?? 0;
      if (unitCost > 0) totalCogs += stockDelta * unitCost;
    }

    // KHÔNG ghi "Giá vốn NL" vào Thu Chi (23/10/2026): tiền nguyên liệu đã ghi chi một lần lúc
    // nhập hàng; ghi thêm khi dùng/huỷ/sản xuất là trừ lợi nhuận hai lần. Hao hụt vẫn nằm ở
    // stock_movements (reason 'loss'/'production'/'sale') để xem trong Kho.
    debugPrint(
        '[KhoCN] deductIngredients: giá trị NL đã dùng ≈ ${totalCogs.toStringAsFixed(0)}đ (không ghi Thu Chi)');
  }



  // ═══════════════════════════════════════════════════════════════════════════
  // PRODUCTION ORDERS
  // ═══════════════════════════════════════════════════════════════════════════

  Future<List<ProductionOrderModel>> fetchProductionOrders({
    DateTime? date,
    DateTime? from,
    DateTime? to,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return [];

    var query = _sb
        .from('production_orders')
        .select()
        .eq('store_id', storeId);

    // Filter theo ng\u00e0y c\u1ee5 th\u1ec3 (ProductionOrderScreen)
    if (date != null) {
      final dateStr = date.toIso8601String().substring(0, 10);
      query = query.eq('scheduled_date', dateStr);
    }
    // Filter theo khoảng ngày (Báo cáo) — so sánh scheduled_date (text yyyy-MM-dd)
    if (from != null) {
      query = query.gte('scheduled_date', from.toIso8601String().substring(0, 10));
    }
    if (to != null) {
      // ‼️ FIX: dùng lt (exclusive) thay vì lte (inclusive) — nhất quán với toàn hệ thống
      // to được gọi với midnight ngày tiếp theo từ caller (report screen)
      query = query.lt('scheduled_date', to.toIso8601String().substring(0, 10));
    }

    final rows = await query.order('created_at', ascending: false);
    return (rows as List)
        .map((r) => ProductionOrderModel.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<String> createProductionOrder({
    required String recipeId,
    required String recipeName,
    required double quantity,
    required DateTime scheduledDate,
    String? note,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    final id = _uuid.v4();
    await _sb.from('production_orders').insert({
      'id':             id,
      'store_id':       storeId,
      'recipe_id':      recipeId,
      'recipe_name':    recipeName,
      'quantity':       quantity,
      'status':         'pending',
      'scheduled_date': scheduledDate.toIso8601String().substring(0, 10),
      'note':           note,
      'created_at':     DateTime.now().toUtc().toIso8601String(),
    });
    return id;
  }

  Future<void> updateProductionStatus(String id, String status) async {
    final updates = <String, dynamic>{'status': status};
    if (status == 'done') {
      updates['completed_at'] = DateTime.now().toUtc().toIso8601String();
    }
    await _sb.from('production_orders').update(updates).eq('id', id);
  }

  /// Hủy lệnh sản xuất (pending / in_progress) — KHÔNG trừ kho
  Future<void> cancelProductionOrder(String id) async {
    await _sb.from('production_orders').update({
      'status': 'cancelled',
    }).eq('id', id);
  }

  /// Hoàn thành lệnh sản xuất: server trừ nguyên liệu + CỘNG thành phẩm vào kho nguyên tử
  /// (hỗ trợ [actualOutputQty] — sản lượng thực thu theo đơn vị công thức + HSD bán thành phẩm).
  Future<String?> completeProductionOrder(
    ProductionOrderModel order,
    RecipeModel recipe, {
    double? actualOutputQty,
  }) async {
    final storeId = await _storeId();
    try {
      final res = await _sb.rpc('complete_production_order_v2', params: {
        'p_order_id': order.id,
        if (actualOutputQty != null && actualOutputQty > 0)
          'p_actual_output_qty': actualOutputQty,
      });
      if (res is Map && res['success'] == true) {
        if (res['already_completed'] == true) return null;
        if (storeId != null && storeId.isNotEmpty) {
          CoreProductRepository.notifyDataChanged(storeId);
        }
        final outQty = (res['output_qty'] as num?)?.toDouble() ?? 0;
        if (outQty > 0) {
          return 'Đã nhập ${fmtQty(outQty)} ${res['output_unit'] ?? ''} ${res['output_name'] ?? ''} vào kho';
        }
        return 'Đã trừ nguyên liệu theo công thức';
      }
      throw Exception(
          (res is Map ? res['message'] : null) ?? 'Không hoàn thành được lệnh sản xuất');
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.message.contains('Could not find the function')) {
        // Fallback sang v1 nếu server chưa áp migration v2
        try {
          final resV1 = await _sb.rpc('complete_production_order_v1',
              params: {'p_order_id': order.id});
          if (resV1 is Map && resV1['success'] == true) {
            if (resV1['already_completed'] == true) return null;
            if (storeId != null && storeId.isNotEmpty) {
              CoreProductRepository.notifyDataChanged(storeId);
            }
            final outQty = (resV1['output_qty'] as num?)?.toDouble() ?? 0;
            if (outQty > 0) {
              return 'Đã nhập ${fmtQty(outQty)} ${resV1['output_unit'] ?? ''} ${resV1['output_name'] ?? ''} vào kho';
            }
            return 'Đã trừ nguyên liệu theo công thức';
          }
        } catch (_) {}
        await _completeProductionOrderLegacy(order, recipe);
        return 'Máy chủ chưa cập nhật (FIX 11): chỉ trừ nguyên liệu, chưa cộng thành phẩm vào kho';
      }
      rethrow;
    }
  }

  /// Hoàn tác lệnh sản xuất đã hoàn thành (append-only, bắt buộc lý do, chỉ quản lý/chủ quán).
  Future<int> reverseProductionOrder(String orderId, String reason) async {
    final storeId = await _storeId();
    final res = await _sb.rpc('reverse_production_order_v1', params: {
      'p_order_id': orderId,
      'p_reason': reason.trim(),
    });
    if (res is Map && res['success'] == true) {
      if (storeId != null && storeId.isNotEmpty) {
        CoreProductRepository.notifyDataChanged(storeId);
      }
      return (res['reversed_movements'] as num?)?.toInt() ?? 0;
    }
    throw Exception(
      (res is Map ? res['message'] : null) ?? 'Không hoàn tác được lệnh sản xuất',
    );
  }

  Future<void> _completeProductionOrderLegacy(
      ProductionOrderModel order, RecipeModel recipe) async {
    // ‼️ FIX: Guard idempotency — tránh double-deduct nếu double-click hoặc retry
    if (order.status == 'done') {
      debugPrint('[KhoCN] completeProductionOrder: order ${order.id} đã done, bỏ qua');
      return;
    }
    // 1. Trừ kho
    await deductIngredients(
      recipe:   recipe,
      quantity: order.quantity,
      reason:   'production',
      note:     'Lệnh SX: ${order.recipeName} × ${order.quantity} phần',
    );

    // 2. Log tiêu thụ nguyên liệu — ‼️ FIX Bug #45: wrap try/catch
    // Kho đã bị trừ ở bước 1 → nếu log fail mà không catch → order stuck 'in_progress'
    // kho trừ rồi nhưng status không chuyển 'done' → data inconsistency
    try {
      final storeId = await _storeId(); // ‼️ FIX: resolve scope sau refactor Bug #45
      final now = DateTime.now().toUtc().toIso8601String();
      if (storeId != null) {
        for (final ing in recipe.ingredients) {
          if (ing.ingredientId == null) continue;
          // actualQuantity = quantity / yieldFactor — lượng thực tế lấy từ kho (có hao phí)
          final actualUsed = ing.actualQuantity * order.quantity;
          // Chi phí thực: giá 1 đơn vị công thức (đã quy đổi kho + quy cách) × lượng thực dùng
          final unitCost  = ing.costPerRecipeUnit;
          final totalCost = unitCost * actualUsed;
          await _sb.from('production_logs').insert({
            'id':                   const Uuid().v4(),
            'production_order_id':  order.id,
            'store_id':             storeId,
            'ingredient_id':        ing.ingredientId,
            'ingredient_name':      ing.ingredientName ?? '',
            'qty_used':             actualUsed,
            'unit':                 ing.unit,
            'cost_at_time':         unitCost,
            'total_cost':           totalCost,
            'created_at':           now,
          });
        }
      }
    } catch (e) {
      debugPrint('[KhoCN] ⚠️ production_logs insert failed: $e — tiếp tục mark done');
    }

    // 3. Mark done
    await updateProductionStatus(order.id, 'done');
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // ANALYTICS
  // ═══════════════════════════════════════════════════════════════════════════

  /// Food cost tổng hợp theo ngày
  Future<Map<String, double>> getFoodCostByDate({
    required DateTime from,
    required DateTime to,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return {};

    final rows = await _sb
        .from('production_logs')
        .select('total_cost, created_at')
        .eq('store_id', storeId)
        .gte('created_at', from.toUtc().toIso8601String())
        .lt('created_at', to.toUtc().toIso8601String()); // exclusive upper — nhất quán với finance


    final result = <String, double>{};
    for (final row in (rows as List)) {
      final r    = row as Map<String, dynamic>;
      // Gom theo ngày Việt Nam — cắt chuỗi UTC thì sản xuất 00:00–06:59 bị tính sang hôm trước.
      final date = ymd(parseServerTime(r['created_at'] as String?) ?? DateTime.now());
      result[date] = (result[date] ?? 0) + ((r['total_cost'] as num?)?.toDouble() ?? 0);
    }
    return result;
  }

  /// Nguyên liệu bị trừ khi bán trong [from, to) — xem [aggregateSalesUsage]. Báo cáo cũ chỉ đọc lệnh sản
  /// xuất nên quán không dùng lệnh sản xuất luôn thấy "Tổng giá vốn 0 đ" (Bò Đen 03/11/2026).
  // shortcut: tải hết phiếu 'recipe_usage' của kỳ rồi gom ở máy — quán rất đông chọn 30 ngày sẽ chậm vài
  // giây; khi cần thì chuyển sang hàm máy chủ GROUP BY.
  Future<SalesUsage> getSalesIngredientUsage({
    required DateTime from,
    required DateTime to,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return aggregateSalesUsage(const [], const {});
    final moves = await fetchAllPages((o, e) => _sb
        .from('stock_movements')
        .select('id, product_id, delta, unit_cost_snapshot, created_at')
        .eq('store_id', storeId)
        .eq('reason', 'recipe_usage')
        .gte('created_at', from.toUtc().toIso8601String())
        .lt('created_at', to.toUtc().toIso8601String())
        .order('id')
        .range(o, e));
    if (moves.isEmpty) return aggregateSalesUsage(const [], const {});
    final costMethod = await fetchCostMethod();
    final products = await fetchAllPages((o, e) => _sb
        .from('products')
        .select('id, name, unit, cost_price_latest, cost_price, conversion_rate, conversion_unit')
        .eq('store_id', storeId)
        .order('id')
        .range(o, e));
    return aggregateSalesUsage(
      moves,
      {for (final p in products) '${p['id']}': p},
      costMethod: costMethod,
    );
  }

  /// Nguyên liệu tiêu thụ trong khoảng thời gian
  Future<List<Map<String, dynamic>>> getIngredientConsumption({
    required DateTime from,
    required DateTime to,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return [];

    final rows = await _sb
        .from('production_logs')
        .select('ingredient_id, ingredient_name, qty_used, unit, total_cost')
        .eq('store_id', storeId)
        .gte('created_at', from.toUtc().toIso8601String())
        .lt('created_at', to.toUtc().toIso8601String()); // exclusive upper — nhất quán với finance


    // Aggregate by ingredient
    final agg = <String, Map<String, dynamic>>{};
    for (final row in (rows as List)) {
      final r   = row as Map<String, dynamic>;
      final id  = r['ingredient_id'] as String? ?? '?';
      if (!agg.containsKey(id)) {
        agg[id] = {
          'ingredient_id':   id,
          'ingredient_name': r['ingredient_name'],
          'unit':            r['unit'],
          'total_qty':       0.0,
          'total_cost':      0.0,
        };
      }
      agg[id]!['total_qty'] += (r['qty_used'] as num?)?.toDouble() ?? 0;
      agg[id]!['total_cost'] += (r['total_cost'] as num?)?.toDouble() ?? 0;
    }
    return agg.values.toList()
      ..sort((a, b) => (b['total_cost'] as double)
          .compareTo(a['total_cost'] as double));
  }

  // ── Update cost_price_latest khi nhập hàng ────────────────────────────────
  /// Gọi sau khi createPurchaseOrder để cập nhật giá vốn mới nhất
  Future<void> updateCostPriceLatest(String productId, double newCost) async {
    await _sb
        .from('products')
        .update({'cost_price_latest': newCost})
        .eq('id', productId);
  }

  // ── Profit Margin ─────────────────────────────────────────────────────────
  /// Trả về map posProductId → sell_price cho tất cả sản phẩm POS
  /// Dùng để tính margin % cho công thức đã gắn POS
  Future<Map<String, double>> fetchSellPriceMap(List<String> posProductIds) async {
    if (posProductIds.isEmpty) return {};
    final storeId = await _storeId();
    if (storeId == null) return {};
    try {
      final rows = await _sb
          .from('products')
          .select('id, sell_price')
          .eq('store_id', storeId)
          .inFilter('id', posProductIds);
      return {
        for (final r in rows)
          (r['id'] as String): (r['sell_price'] as num?)?.toDouble() ?? 0,
      };
    } catch (e) {
      debugPrint('[KhoPro] fetchSellPriceMap error: $e');
      return {};
    }
  }

  // ── Nhập kho nhanh từ Kho CN ──────────────────────────────────────────────
  /// Nhập nhanh 1 nguyên liệu: cộng stock + update cost_price_latest + ghi stock_movement
  Future<void> quickReceiveStock({
    required String productId,
    required String productName,
    required double qty,
    required double unitCost,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    if (qty <= 0) throw Exception('Số lượng phải > 0');
    final now        = DateTime.now().toUtc().toIso8601String();
    final movementId = const Uuid().v4(); // FIX: lưu lại để dùng reference_id

    // 1. Ghi stock_movement — delta là numeric(12,3), chụp unit_cost_snapshot
    await _sb.from('stock_movements').insert({
      'id':         movementId,
      'store_id':   storeId,
      'product_id': productId,
      'delta':      double.parse(qty.toStringAsFixed(3)),
      'reason':     'quick_receive',
      'note':       'Nhập nhanh từ Kho CN: $productName',
      if (unitCost > 0) 'unit_cost_snapshot': unitCost,
      'created_at': now,
    });

    // Tính giá vốn bình quân gia quyền trước khi cộng tồn
    double newAvgCost = unitCost;
    if (unitCost > 0) {
      try {
        final existing = await _productRepo.getById(productId);
        if (existing != null && existing.stockQty > 0) {
          final oldCost = existing.costPrice > 0 ? existing.costPrice : existing.costPriceLatest;
          if (oldCost > 0) {
            newAvgCost = ((existing.stockQty * oldCost) + (qty * unitCost)) /
                (existing.stockQty + qty);
          }
        }
      } catch (_) {}
    }

    // 2. Cộng stock_qty
    await _productRepo.updateStockQty(productId, qty);

    // 3. Cập nhật cost_price (WAC) + cost_price_latest
    if (unitCost > 0) {
      await _sb.from('products').update({
        'cost_price': double.parse(newAvgCost.toStringAsFixed(2)),
        'cost_price_latest': unitCost,
      }).eq('id', productId);
      CoreProductRepository.notifyDataChanged(storeId);
    }

    // 4. Finance record (silent fail)
    try {
      final total = qty * unitCost;
      if (total > 0) {
        await _sb.from('finance_records').insert({
          'id':          const Uuid().v4(),
          'store_id':    storeId,
          'type':        'expense',
          'amount':      total,
          'description':  'Nhập nhanh: $productName (${qty.toStringAsFixed(0)} × ${unitCost.toStringAsFixed(0)}đ)',
          'reference_id': movementId, // FIX: audit trail → stock_movements.id
          'is_auto':      true,
          'recorded_at':  now,
        });
      }
    } catch (e) {
      debugPrint('[KhoPro] quickReceiveStock finance error: $e');
    }
  }

  // ── Production Logs ────────────────────────────────────────────────────────
  /// Lấy lịch sử tiêu thụ nguyên liệu theo khoảng ngày hoặc theo orderId
  Future<List<Map<String, dynamic>>> fetchProductionLogs({
    String? orderId,
    DateTime? from,
    DateTime? to,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    // Build filter chain trước khi gọi .order() (tránh chạm PostgrestTransformBuilder)
    var q = _sb
        .from('production_logs')
        .select('*, products(name, unit)')
        .eq('store_id', storeId);
    if (orderId != null) q = q.eq('production_order_id', orderId);
    if (from != null) {
      q = q.gte('created_at',
          DateTime(from.year, from.month, from.day).toUtc().toIso8601String());
    }
    if (to != null) {
      q = q.lt('created_at',
          DateTime(to.year, to.month, to.day + 1).toUtc().toIso8601String());
    }
    final rows = await q.order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  // ── Stock Count / Kiểm kê kho ─────────────────────────────────────────────
  /// Tạo phiên kiểm kê kho (draft) — trả về countId
  Future<String> createStockCount({
    String? note,
    String? countedBy,
    bool isBlind = false,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final countId = const Uuid().v4();
    await _sb.from('stock_counts').insert({
      'id':         countId,
      'store_id':   storeId,
      'status':     'draft',
      'is_blind':   isBlind,
      'note':       note,
      'counted_by': countedBy,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    return countId;
  }

  /// Lấy phiên kiểm kê nháp mới nhất (nếu đang đếm dở) kèm danh sách dòng đã đếm.
  Future<({StockCountRecord count, List<Map<String, dynamic>> items})?> fetchLatestDraftStockCount() async {
    final storeId = await _storeId();
    if (storeId == null) return null;
    final row = await _sb
        .from('stock_counts')
        .select()
        .eq('store_id', storeId)
        .eq('status', 'draft')
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (row == null) return null;
    final count = StockCountRecord.fromMap(Map<String, dynamic>.from(row));
    final items = await _sb
        .from('stock_count_items')
        .select()
        .eq('count_id', count.id)
        .eq('store_id', storeId);
    return (count: count, items: List<Map<String, dynamic>>.from(items as List));
  }

  /// Huỷ phiên kiểm kê nháp đang dở.
  Future<void> cancelStockCountDraft(String countId) async {
    await _sb.from('stock_counts').update({'status': 'cancelled'}).eq('id', countId);
  }

  /// Lưu items kiểm kê (upsert theo count_id + product_id)
  Future<void> saveStockCountItems(
      String countId, List<Map<String, dynamic>> items) async {
    final storeId = await _storeId();
    if (storeId == null) return;
    if (items.isEmpty) return;
    final rows = items.map((item) => {
      ...item,
      'count_id': countId,
      'store_id': storeId,
    }).toList();
    await _sb
        .from('stock_count_items')
        .upsert(rows, onConflict: 'count_id,product_id');
  }

  /// Xác nhận kiểm kê v2: chụp tiền lệch + người duyệt, trả về số dòng đổi & tổng giá trị lệch.
  Future<({int changed, double totalVarianceValue})> confirmStockCountV2(
    String countId, {
    String? confirmedBy,
  }) async {
    final storeId = await _storeId();
    try {
      final res = await _sb.rpc('confirm_stock_count_v2', params: {
        'p_count_id': countId,
        if (confirmedBy != null && confirmedBy.trim().isNotEmpty)
          'p_confirmed_by': confirmedBy.trim(),
      });
      if (res is Map && res['success'] == true) {
        if (storeId != null && storeId.isNotEmpty) {
          CoreProductRepository.notifyDataChanged(storeId);
        }
        return (
          changed: (res['changed'] as num?)?.toInt() ?? 0,
          totalVarianceValue: (res['total_variance_value'] as num?)?.toDouble() ?? 0,
        );
      }
      final msg = (res is Map ? res['message'] : null) ?? 'Không xác nhận được kiểm kê';
      throw Exception(msg);
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || e.message.contains('Could not find the function')) {
        final c = await confirmStockCount(countId);
        return (changed: c, totalVarianceValue: 0.0);
      }
      rethrow;
    }
  }

  /// Xác nhận kiểm kê (v1 tương thích ngược).
  Future<int> confirmStockCount(String countId) async {
    final storeId = await _storeId();
    try {
      final res = await _sb.rpc('confirm_stock_count_v1', params: {'p_count_id': countId});
      if (res is Map && res['success'] == true) {
        if (storeId != null && storeId.isNotEmpty) {
          CoreProductRepository.notifyDataChanged(storeId);
        }
        return (res['changed'] as num?)?.toInt() ?? 0;
      }
      final msg = (res is Map ? res['message'] : null) ?? 'Không xác nhận được kiểm kê';
      throw Exception(msg);
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || (e.message).contains('Could not find the function')) {
        throw Exception('Máy chủ chưa được cập nhật tính năng kiểm kê (cần chạy migration FIX 10).');
      }
      rethrow;
    }
  }

  /// Load danh sách phiên kiểm kê dạng model chuẩn.
  Future<List<StockCountRecord>> fetchStockCountRecords({int limit = 40}) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('stock_counts')
        .select()
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((r) => StockCountRecord.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Chi tiết từng mặt hàng trong một phiên kiểm kê lịch sử.
  Future<List<StockCountItemDetail>> fetchStockCountItemDetails(
    String countId,
    Map<String, StockItem> stockById,
  ) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('stock_count_items')
        .select()
        .eq('count_id', countId)
        .eq('store_id', storeId);
    final list = <StockCountItemDetail>[];
    for (final raw in (rows as List)) {
      final r = Map<String, dynamic>.from(raw as Map);
      final pid = (r['product_id'] ?? '').toString();
      final s = stockById[pid];
      final sys = (r['system_qty'] as num?)?.toDouble() ?? 0;
      final act = (r['actual_qty'] as num?)?.toDouble() ?? 0;
      final unitCost = (r['unit_cost_snapshot'] as num?)?.toDouble() ??
          (s != null ? effectiveUnitCost(s.costPriceLatest, s.costPrice) : 0);
      final varVal = (r['variance_value'] as num?)?.toDouble() ?? ((act - sys) * unitCost);
      list.add(StockCountItemDetail(
        id: (r['id'] ?? '').toString(),
        productId: pid,
        productName: s?.name ?? '(Sản phẩm đã xoá)',
        unit: s?.unit ?? '',
        conversionRate: s?.conversionRate ?? 0,
        conversionUnit: s?.conversionUnit ?? '',
        systemQty: sys,
        actualQty: act,
        unitCostSnapshot: unitCost,
        varianceValue: varVal,
      ));
    }
    list.sort((a, b) => b.varianceValue.abs().compareTo(a.varianceValue.abs()));
    return list;
  }

  /// Ghi hao hụt (đổ bỏ, hết hạn, hư hỏng...) — trừ kho nguyên tử qua RPC `record_stock_waste_v1`.
  /// [qty] tính theo đơn vị kho của sản phẩm. Trả về tồn mới.
  Future<double> recordStockWaste({
    required String productId,
    required double qty,
    required String reason,
    String? note,
  }) async {
    final storeId = await _storeId();
    try {
      final res = await _sb.rpc('record_stock_waste_v1', params: {
        'p_product_id': productId,
        'p_qty': qty,
        'p_reason': reason,
        'p_note': note,
      });
      if (res is Map && res['success'] == true) {
        if (storeId != null && storeId.isNotEmpty) {
          CoreProductRepository.notifyDataChanged(storeId);
        }
        return (res['new_stock'] as num?)?.toDouble() ?? 0;
      }
      throw Exception((res is Map ? res['message'] : null) ?? 'Không ghi được hao hụt');
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202' || (e.message).contains('Could not find the function')) {
        throw Exception('Máy chủ chưa được cập nhật tính năng hao hụt (cần chạy migration FIX 10).');
      }
      rethrow;
    }
  }

  /// Lịch sử hao hụt gần đây (để hiển thị dưới form ghi hao hụt).
  Future<List<Map<String, dynamic>>> fetchRecentWaste({int limit = 20}) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('stock_movements')
        .select('id, product_id, delta, reason, note, created_at')
        .eq('store_id', storeId)
        .inFilter('reason', ['waste', 'expired', 'damaged', 'spill', 'loss'])
        .order('created_at', ascending: false)
        .limit(limit);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Load danh sách phiên kiểm kê đã có
  Future<List<Map<String, dynamic>>> fetchStockCounts() async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('stock_counts')
        .select()
        .eq('store_id', storeId)
        .order('created_at', ascending: false)
        .limit(20);
    return List<Map<String, dynamic>>.from(rows);
  }

  // ── Phương pháp tính giá vốn (latest vs wac) ──────────────────────────────
  Future<String> fetchCostMethod() async {
    final storeId = await _storeId();
    if (storeId == null) return 'latest';
    try {
      final row = await _sb
          .from('app_settings')
          .select('value')
          .eq('store_id', storeId)
          .eq('key', 'kho_cost_method')
          .maybeSingle();
      final val = (row?['value'] as String?)?.trim().toLowerCase();
      return val == 'wac' ? 'wac' : 'latest';
    } catch (_) {
      return 'latest';
    }
  }

  Future<void> setCostMethod(String method) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final norm = method == 'wac' ? 'wac' : 'latest';
    await _sb.from('app_settings').upsert(
      {'store_id': storeId, 'key': 'kho_cost_method', 'value': norm},
      onConflict: 'store_id,key',
    );
  }

  // ── Cập nhật định mức tồn (min_stock, par_stock, shelf_life_hours) ────────
  Future<void> updateProductStockSettings({
    required String productId,
    double? minStock,
    double? parStock,
    double? shelfLifeHours,
    bool updateShelfLife = false,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final payload = <String, dynamic>{
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    if (minStock != null) payload['min_stock'] = minStock;
    if (parStock != null) payload['par_stock'] = parStock;
    if (updateShelfLife || shelfLifeHours != null) {
      payload['shelf_life_hours'] = shelfLifeHours;
    }
    await _sb
        .from('products')
        .update(payload)
        .eq('id', productId)
        .eq('store_id', storeId);
    CoreProductRepository.notifyDataChanged(storeId);
  }

  // ── Tạo nhanh Bán thành phẩm ngay từ form Công thức ───────────────────────
  Future<String> createSemiFinishedProduct({
    required String name,
    required String unit,
    double? shelfLifeHours,
    double minStock = 0,
    double parStock = 0,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final id = _uuid.v4();
    await _sb.from('products').insert({
      'id': id,
      'store_id': storeId,
      'name': name.trim(),
      'category': 'Bán thành phẩm',
      'unit': unit.trim().isEmpty ? 'ml' : unit.trim(),
      'product_type': 'semi_finished',
      'sell_price': 0,
      'cost_price': 0,
      'cost_price_latest': 0,
      'stock_qty': 0,
      'min_stock': minStock,
      'par_stock': parStock,
      if (shelfLifeHours != null) 'shelf_life_hours': shelfLifeHours,
      'is_available': true,
      'is_active': true,
      'is_deleted': false,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
    CoreProductRepository.notifyDataChanged(storeId);
    return id;
  }

  // ── Định lượng theo Modifier (Size M/L, Thêm shot...) ────────────────────
  Future<List<ProductModifierRecipeRule>> fetchProductModifiers(String productId) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('product_modifiers')
        .select()
        .eq('store_id', storeId)
        .eq('product_id', productId)
        .eq('is_active', true)
        .order('group_name')
        .order('sort_order');
    return (rows as List)
        .map((r) => ProductModifierRecipeRule.fromMap(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<void> updateModifierRecipeRule({
    required String modifierId,
    double? recipeMultiplier,
    String? extraIngredientId,
    double? extraIngredientQty,
    String? extraIngredientUnit,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    await _sb
        .from('product_modifiers')
        .update({
          'recipe_multiplier': recipeMultiplier,
          'extra_ingredient_id': extraIngredientId,
          'extra_ingredient_qty': extraIngredientQty,
          'extra_ingredient_unit': extraIngredientUnit,
        })
        .eq('id', modifierId)
        .eq('store_id', storeId);
  }

  // ── Báo cáo Đối soát Lý thuyết vs Thực tế + Hao hụt + % Food Cost ────────
  Future<VarianceReportModel> fetchVarianceReport({
    required DateTime from,
    required DateTime to,
  }) async {
    await _storeId();
    final fromUtc = DateTime(from.year, from.month, from.day).toUtc().toIso8601String();
    final toUtc = DateTime(to.year, to.month, to.day + 1).toUtc().toIso8601String();
    final res = await _sb.rpc('kho_pro_variance_report_v1', params: {
      'p_from': fromUtc,
      'p_to': toUtc,
    });
    if (res is Map && res['success'] == true) {
      return VarianceReportModel.fromMap(Map<String, dynamic>.from(res));
    }
    return VarianceReportModel.empty;
  }

  // ── Báo cáo Menu Engineering (Ma trận 4 nhóm F&B) ─────────────────────────
  Future<MenuEngineeringReport> fetchMenuEngineering({
    required DateTime from,
    required DateTime to,
  }) async {
    await _storeId();
    final fromUtc = DateTime(from.year, from.month, from.day).toUtc().toIso8601String();
    final toUtc = DateTime(to.year, to.month, to.day + 1).toUtc().toIso8601String();
    final res = await _sb.rpc('kho_pro_menu_engineering_v1', params: {
      'p_from': fromUtc,
      'p_to': toUtc,
    });
    if (res is Map && res['success'] == true) {
      return MenuEngineeringReport.fromMap(Map<String, dynamic>.from(res));
    }
    return MenuEngineeringReport.empty;
  }

  // ── Danh sách lô sắp hết hạn / quá hạn (HSD / FEFO) ──────────────────────
  Future<List<ExpiringBatchItem>> fetchExpiringBatches({int daysAhead = 7}) async {
    try {
      await _storeId();
      final res = await _sb.rpc('kho_pro_expiring_batches_v1', params: {
        'p_days_ahead': daysAhead,
      });
      if (res is Map && res['success'] == true) {
        return [
          for (final x in (res['items'] as List? ?? const []))
            ExpiringBatchItem.fromMap(Map<String, dynamic>.from(x as Map)),
        ];
      }
      return const [];
    } catch (e) {
      debugPrint('[KhoPro] fetchExpiringBatches error: $e');
      return const [];
    }
  }

  // ── Tiêu thụ 7 ngày gần nhất theo sản phẩm (tính Days of Supply) ─────────
  Future<Map<String, double>> fetchUsage7DaysByProduct() async {
    final storeId = await _storeId();
    if (storeId == null) return const {};
    final from = DateTime.now().subtract(const Duration(days: 7)).toUtc().toIso8601String();
    final rows = await fetchAllPages((o, e) => _sb
        .from('stock_movements')
        .select('id, product_id, delta')
        .eq('store_id', storeId)
        .inFilter('reason', ['recipe_usage', 'production', 'sale'])
        .gte('created_at', from)
        .order('id')
        .range(o, e));
    final map = <String, double>{};
    for (final r in rows) {
      final d = (r['delta'] as num?)?.toDouble() ?? 0;
      if (d >= 0) continue;
      final pid = (r['product_id'] ?? '').toString();
      if (pid.isEmpty) continue;
      map[pid] = (map[pid] ?? 0) + d.abs();
    }
    return map;
  }

  // ── Chuyển kho nội bộ giữa chi nhánh cùng Chủ quán ────────────────────────
  Future<({String transferNumber, int itemCount, double totalValue})> transferStockToStore({
    required String toStoreId,
    required List<({String productId, double quantity})> items,
    String? note,
  }) async {
    final storeId = await _storeId();
    final res = await _sb.rpc('kho_pro_transfer_stock_v1', params: {
      'p_to_store_id': toStoreId,
      'p_items': [
        for (final i in items) {'product_id': i.productId, 'quantity': i.quantity},
      ],
      if (note != null && note.trim().isNotEmpty) 'p_note': note.trim(),
    });
    if (res is Map && res['success'] == true) {
      if (storeId != null && storeId.isNotEmpty) {
        CoreProductRepository.notifyDataChanged(storeId);
      }
      return (
        transferNumber: (res['transfer_number'] ?? '').toString(),
        itemCount: (res['item_count'] as num?)?.toInt() ?? 0,
        totalValue: (res['total_value'] as num?)?.toDouble() ?? 0,
      );
    }
    throw Exception(
      (res is Map ? res['message'] : null) ?? 'Không chuyển kho được',
    );
  }

  Future<List<StockTransferRecord>> fetchStockTransfers({int limit = 30}) async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('stock_transfers')
        .select()
        .or('from_store_id.eq.$storeId,to_store_id.eq.$storeId')
        .order('created_at', ascending: false)
        .limit(limit);
    final list = List<Map<String, dynamic>>.from(rows as List);
    if (list.isEmpty) return [];
    final ids = list.map((e) => e['id'] as String).toList();
    final itemRows = await _sb
        .from('stock_transfer_items')
        .select()
        .inFilter('transfer_id', ids);
    final byTid = <String, List<StockTransferItemRecord>>{};
    for (final raw in (itemRows as List)) {
      final r = Map<String, dynamic>.from(raw as Map);
      final tid = (r['transfer_id'] ?? '').toString();
      byTid.putIfAbsent(tid, () => []).add(StockTransferItemRecord.fromMap(r));
    }
    return list
        .map((r) => StockTransferRecord.fromMap(r, items: byTid[r['id']] ?? const []))
        .toList();
  }
}

/// Nguyên liệu bị trừ khi bán: giá vốn theo ngày (yyyy-mm-dd) và từng nguyên liệu (cùng khoá với
/// getIngredientConsumption, thêm quy cách để ghi số như kho), xếp theo tiền giảm dần.
typedef SalesUsage = ({Map<String, double> costByDate, List<Map<String, dynamic>> ingredients});

/// Gom phiếu kho 'recipe_usage' ([moves]: product_id, delta âm, unit_cost_snapshot, created_at).
/// Ưu tiên [unit_cost_snapshot] chụp lúc bán; phiếu cũ chưa có thì fallback giá vốn hiện tại.
SalesUsage aggregateSalesUsage(
  List<Map<String, dynamic>> moves,
  Map<String, Map<String, dynamic>> products, {
  String costMethod = 'latest',
}) {
  final costByDate = <String, double>{};
  final agg = <String, Map<String, dynamic>>{};
  for (final m in moves) {
    final qty = -((m['delta'] as num?)?.toDouble() ?? 0); // phiếu trừ kho ghi số âm
    if (qty <= 0) continue;
    final id = '${m['product_id']}';
    final p = products[id];
    final snapCost = (m['unit_cost_snapshot'] as num?)?.toDouble() ?? 0;
    final unitCost = snapCost > 0
        ? snapCost
        : effectiveUnitCost(
            (p?['cost_price_latest'] as num?) ?? 0,
            (p?['cost_price'] as num?) ?? 0,
            method: costMethod,
          );
    final cost = qty * unitCost;
    final date = ymd(parseServerTime(m['created_at'] as String?) ?? DateTime.now());
    costByDate[date] = (costByDate[date] ?? 0) + cost;
    final a = agg.putIfAbsent(id, () => {
          'ingredient_id': id,
          'ingredient_name': p?['name'] as String? ?? '(nguyên liệu đã xoá)',
          'unit': p?['unit'] as String? ?? '',
          'conversion_rate': (p?['conversion_rate'] as num?)?.toDouble() ?? 0.0,
          'conversion_unit': p?['conversion_unit'] as String? ?? '',
          'total_qty': 0.0,
          'total_cost': 0.0,
        });
    a['total_qty'] = (a['total_qty'] as double) + qty;
    a['total_cost'] = (a['total_cost'] as double) + cost;
  }
  final ingredients = agg.values.toList()
    ..sort((a, b) => (b['total_cost'] as double).compareTo(a['total_cost'] as double));
  return (costByDate: costByDate, ingredients: ingredients);
}

