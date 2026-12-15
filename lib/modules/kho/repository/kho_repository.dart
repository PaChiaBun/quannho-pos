import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart'; // debugPrint
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../core/services/store_auth_service.dart';
import '../../../core/repositories/core_product_repository.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/paged_query.dart';
import '../../../core/utils/quantity_formatter.dart';
import '../../kho_chuyen_nghiep/repository/recipe_product_ids.dart';

// ─────────────────────────────────────────────────────────────────────────────
// KHO REPOSITORY — 100% Supabase
// stock_movements: APPEND-ONLY — không UPDATE/DELETE
// ─────────────────────────────────────────────────────────────────────────────
class KhoRepository {
  static SupabaseClient get _sb => Supabase.instance.client;
  final CoreProductRepository _productRepo;
  final _uuid = const Uuid();

  KhoRepository(this._productRepo);

  Future<String?> _storeId() async {
    final info = await StoreAuthService.getStoreInfo();
    return info['store_id'] as String?;
  }

  // ── Stock view (từ products) ──────────────────────────────────────────────

  Stream<List<StockItem>> watchAllStock() async* {
    yield* _productRepo.watchAll().map((products) =>
        products.map(StockItem.fromProduct).toList());
  }

  Stream<List<StockItem>> watchLowStock() async* {
    yield* _productRepo.watchAll().map((products) => products
        .where((p) => p.minStock > 0 && p.stockQty <= p.minStock)
        .map(StockItem.fromProduct)
        .toList());
  }

  // ── Stock movements ───────────────────────────────────────────────────────

  Stream<T> _robustStream<T>(
    String table,
    String columnFilter,
    String valueFilter,
    T Function(List<Map<String, dynamic>>) mapper,
  ) async* {
    Future<T> fetch() async {
      final rows = await _sb.from(table).select().eq(columnFilter, valueFilter);
      return mapper(rows);
    }

    // Initial fetch
    try {
      yield await fetch();
    } catch (e) {
      print('[RobustStream] Initial fetch err on $table: $e');
    }

    // Realtime connection with fallback to polling on async errors (e.g. RealtimeSubscribeException)
    while (true) {
      try {
        final stream = _sb.from(table).stream(primaryKey: ['id']).eq(columnFilter, valueFilter);
        await for (final rows in stream) {
          yield mapper(rows);
        }
      } catch (e) {
        print('[RobustStream] Realtime err on $table: $e. Falling back to poll 10s.');
        
        // Polling âm thầm 10 giây (chia làm 2 lần 5s) trước khi thử kết nối lại Realtime
        await Future.delayed(const Duration(seconds: 5));
        try {
          yield await fetch();
        } catch (_) {}
        
        await Future.delayed(const Duration(seconds: 5));
        try {
          yield await fetch();
        } catch (_) {}
      }
    }
  }

  Stream<List<StockMovementModel>> watchMovements(String productId) async* {
    final storeId = await _storeId();
    if (storeId == null) { yield []; return; }

    // Lọc theo món ở máy chủ, lấy 1.000 phiếu mới nhất (trước đây đọc cả bảng phiếu kho của
    // quán — > 1.000 phiếu thì nhận phiếu cũ ngẫu nhiên, thiếu phiếu mới).
    yield* watchByRefetch(
        table: 'stock_movements',
        storeId: storeId,
        fetch: () async {
          final rows = await _sb
              .from('stock_movements')
              .select()
              .eq('store_id', storeId)
              .eq('product_id', productId)
              .order('created_at', ascending: false)
              .limit(1000);
          return rows.map(StockMovementModel.fromMap).toList();
        }
    );
  }

  Stream<List<StockMovementModel>> watchRecentMovements({int limit = 50}) async* {
    final storeId = await _storeId();
    if (storeId == null) { yield []; return; }

    // Sắp xếp + giới hạn ở máy chủ (trước đây "mới nhất" chọn trong 1.000 phiếu cũ ngẫu nhiên).
    yield* watchByRefetch(
        table: 'stock_movements',
        storeId: storeId,
        fetch: () async {
          final rows = await _sb
              .from('stock_movements')
              .select()
              .eq('store_id', storeId)
              .order('created_at', ascending: false)
              .limit(limit);
          return rows.map(StockMovementModel.fromMap).toList();
      }
    );
  }

  // ── Nhập hàng ─────────────────────────────────────────────────────────────

  Future<void> receiveStock({
    required String productId,
    required String productName,
    required double quantity,
    required double unitCost,
    String? supplierId,
    String? supplierName,
    String? reference,
    String? note,
      String fundType = 'cash'}) async {
    assert(quantity > 0);
    assert(fundType == 'cash' || fundType == 'bank');
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final now        = DateTime.now().toUtc().toIso8601String();
    final movementId = _uuid.v4(); // dùng chung cho stock_movement + finance_record

    // 1. Ghi stock_movement (APPEND-ONLY) — delta là numeric(12,3)
    await _sb.from('stock_movements').insert({
      'id':           movementId,
      'store_id':     storeId,
      'product_id':   productId,
      'delta':        double.parse(quantity.toStringAsFixed(3)),
      'reason':       'purchase',
      'note':         supplierName != null
          ? '$supplierName${note != null ? ' — $note' : ''}'
          : note,
      if (unitCost > 0) 'unit_cost_snapshot': unitCost,
      'created_at':   now,
    });

    // Tính giá vốn bình quân (WAC) trước khi cộng tồn
    double newAvgCost = unitCost;
    if (unitCost > 0) {
      try {
        final existing = await _productRepo.getById(productId);
        if (existing != null && existing.stockQty > 0) {
          final oldCost = existing.costPrice > 0 ? existing.costPrice : existing.costPriceLatest;
          if (oldCost > 0) {
            newAvgCost = ((existing.stockQty * oldCost) + (quantity * unitCost)) /
                (existing.stockQty + quantity);
          }
        }
      } catch (_) {}
    }

    // 2. Cập nhật stock_qty trên products
    await _productRepo.updateStockQty(productId, quantity);

    // Cập nhật cost_price (WAC) + cost_price_latest + NCC gần nhất
    if (unitCost > 0 || supplierId != null) {
      try {
        await _sb.from('products').update({
          if (unitCost > 0) 'cost_price': double.parse(newAvgCost.toStringAsFixed(2)),
          if (unitCost > 0) 'cost_price_latest': unitCost,
          if (supplierId != null) 'preferred_supplier_id': supplierId,
        }).eq('id', productId);
      } catch (e) {
        debugPrint('[Kho] ⚠️ cost_price_latest update failed for $productId: $e');
      }
    }

    // 3. Ghi finance_record tự động (expense: nhập hàng) — reference_id → movementId
    // ‼️ FIX Bug #39: wrap silent fail — trước đây không có try/catch → lỗi schema block toàn bộ nhập hàng
    try {
      await _sb.from('finance_records').insert({
        'id':           _uuid.v4(),
        'store_id':     storeId,
        'type':         'expense',
        'amount':       quantity * unitCost,
        'description':  'Nhập hàng: $productName',
        'reference_id': movementId,  // ← audit trail: trace về stock_movement
        'is_auto':      true,
        'recorded_at':  now,
        'fund_type':    fundType,
      });
    } catch (e) {
      debugPrint('[Kho] ⚠️ receiveStock finance_record failed: $e');
    }
    AppLogger.info('kho', 'Nhap kho nhanh san pham $productName - So luong: $quantity.');
  } // end receiveStock

  /// Điều chỉnh kho thủ công
  Future<void> adjustStock({

    required String productId,
    required double quantity,
    required String reason,
    String? note,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final now = DateTime.now().toUtc().toIso8601String();

    await _sb.from('stock_movements').insert({
      'id':         _uuid.v4(),
      'store_id':   storeId,
      'product_id': productId,
      'delta':      double.parse(quantity.toStringAsFixed(3)),
      'reason':     reason,
      'note':       note,
      'created_at': now,
    });

    await _productRepo.updateStockQty(productId, quantity);

    try {
      final prod = await _productRepo.getById(productId);
      final prodName = prod?.name ?? productId;
      AppLogger.info('kho', 'Dieu chinh ton kho san pham $prodName. Ly do: $reason. Thay doi: $quantity.');
    } catch (_) {}
  }

  // ── Suppliers ─────────────────────────────────────────────────────────────

  Stream<List<SupplierModel>> watchSuppliers() async* {
    final storeId = await _storeId();
    if (storeId == null) { yield []; return; }
    yield* _robustStream(
      'suppliers', 'store_id', storeId,
      (rows) => rows
          .where((r) => r['is_deleted'] != true)
          .map(SupplierModel.fromMap)
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name))
    );
  }

  Future<List<SupplierModel>> fetchSuppliers() async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('suppliers')
        .select()
        .eq('store_id', storeId)
        .eq('is_deleted', false)
        .order('name');
    return rows.map(SupplierModel.fromMap).toList();
  }

  Future<String> addSupplier({
    required String name,
    String? phone,
    String? address,
    String? note,
    String? contactPerson,
    String? email,
    String? category,
    String? paymentTerms,
    String? bankAccount,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');
    final id = _uuid.v4();
    await _sb.from('suppliers').insert({
      'id': id, 'store_id': storeId,
      'name': name, 'phone': phone,
      'address': address, 'note': note,
      'contact_person': contactPerson,
      'email': email,
      'category': category,
      'payment_terms': paymentTerms,
      'bank_account': bankAccount,
    });
    return id;
  }

  Future<void> updateSupplier(String id, {
    required String name,
    String? phone,
    String? address,
    String? note,
    String? contactPerson,
    String? email,
    String? category,
    String? paymentTerms,
    String? bankAccount,
  }) async {
    await _sb.from('suppliers').update({
      'name': name, 'phone': phone,
      'address': address, 'note': note,
      'contact_person': contactPerson,
      'email': email,
      'category': category,
      'payment_terms': paymentTerms,
      'bank_account': bankAccount,
    }).eq('id', id);
  }

  Future<void> deleteSupplier(String id) async {
    await _sb.from('suppliers').update({'is_deleted': true}).eq('id', id);
  }

  // ── Purchase Orders ───────────────────────────────────────────────────────

  Stream<List<PurchaseOrderModel>> watchPurchaseOrders() async* {
    final storeId = await _storeId();
    if (storeId == null) { yield []; return; }
    yield* _robustStream(
      'purchase_orders', 'store_id', storeId,
      (rows) => rows,
    ).asyncMap((rows) async {
          if (rows.isEmpty) return <PurchaseOrderModel>[];

          // Sort theo ngày giảm dần
          rows.sort((a, b) =>
              (b['created_at'] as String).compareTo(a['created_at'] as String));

          // Fetch items của tất cả PO trong 1 query
          final poIds = rows.map((r) => r['id'] as String).toList();
          final itemRows = await _sb
              .from('purchase_items')
              .select()
              .inFilter('po_id', poIds);

          // Group items theo po_id
          final itemsByPo = <String, List<PurchaseItemModel>>{};
          for (final row in itemRows) {
            final r = row as Map<String, dynamic>;
            final poId = r['po_id'] as String? ?? '';
            itemsByPo.putIfAbsent(poId, () => []).add(PurchaseItemModel.fromMap(r));
          }

          // Build models kèm items
          return rows.map((row) {
            final id = row['id'] as String;
            return PurchaseOrderModel.fromMap({...row, '__items': itemsByPo[id] ?? []});
          }).toList();
        });
  }

  Future<List<PurchaseOrderModel>> fetchPurchaseOrders() async {
    final storeId = await _storeId();
    if (storeId == null) return [];

    final poRows = await _sb
        .from('purchase_orders')
        .select()
        .eq('store_id', storeId)
        .order('created_at', ascending: false);

    if (poRows.isEmpty) return [];

    final poIds = poRows.map((r) => r['id'] as String).toList();
    final itemRows = await _sb
        .from('purchase_items')
        .select()
        .inFilter('po_id', poIds);

    final itemsByPo = <String, List<PurchaseItemModel>>{};
    for (final r in itemRows) {
      final poId = r['po_id'] as String? ?? '';
      itemsByPo.putIfAbsent(poId, () => []).add(PurchaseItemModel.fromMap(r));
    }

    return poRows.map((r) {
      final id = r['id'] as String;
      return PurchaseOrderModel.fromMap({...r, '__items': itemsByPo[id] ?? []});
    }).toList();
  }

  Future<List<PurchaseItemModel>> getPurchaseItems(String poId) async {
    final rows = await _sb
        .from('purchase_items')
        .select()
        .eq('po_id', poId);
    return rows.map(PurchaseItemModel.fromMap).toList();
  }

  /// Fetch PO tươi từ DB theo ID (dùng khi cần dữ liệu mới nhất, tránh timing của stream)
  Future<PurchaseOrderModel?> fetchPurchaseOrderById(String poId) async {
    try {
      final row = await _sb
          .from('purchase_orders')
          .select()
          .eq('id', poId)
          .maybeSingle();
      if (row == null) return null;
      final items = await getPurchaseItems(poId);
      return PurchaseOrderModel.fromMap({...row, '__items': items});
    } catch (e) {
      debugPrint('[KhoRepo] fetchPurchaseOrderById error: $e');
      return null;
    }
  }

  /// Trả về URL ảnh hoá đơn cuối cùng (sau upload nếu có)
  Future<String?> updatePurchaseOrderInfo(
    String poId, {
    String? note,
    String? supplierName,
    String? supplierId,
    String? newInvoiceImagePath,
    String? existingInvoiceImageUrl,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    String? invoiceImageUrl = existingInvoiceImageUrl;

    // Upload ảnh mới nếu có — KHÔNG catch silently để UI biết lỗi
    if (newInvoiceImagePath != null) {
      final bytes = await File(newInvoiceImagePath).readAsBytes();
      final rawExt = newInvoiceImagePath.split('.').last.split('?').first.toLowerCase();
      final ext    = ['jpeg', 'png', 'webp'].contains(rawExt) ? rawExt : 'jpeg';
      final mimeType = ext == 'png'  ? 'image/png'
                     : ext == 'webp' ? 'image/webp' : 'image/jpeg';
      final path = 'purchase-invoices/$storeId/$poId-edit.$ext';
      await _sb.storage.from('invoices').uploadBinary(
          path, bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: true));
      final publicUrl = _sb.storage.from('invoices').getPublicUrl(path);
      // cache-buster để Image.network tải lại ảnh mới
      invoiceImageUrl = '$publicUrl?t=${DateTime.now().millisecondsSinceEpoch}';
      debugPrint('[KhoRepo] ✅ Invoice image uploaded: $path');
    }

    await _sb.from('purchase_orders').update({
      'note':               note,
      'supplier_name':      supplierName ?? '',
      'supplier_id':        supplierId,
      'invoice_image_url':  invoiceImageUrl,
    }).eq('id', poId);

    return invoiceImageUrl;
  }

  /// Tạo phiếu nhập hàng đầy đủ:
  /// 1. purchase_orders + purchase_items
  /// 2. stock_movements cho từng sản phẩm
  /// 3. Cập nhật products.stock_qty
  /// 4. Một finance_record cho tổng phiếu
  Future<String> createPurchaseOrder({
    required List<PurchaseOrderLine> lines,
    String? supplierId,
    String? supplierName,
    String? note,
    DateTime? importDate,
    String? invoiceImagePath,
    String fundType = 'cash',
  }) async {
    assert(lines.isNotEmpty);
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    final poId    = _uuid.v4();
    final dateRef = importDate ?? DateTime.now();
    final dateStr = DateFormat('yyMMdd').format(dateRef);
    final poNumber = 'PO-$dateStr-${poId.substring(0, 4).toUpperCase()}';
    final total   = lines.fold<double>(0, (s, l) => s + l.quantity * l.unitCost);
    final importAt = dateRef.toUtc().toIso8601String();

    // Upload ảnh hoá đơn nếu có
    String? invoiceImageUrl;
    if (invoiceImagePath != null) {
      try {
        final bytes = await File(invoiceImagePath).readAsBytes();
        final rawExt = invoiceImagePath.split('.').last.split('?').first.toLowerCase();
        // Chuẩn hoá extension và MIME type
        final ext      = ['jpeg','png','webp'].contains(rawExt) ? rawExt : 'jpeg';
        final mimeType = ext == 'png' ? 'image/png'
                       : ext == 'webp' ? 'image/webp'
                       : 'image/jpeg'; // jpg, jpeg, heic đều dùng image/jpeg
        final path     = 'purchase-invoices/$storeId/$poId.$ext';
        debugPrint('[KhoRepo] Uploading invoice: $path ($mimeType, ${bytes.length} bytes)');
        await _sb.storage.from('invoices').uploadBinary(
            path, bytes,
            fileOptions: FileOptions(contentType: mimeType, upsert: true));
        invoiceImageUrl = _sb.storage.from('invoices').getPublicUrl(path);
        debugPrint('[KhoRepo] Invoice URL: $invoiceImageUrl');
      } catch (e) {
        debugPrint('[KhoRepo] ⚠️ Invoice upload failed: $e');
      }
    }

    // 1. Tạo purchase_order
    await _sb.from('purchase_orders').insert({
      'id':                 poId,
      'store_id':           storeId,
      'po_number':          poNumber,
      'supplier_id':        supplierId,
      'supplier_name':      supplierName ?? '',
      'status':             'received',
      'total_cost':         total,
      'total_amount':       total,
      'note':               note,
      'invoice_image_url':  invoiceImageUrl,    // ← fix: đã bị bỏ sót
      'created_at':         importAt,
    });

    // 2. Tạo purchase_items + stock_movements + cập nhật stock
    for (final line in lines) {
      // purchase_item
      final expiryIso = line.expiryDate != null
          ? DateFormat('yyyy-MM-dd').format(line.expiryDate!)
          : null;
      await _sb.from('purchase_items').insert({
        'id':           _uuid.v4(),
        'po_id':        poId,
        'product_id':   line.productId,
        'product_name': line.productName,
        'quantity':     line.quantity,
        'unit_cost':    line.unitCost,
        'subtotal':     line.quantity * line.unitCost,
        if (expiryIso != null) 'expiry_date': expiryIso,
      });

      // stock_movement (APPEND-ONLY) — delta là numeric(12,3)
      await _sb.from('stock_movements').insert({
        'id':         _uuid.v4(),
        'store_id':   storeId,
        'product_id': line.productId,
        'delta':      double.parse(line.quantity.toStringAsFixed(3)),
        'reason':     'purchase',
        'reference_id': poId,
        'note':       'Phiếu $poNumber',
        if (line.unitCost > 0) 'unit_cost_snapshot': line.unitCost,
        if (expiryIso != null) 'expiry_date': expiryIso,
        'created_at': importAt,
      });

      // Lấy thông tin sản phẩm hiện tại để tính giá vốn bình quân tức thời
      final product = await _productRepo.getById(line.productId);
      double newCost = line.unitCost;
      if (product != null) {
        final oldQty = product.stockQty;
        final oldCost = product.costPrice > 0 ? product.costPrice : product.costPriceLatest;
        if (oldQty > 0 && oldCost > 0) {
          newCost = ((oldQty * oldCost) + (line.quantity * line.unitCost)) / (oldQty + line.quantity);
        }
      }

      // Cập nhật stock_qty
      await _productRepo.updateStockQty(line.productId, line.quantity);

      // Cập nhật cost_price (bình quân mới), cost_price_latest và NCC mặc định
      if (line.unitCost > 0 || supplierId != null) {
        try {
          await _sb.from('products').update({
            if (line.unitCost > 0) 'cost_price':        double.parse(newCost.toStringAsFixed(2)),
            if (line.unitCost > 0) 'cost_price_latest': line.unitCost,
            if (supplierId != null) 'preferred_supplier_id': supplierId,
          }).eq('id', line.productId);
        } catch (e) {
          debugPrint('[Kho] ⚠️ cost_price update failed for ${line.productId}: $e');
        }
      }
    }
    CoreProductRepository.notifyDataChanged(storeId);

    // 3. Finance record (1 phiếu cho cả PO) — silent fail nếu Finance module tắt
    try {
      await _sb.from('finance_records').insert({
        'id':          _uuid.v4(),
        'store_id':    storeId,
        'type':        'expense',
        'amount':      total,
        'description': 'Nhập hàng $poNumber${supplierName != null ? ' — $supplierName' : ''}',
        'reference_id': poId,
        'is_auto':     true,
        'recorded_at': importAt,
        'fund_type':   fundType,
      });
    } catch (e) {
      debugPrint('[Kho] ⚠️ PO finance_record insert failed: $e');
    }

    return poId;
  }

  /// Huỷ phiếu nhập: hoàn kho + đánh dấu cancelled + ghi finance + notification
  Future<void> cancelPurchaseOrder(String poId, {
    String? cancelReason,
    String? cancelledBy,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    // ‼️ FIX Bug #43: idempotency guard — tránh double-cancel hoàn kho 2 lần
    // Nếu PO đã cancelled: hoàn kho 2 lần → stock âm + 2 finance income records
    final poStatus = await _sb.from('purchase_orders')
        .select('status')
        .eq('id', poId)
        .maybeSingle();
    if (poStatus == null) throw Exception('Phiếu nhập không tồn tại');
    if (poStatus['status'] == 'cancelled') {
      debugPrint('[Kho] cancelPurchaseOrder: PO $poId đã cancelled, bỏ qua');
      return;
    }

    // 1. Load items của PO
    final items = await getPurchaseItems(poId);
    if (items.isEmpty) throw Exception('Không tìm thấy sản phẩm trong phiếu');


    // 2. Kiểm tra stock không bị âm
    for (final item in items) {
      if (item.productId.isEmpty) continue;
      final rows = await _sb
          .from('products')
          .select('stock_qty, name')
          .eq('id', item.productId)
          .maybeSingle();
      if (rows == null) continue;
      final currentStock = (rows['stock_qty'] as num?)?.toDouble() ?? 0;
      if (currentStock - item.quantity < 0) {
        throw Exception(
            '"${item.productName}" chỉ còn ${currentStock.toStringAsFixed(0)} '
            '— không đủ để hoàn kho ${item.quantity.toStringAsFixed(0)}');
      }
    }

    final now = DateTime.now().toUtc().toIso8601String();

    // 3. Load PO
    final poRow = await _sb
        .from('purchase_orders')
        .select('po_number, total_amount, total_cost')
        .eq('id', poId)
        .single();
    final poNumber    = poRow['po_number'] as String? ?? poId;
    final totalAmount = (poRow['total_amount'] as num?)?.toDouble() ??
                        (poRow['total_cost'] as num?)?.toDouble() ?? 0;

    // 4. Hoàn kho
    for (final item in items) {
      if (item.productId.isEmpty) continue;
      final noteText = cancelReason != null
          ? 'Huỷ phiếu $poNumber — Lý do: $cancelReason'
          : 'Huỷ phiếu $poNumber';
      await _sb.from('stock_movements').insert({
        'id':         _uuid.v4(),
        'store_id':   storeId,
        'product_id': item.productId,
        'delta':      double.parse((-item.quantity).toStringAsFixed(3)),
        'reason':     'cancel_purchase',
        'note':       noteText,
        'created_at': now,
      });
      await _productRepo.updateStockQty(item.productId, -item.quantity);
    }

    // 5. Update PO status + lưu lý do huỷ
    await _sb
        .from('purchase_orders')
        .update({
          'status': 'cancelled',
          if (cancelReason != null) 'cancel_reason': cancelReason,
          if (cancelledBy != null)  'cancelled_by':  cancelledBy,
          'cancelled_at': now,
        })
        .eq('id', poId);

    // 6. Finance hoàn tiền (silent fail)
    try {
      String fundType = 'cash';
      try {
        final origFinance = await _sb
            .from('finance_records')
            .select('fund_type')
            .eq('store_id', storeId)
            .eq('reference_id', poId)
            .eq('type', 'expense')
            .maybeSingle();
        if (origFinance != null) {
          fundType = origFinance['fund_type'] as String? ?? 'cash';
        }
      } catch (_) {}

      await _sb.from('finance_records').insert({
        'id':           _uuid.v4(),
        'store_id':     storeId,
        'type':         'income',
        'amount':       totalAmount,
        'description':  'Huỷ nhập hàng $poNumber${cancelReason != null ? ' — $cancelReason' : ''}',
        'reference_id': poId,
        'is_auto':      true,
        'recorded_at':  now,
        'fund_type':    fundType,
      });
    } catch (e) {
      debugPrint('[Kho] ⚠️ cancel finance_record insert failed: $e');
    }

    // 7. Ghi notification cho chủ quán (silent fail)
    try {
      final actor = cancelledBy ?? 'Hệ thống';
      final body  = cancelReason != null
          ? '$actor đã huỷ phiếu $poNumber. Lý do: $cancelReason'
          : '$actor đã huỷ phiếu $poNumber';
      await _sb.from('notifications').insert({
        'id':         _uuid.v4(),
        'store_id':   storeId,
        'type':       'po_cancelled',
        'title':      'Phiếu nhập bị huỷ',
        'body':       body,
        'reference_id': poId,
        'is_read':    false,
        'created_at': now,
      });
    } catch (_) {}
  }

  // ── Stats ─────────────────────────────────────────────────────────────────

  /// Món có công thức gắn máy bán hàng (xem [fetchRecipeProductIds]). Lỗi đọc → rỗng: màn Kho vẫn
  /// chạy, chỉ là chưa tách được món theo công thức.
  Future<Set<String>> recipeProductIds() async {
    final storeId = await _storeId();
    if (storeId == null) return {};
    try {
      return await fetchRecipeProductIds(_sb, storeId);
    } catch (e, st) {
      AppLogger.error('kho', 'Đọc món có công thức thất bại: $e', e, st);
      return {};
    }
  }

  /// [recipeProductIds]: món có công thức — bán chỉ trừ nguyên liệu nên tồn của chính món
  /// (thường để sẵn "1000 ly") không cộng vào giá trị kho.
  Future<KhoStats> getStats({Set<String> recipeProductIds = const {}}) async {
    final storeId = await _storeId();
    if (storeId == null) return KhoStats.empty;

    final rows = await _sb
        .from('products')
        .select()
        .eq('store_id', storeId)
        .eq('is_deleted', false);

    final products = rows.map(ProductModel.fromMap).toList();
    final lowStock  = products.where((p) => p.minStock > 0 && p.stockQty <= p.minStock).length;
    // Chỉ món có theo dõi tồn (tồn tối thiểu > 0) — món 'Không theo dõi' không tính hết hàng.
    final outOfStock =
        products.where((p) => p.minStock > 0 && p.stockQty <= 0).length;
    final totalValue = products.fold<double>(0, (s, p) {
      if (recipeProductIds.contains(p.id)) return s;
      // ‼️ FIX: dùng costPriceLatest nếu > 0, fallback về costPrice
      final effectiveCost = p.costPriceLatest > 0 ? p.costPriceLatest : p.costPrice;
      return s + (p.stockQty > 0 ? p.stockQty : 0) * effectiveCost; // tồn âm không kéo giảm giá trị kho
    });

    // ‼️ FIX Bug #23: dùng DateTime(y,m,d) thay .copyWith() — tránh lệch giờ DST
    // cũng thêm lt (exclusive upper bound) — nhất quán với toàn hệ thống
    final now2       = DateTime.now();
    final startOfDay = DateTime(now2.year, now2.month, now2.day).toUtc().toIso8601String();
    final endOfDay   = DateTime(now2.year, now2.month, now2.day + 1).toUtc().toIso8601String();
    final todayIn = await _sb
        .from('stock_movements')
        .select()
        .eq('store_id', storeId)
        .eq('reason', 'purchase')
        .gte('created_at', startOfDay)
        .lt('created_at', endOfDay); // exclusive upper — nhất quán với finance
    // ‼️ FIX: tính todayInCost thực bằng cách join cost_price_latest
    final todayInQty = todayIn.fold<double>(0, (s, m) => s + ((m['delta'] as num?)?.toDouble() ?? 0));
    double todayInCost = 0;
    if (todayIn.isNotEmpty) {
      final productIds = todayIn
          .map((m) => m['product_id'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      if (productIds.isNotEmpty) {
        final costRows = await _sb
            .from('products')
            .select('id, cost_price_latest, cost_price')
            .eq('store_id', storeId)
            .inFilter('id', productIds);
        final costMap = <String, double>{};
        for (final r in (costRows as List)) {
          final id = r['id'] as String;
          final latest = (r['cost_price_latest'] as num?)?.toDouble() ?? 0;
          final base   = (r['cost_price'] as num?)?.toDouble() ?? 0;
          costMap[id]  = latest > 0 ? latest : base;
        }
        for (final m in todayIn) {
          final pid  = m['product_id'] as String? ?? '';
          final delta = (m['delta'] as num?)?.toDouble() ?? 0;
          todayInCost += delta * (costMap[pid] ?? 0);
        }
      }
    }

    return KhoStats(
      totalItems:      products.length,
      lowStockItems:   lowStock,
      outOfStockItems: outOfStock,
      totalValue:      totalValue,
      todayInQty:      todayInQty,
      todayInCost:     todayInCost,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DATA CLASSES
// ─────────────────────────────────────────────────────────────────────────────

class StockItem {
  final String id;
  final String name;
  final String unit;
  final String? sku;
  final String? category;
  final String? imageUrl;
  final double stockQty;
  final double minStock;
  final double parStock;
  final String? preferredSupplierId;
  final double? shelfLifeHours;
  final double costPrice;
  final double costPriceLatest;
  final double sellPrice;
  final String productType;
  final bool isTopping;
  final String toppingUnit;
  final String stationCode;
  final bool isAvailable;
  final bool isActive;
  final double conversionRate;
  final String conversionUnit;

  const StockItem({
    required this.id,
    required this.name,
    required this.unit,
    this.sku,
    this.category,
    this.imageUrl,
    required this.stockQty,
    required this.minStock,
    this.parStock = 0,
    this.preferredSupplierId,
    this.shelfLifeHours,
    required this.costPrice,
    this.costPriceLatest = 0,
    required this.sellPrice,
    this.productType = 'finished',
    this.isTopping = false,
    this.toppingUnit = 'phần',
    this.stationCode = 'bep_nong',
    this.isAvailable = true,
    this.isActive = true,
    this.conversionRate = 0,
    this.conversionUnit = '',
  });

  factory StockItem.fromProduct(ProductModel p) => StockItem(
        id:               p.id,
        name:             p.name,
        unit:             p.unit,
        sku:              p.sku,
        category:         p.category,
        imageUrl:         p.imageUrl,
        stockQty:         p.stockQty,
        minStock:         p.minStock,
        parStock:         p.parStock,
        preferredSupplierId: p.preferredSupplierId,
        shelfLifeHours:   p.shelfLifeHours,
        costPrice:        p.costPrice,
        costPriceLatest:  p.costPriceLatest,
        sellPrice:        p.sellPrice,
        productType:      p.productType,
        isTopping:        p.isTopping,
        toppingUnit:      p.toppingUnit,
        stationCode:      p.stationCode,
        isAvailable:      p.isAvailable,
        isActive:         p.isActive,
        conversionRate:   p.conversionRate,
        conversionUnit:   p.conversionUnit,
      );

  StockStatus get status {
    // Không đặt tồn tối thiểu = không theo dõi tồn → không báo "Hết hàng" (khớp màn Bán hàng:
    // chỉ khoá món có tồn tối thiểu mà tồn ≤ 0).
    if (minStock <= 0) return StockStatus.untracked;
    if (stockQty <= 0) return StockStatus.outOfStock;
    if (stockQty <= minStock) return StockStatus.low;
    return StockStatus.ok;
  }

  double get stockValue {
    final effectiveCost = costPriceLatest > 0 ? costPriceLatest : costPrice;
    return (stockQty > 0 ? stockQty : 0) * effectiveCost; // tồn âm không phải hàng có thật
  }

  /// Món không theo dõi tồn vẫn bị trừ khi bán nên có thể âm — hiện chữ thay số âm gây hiểu nhầm.
  String get stockLabel => status == StockStatus.untracked && stockQty < 0
      ? 'Không theo dõi'
      : formattedStockDisplay;

  /// Hiển thị tồn kho thông minh (ví dụ: '9 lon + 355 ml')
  String get formattedStockDisplay => formatQty(stockQty);

  /// Một số lượng bất kỳ theo đơn vị kho của món này, cùng kiểu với tồn (sổ sách kiểm kê, hao hụt…).
  String formatQty(num qty) => fmtStock(qty, unit,
      conversionRate: conversionRate, conversionUnit: conversionUnit);

  /// Số biến động (+/−) của món này, cùng kiểu với tồn (Biến động kho, Lịch sử xuất nhập, Hao hụt).
  String formatDelta(num delta) => fmtStockDelta(delta, unit,
      conversionRate: conversionRate, conversionUnit: conversionUnit);
}

enum StockStatus { ok, low, outOfStock, untracked }

class StockMovementModel {
  final String id;
  final String productId;
  final double delta;
  final String reason;
  final String? note;
  final String createdAt;

  const StockMovementModel({
    required this.id,
    required this.productId,
    required this.delta,
    required this.reason,
    this.note,
    required this.createdAt,
  });

  factory StockMovementModel.fromMap(Map<String, dynamic> m) =>
      StockMovementModel(
        id:        m['id'] as String,
        productId: m['product_id'] as String? ?? '',
        // ‼️ FIX Bug #46: null-safe cast — delta NULL crash khi schema migration
        delta:     (m['delta'] as num?)?.toDouble() ?? 0,
        reason:    m['reason'] as String? ?? '',
        note:      m['note'] as String?,
        createdAt: m['created_at'] as String? ?? '',
      );
}

class SupplierModel {
  final String id;
  final String name;
  final String? phone;
  final String? address;
  final String? note;
  final String? contactPerson;
  final String? email;
  final String? category;
  final String? paymentTerms;
  final String? bankAccount;

  const SupplierModel({
    required this.id,
    required this.name,
    this.phone,
    this.address,
    this.note,
    this.contactPerson,
    this.email,
    this.category,
    this.paymentTerms,
    this.bankAccount,
  });

  factory SupplierModel.fromMap(Map<String, dynamic> m) => SupplierModel(
    id:            m['id'] as String,
    name:          m['name'] as String,
    phone:         m['phone'] as String?,
    address:       m['address'] as String?,
    note:          m['note'] as String?,
    contactPerson: m['contact_person'] as String?,
    email:         m['email'] as String?,
    category:      m['category'] as String?,
    paymentTerms:  m['payment_terms'] as String?,
    bankAccount:   m['bank_account'] as String?,
  );
}

class PurchaseOrderLine {
  final String productId;
  final String productName;
  final String unit;
  final double quantity;
  final double unitCost;
  final DateTime? expiryDate;

  const PurchaseOrderLine({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.quantity,
    required this.unitCost,
    this.expiryDate,
  });

  double get subtotal => quantity * unitCost;
}

class PurchaseOrderModel {
  final String id;
  final String poNumber;
  final String? supplierId;
  final String? supplierName;
  final String status;
  final double totalAmount;
  final String? note;
  final String createdAt;
  final String? invoiceImageUrl;
  final List<PurchaseItemModel> items;

  const PurchaseOrderModel({
    required this.id,
    required this.poNumber,
    this.supplierId,
    this.supplierName,
    required this.status,
    required this.totalAmount,
    this.note,
    required this.createdAt,
    this.invoiceImageUrl,
    this.items = const [],
  });

  factory PurchaseOrderModel.fromMap(Map<String, dynamic> m) {
    // Items pre-assembled by fetchPurchaseOrders() under '__items' key
    final prebuiltItems = m['__items'] as List<PurchaseItemModel>?;
    return PurchaseOrderModel(
      id:              m['id'] as String,
      poNumber:        m['po_number'] as String? ?? '',
      supplierId:      m['supplier_id'] as String?,
      supplierName:    m['supplier_name'] as String?,
      status:          m['status'] as String? ?? 'received',
      totalAmount:     (m['total_amount'] as num?)?.toDouble() ??
                       (m['total_cost'] as num?)?.toDouble() ?? 0,
      note:            m['note'] as String?,
      createdAt:       m['created_at'] as String? ?? '',
      invoiceImageUrl: m['invoice_image_url'] as String?,
      items: prebuiltItems ?? [],
    );
  }
}

class PurchaseItemModel {
  final String id;
  final String productId;
  final String productName;
  final double quantity;
  final double unitCost;
  final double subtotal;
  final String? expiryDate;

  const PurchaseItemModel({
    required this.id,
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitCost,
    required this.subtotal,
    this.expiryDate,
  });

  factory PurchaseItemModel.fromMap(Map<String, dynamic> m) =>
      PurchaseItemModel(
        id:          m['id'] as String,
        productId:   m['product_id'] as String? ?? '',
        productName: m['product_name'] as String? ?? '',
        quantity:    (m['quantity'] as num?)?.toDouble() ?? 0,
        unitCost:    (m['unit_cost'] as num?)?.toDouble() ?? 0,
        subtotal:    (m['subtotal'] as num?)?.toDouble() ?? 0,
        expiryDate:  m['expiry_date'] as String?,
      );
}

class KhoStats {
  final int totalItems;
  final int lowStockItems;
  final int outOfStockItems;
  final double totalValue;
  final double todayInQty;
  final double todayInCost;

  const KhoStats({
    required this.totalItems, required this.lowStockItems,
    required this.outOfStockItems, required this.totalValue,
    required this.todayInQty, required this.todayInCost,
  });

  static const empty = KhoStats(
    totalItems: 0, lowStockItems: 0, outOfStockItems: 0,
    totalValue: 0, todayInQty: 0, todayInCost: 0,
  );
}
