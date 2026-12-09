import 'dart:async';
import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../services/store_auth_service.dart';
import '../utils/app_logger.dart';
import '../utils/paged_query.dart' show watchByRefetch;
import '../utils/string_utils.dart' show hasLineTotalToppings;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─────────────────────────────────────────────────────────────────────────────
// MODELS
// ─────────────────────────────────────────────────────────────────────────────
class BanZoneModel {
  final String id;
  final String storeId;
  final String name;
  final int colorValue;
  final int iconCode;
  final int sortOrder;
  final bool isActive;

  const BanZoneModel({
    required this.id,
    required this.storeId,
    required this.name,
    required this.colorValue,
    required this.iconCode,
    required this.sortOrder,
    required this.isActive,
  });

  /// DB dùng 'color' (text hex #RRGGBB) → convert từ int 0xFFRRGGBB
  static String _intToHex(int v) =>
      '#${(v & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// DB 'color' hex → int 0xFFRRGGBB
  static int _hexToInt(String? hex) {
    if (hex == null || hex.isEmpty) return 0xFF1C2151;
    final h = hex.replaceAll('#', '');
    return int.tryParse('FF$h', radix: 16) ?? 0xFF1C2151;
  }

  factory BanZoneModel.fromMap(Map<String, dynamic> m) => BanZoneModel(
    id: m['id'] as String,
    storeId: m['store_id'] as String? ?? '',
    name: m['name'] as String? ?? '',
    // DB có 'color' (text hex) — fallback sang 'color_value' (int) nếu có
    colorValue: m['color_value'] != null
        ? (m['color_value'] as num).toInt()
        : _hexToInt(m['color'] as String?),
    iconCode: m['icon_code'] as int? ?? 0xe318,
    sortOrder: m['sort_order'] as int? ?? 0,
    isActive: m['is_active'] as bool? ?? true,
  );

  Map<String, dynamic> toMap() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      'id': id,
      'store_id': storeId,
      'name': name,
      'color': _intToHex(colorValue), // ← tên cột đúng trong DB thực tế
      'icon_code': iconCode,
      'sort_order': sortOrder,
      'is_active': isActive,
      'created_at': now,
      'updated_at': now,
    };
  }
}

class BanTableModel {
  final String id;
  final String zoneId;
  final String storeId;
  final String label;
  final int seats;
  final int sortOrder;
  final bool isActive;
  final double? posX;
  final double? posY;
  /// Bàn tính giờ: món giá giờ (giá bán của món = giá một giờ). null = bàn thường.
  final String? giaGioProductId;

  const BanTableModel({
    required this.id,
    required this.zoneId,
    required this.storeId,
    required this.label,
    required this.seats,
    required this.sortOrder,
    required this.isActive,
    this.posX,
    this.posY,
    this.giaGioProductId,
  });

  bool get tinhGio => giaGioProductId != null;

  factory BanTableModel.fromMap(Map<String, dynamic> m) => BanTableModel(
    id: m['id'] as String,
    zoneId: m['zone_id'] as String? ?? '',
    storeId: m['store_id'] as String? ?? '',
    // DB có 'name' (không phải 'label') — fallback cho data cũ
    label: m['name'] as String? ?? m['label'] as String? ?? '',
    // DB có 'capacity' (không phải 'seats') — fallback cho data cũ
    seats: (m['capacity'] as int?) ?? (m['seats'] as int?) ?? 4,
    sortOrder: m['sort_order'] as int? ?? 0,
    isActive: m['is_active'] as bool? ?? true,
    posX: (m['pos_x'] as num?)?.toDouble(),
    posY: (m['pos_y'] as num?)?.toDouble(),
    giaGioProductId: m['gia_gio_product_id'] as String?,
  );
}

class BanSessionModel {
  final String id;
  final String tableId;
  final String storeId;
  final String status; // 'open' | 'closed'
  final int openedAt;
  final int? closedAt;
  final double totalAmount;
  final int guestCount;
  final String? waiterId;
  /// Bàn tính giờ: mốc bắt đầu đoạn đang tính (ms), máy chủ đặt. null = phiên không tính giờ.
  final int? gioBatDau;
  /// Gói giờ của đoạn đang tính (đợt 7, máy chủ đặt): số phút và giá chép lúc chọn. null = không gói;
  /// giá 0 = phần gói còn lại sau chuyển bàn.
  final int? goiPhut;
  final double? goiGia;

  const BanSessionModel({
    required this.id,
    required this.tableId,
    required this.storeId,
    required this.status,
    required this.openedAt,
    this.closedAt,
    required this.totalAmount,
    required this.guestCount,
    this.waiterId,
    this.gioBatDau,
    this.goiPhut,
    this.goiGia,
  });

  factory BanSessionModel.fromMap(Map<String, dynamic> m) => BanSessionModel(
    id: m['id'] as String,
    tableId: m['table_id'] as String? ?? '',
    storeId: m['store_id'] as String? ?? '',
    status: m['status'] as String? ?? 'open',
    openedAt: _toMs(m['opened_at']),
    closedAt: m['closed_at'] != null ? _toMs(m['closed_at']) : null,
    totalAmount: (m['total_amount'] as num?)?.toDouble() ?? 0,
    guestCount: m['guest_count'] as int? ?? 1,
    waiterId: m['waiter_id'] as String?,
    gioBatDau: m['gio_bat_dau'] != null ? _toMs(m['gio_bat_dau']) : null,
    goiPhut: (m['goi_phut'] as num?)?.toInt(),
    goiGia: (m['goi_gia'] as num?)?.toDouble(),
  );
}

/// Một lô món đang lưu nền lên máy chủ.
class PendingItemAdd {
  final String sessionId;
  final List<Map<String, dynamic>> rows;
  final String? storeId;
  String? error;
  Future<void> done = Future.value();
  PendingItemAdd({required this.sessionId, required this.rows, this.storeId});

  double get quantity =>
      rows.fold(0.0, (s, r) => s + (r['quantity'] as num).toDouble());
  double get subtotal =>
      rows.fold(0.0, (s, r) => s + (r['subtotal'] as num).toDouble());
}

class PendingAddsFailed implements Exception {
  final String cause;
  PendingAddsFailed(this.cause);
  @override
  String toString() => 'Món chưa lưu được lên máy chủ: $cause';
}

/// Ghép các dòng vừa lưu nền xong vào danh sách món hiện có của phiên (chống trùng theo `id`),
/// giúp bấm Gửi bếp ngay sau khi Thêm món không phải chờ thêm 1 chuyến đọc `fetchActiveSessionItems`.
List<BanSessionItemModel> mergeSavedPendingItems(
  List<BanSessionItemModel> current,
  List<PendingItemAdd> savedBatches,
) {
  if (savedBatches.isEmpty) return current;
  final existingIds = {for (final item in current) item.id};
  final merged = List<BanSessionItemModel>.from(current);
  for (final batch in savedBatches) {
    for (final row in batch.rows) {
      final id = row['id'] as String?;
      if (id == null || existingIds.contains(id)) continue;
      existingIds.add(id);
      merged.add(BanSessionItemModel.fromMap(row));
    }
  }
  return merged;
}

/// Gộp các dòng cùng món / giá / ghi chú / tuỳ chọn trong CÙNG một lần bấm Thêm.
/// Món có topping ghi số tổng cả dòng thì không gộp (giống addSessionItems).
List<Map<String, dynamic>> mergeSameLines(List<Map<String, dynamic>> items) {
  final out = <Map<String, dynamic>>[];
  String key(Map<String, dynamic> i) => [
        i['productId'],
        (i['price'] as num).toDouble().toStringAsFixed(2),
        (i['note'] as String?)?.trim() ?? '',
        (i['modifiersJson'] as String?)?.trim() ?? '',
      ].join('|');
  final byKey = <String, Map<String, dynamic>>{};
  for (final i in items) {
    final k = key(i);
    final hit = byKey[k];
    if (hit != null && !hasLineTotalToppings(i['modifiersJson'] as String?)) {
      hit['quantity'] = (hit['quantity'] as num) + (i['quantity'] as num);
    } else {
      final copy = Map<String, dynamic>.from(i);
      out.add(copy);
      if (!hasLineTotalToppings(i['modifiersJson'] as String?)) byKey[k] = copy;
    }
  }
  return out;
}

/// Gom món theo phiên, giữ thứ tự thêm món.
Map<String, List<BanSessionItemModel>> groupItemsBySession(Iterable<BanSessionItemModel> items) {
  final out = <String, List<BanSessionItemModel>>{};
  for (final i in items) {
    (out[i.sessionId] ??= []).add(i);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.addedAt.compareTo(b.addedAt));
  }
  return out;
}

class BanSessionItemModel {
  final String id;
  final String sessionId;
  final String productId;
  final String productName;
  final double price;
  final double quantity;
  final String? note;
  final String? modifiersJson;
  final int addedAt;
  final String kitchenStatus; // 'pending' | 'dang_lam' | 'xong'
  final String? addedBy;
  /// Khác null = dòng tiền giờ do máy chủ ghi (giờ vào / giờ ra, ms); app không sửa, không gửi bếp.
  final int? gioTu;
  final int? gioDen;

  const BanSessionItemModel({
    required this.id,
    required this.sessionId,
    required this.productId,
    required this.productName,
    required this.price,
    required this.quantity,
    this.note,
    this.modifiersJson,
    required this.addedAt,
    this.kitchenStatus = 'pending',
    this.addedBy,
    this.gioTu,
    this.gioDen,
  });

  bool get laTienGio => gioTu != null;

  BanSessionItemModel copyWith({
    String? id,
    String? sessionId,
    String? productId,
    String? productName,
    double? price,
    double? quantity,
    String? note,
    String? modifiersJson,
    int? addedAt,
    String? kitchenStatus,
    bool clearNote = false,
    String? addedBy,
  }) => BanSessionItemModel(
    id: id ?? this.id,
    sessionId: sessionId ?? this.sessionId,
    productId: productId ?? this.productId,
    productName: productName ?? this.productName,
    price: price ?? this.price,
    quantity: quantity ?? this.quantity,
    note: clearNote ? null : (note ?? this.note),
    modifiersJson: modifiersJson ?? this.modifiersJson,
    addedAt: addedAt ?? this.addedAt,
    kitchenStatus: kitchenStatus ?? this.kitchenStatus,
    addedBy: addedBy ?? this.addedBy,
    gioTu: gioTu,
    gioDen: gioDen,
  );

  double get subtotal => price * quantity;

  factory BanSessionItemModel.fromMap(Map<String, dynamic> m) =>
      BanSessionItemModel(
        id: m['id'] as String,
        sessionId: m['session_id'] as String? ?? '',
        productId: m['product_id'] as String? ?? '',
        productName: m['product_name'] as String? ?? '',
        // DB có 'unit_price', fallback sang 'price' cho data cũ
        price:
            (m['unit_price'] as num?)?.toDouble() ??
            (m['price'] as num?)?.toDouble() ??
            0,
        quantity: (m['quantity'] as num?)?.toDouble() ?? 1,
        note: m['note'] as String?,
        modifiersJson: m['modifiers_json'] as String?,
        addedAt: _toMs(m['added_at']),
        kitchenStatus:
            (m['kitchen_status'] == 'pending' || m['kitchen_status'] == null)
            ? 'chua_gui'
            : m['kitchen_status'] as String,
        addedBy: m['added_by'] as String?,
        gioTu: m['gio_tu'] != null ? _toMs(m['gio_tu']) : null,
        gioDen: m['gio_den'] != null ? _toMs(m['gio_den']) : null,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// BAN REPOSITORY — 100% Supabase
// ─────────────────────────────────────────────────────────────────────────────
class BanRepository {
  static SupabaseClient get _sb => Supabase.instance.client;
  static final Map<String, Future<Map<String, dynamic>>> _settlementFlights =
      {};
  static final Map<String, String> _settlementFlightKeys = {};

  Future<String?> _storeId() async {
    final info = await StoreAuthService.getStoreInfo();
    return info['store_id'] as String?;
  }

  bool _areModifiersEqual(String? json1, String? json2) {
    final clean1 = json1 == null || json1.trim().isEmpty;
    final clean2 = json2 == null || json2.trim().isEmpty;
    if (clean1 && clean2) return true;
    if (clean1 || clean2) return false;

    try {
      final List<dynamic> list1 = jsonDecode(json1);
      final List<dynamic> list2 = jsonDecode(json2);

      if (list1.length != list2.length) return false;

      String canonicalString(dynamic item) {
        if (item is! Map) return '';
        final id = item['id'] ?? '';
        final type = item['type'] ?? 'modifier';
        final qty = item['qty'] ?? 1;
        return '$type:$id:$qty';
      }

      final keys1 = list1.map(canonicalString).toList()..sort();
      final keys2 = list2.map(canonicalString).toList()..sort();

      for (int i = 0; i < keys1.length; i++) {
        if (keys1[i] != keys2[i]) return false;
      }
      return true;
    } catch (_) {
      return json1.trim() == json2.trim();
    }
  }

  // Module active state quản lý bởi ModuleRepository (app_settings)
  // Không cần watchModuleActive() ở đây nữa

  Stream<T> _robustStream<T>(
    String table,
    String columnFilter,
    String valueFilter,
    T Function(List<Map<String, dynamic>>) mapper,
  ) {
    StreamController<T>? controller;
    StreamSubscription? subscription;

    void startListen() {
      try {
        final stream = _sb
            .from(table)
            .stream(primaryKey: ['id'])
            .eq(columnFilter, valueFilter);
        subscription = stream.listen(
          (rows) {
            // Loại bỏ trùng lặp id ở client nếu Supabase stream phát duplicate rows
            final uniqueRows = <String, Map<String, dynamic>>{};
            for (final r in rows) {
              final id = r['id'] as String?;
              if (id != null) {
                uniqueRows[id] = r;
              }
            }
            final cleanRows = uniqueRows.values.toList();

            print(
              '[RobustStream DEBUG] table=$table rows_count=${cleanRows.length} (original=${rows.length})',
            );
            for (int i = 0; i < cleanRows.length; i++) {
              print(
                '  [$i] id=${cleanRows[i]['id']} product_name=${cleanRows[i]['product_name'] ?? cleanRows[i]['name']} qty=${cleanRows[i]['quantity'] ?? cleanRows[i]['qty']}',
              );
            }
            if (controller != null && !controller.isClosed) {
              controller.add(mapper(cleanRows));
            }
          },
          onError: (e) async {
            print(
              '[RobustStream] Realtime err on $table: $e. Falling back to poll.',
            );
            if (controller == null || controller.isClosed) return;

            // Fallback immediately
            try {
              final rows = await _sb
                  .from(table)
                  .select()
                  .eq(columnFilter, valueFilter);
              final uniqueRows = <String, Map<String, dynamic>>{};
              for (final r in rows) {
                final id = r['id'] as String?;
                if (id != null) {
                  uniqueRows[id] = r;
                }
              }
              final cleanRows = uniqueRows.values.toList();
              if (controller != null && !controller.isClosed) {
                controller.add(mapper(cleanRows));
              }
            } catch (_) {}

            // Reconnect after 10 seconds if not disposed
            await Future.delayed(const Duration(seconds: 10));
            if (controller != null && !controller.isClosed) {
              subscription?.cancel();
              startListen();
            }
          },
          cancelOnError: false,
        );
      } catch (e) {
        print('[RobustStream] Connection err: $e');
      }
    }

    controller = StreamController<T>.broadcast(
      onListen: () {
        startListen();
      },
      onCancel: () {
        subscription?.cancel();
        subscription = null;
        controller?.close();
      },
    );

    return controller.stream;
  }

  // ── Zones ─────────────────────────────────────────────────────────────────
  /// Khu vực, bàn ít khi đổi (Bò Đen 12/11: 1.357 lượt tải / 4 giờ tối, mỗi 12–15 giây).
  /// Tải một lần, máy chủ báo bảng đổi mới tải lại; mất kết nối thì tự hỏi lại mỗi 10 giây.
  /// Lỗi mạng giữ danh sách cũ, không còn xoá trắng sơ đồ.
  Stream<List<BanZoneModel>> watchZones() async* {
    final storeId = await _storeId();
    if (storeId == null) {
      yield [];
      return;
    }
    yield* watchByRefetch(table: 'ban_zones', storeId: storeId, fetch: getZones);
  }

  Future<List<BanZoneModel>> getZones() async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    // Lọc bỏ zone hệ thống của POS mang đi (UUID cố định)
    const kSysPosZoneId = '00000000-0000-0000-0001-000000000001';
    final rows = await _sb
        .from('ban_zones')
        .select()
        .eq('store_id', storeId)
        .eq('is_active', true)
        .neq('id', kSysPosZoneId)
        .order('sort_order', ascending: true);
    return rows.map(BanZoneModel.fromMap).toList();
  }

  Future<void> upsertZone(BanZoneModel zone) async =>
      _sb.from('ban_zones').upsert(zone.toMap());

  Future<void> updateZoneName(String id, String name) async =>
      _sb.from('ban_zones').update({'name': name}).eq('id', id);

  Future<void> deactivateZone(String id) async =>
      _sb.from('ban_zones').update({'is_active': false}).eq('id', id);

  Future<void> reorderZones(List<String> ids) async {
    await Future.wait([
      for (int i = 0; i < ids.length; i++)
        _sb.from('ban_zones').update({'sort_order': i}).eq('id', ids[i]),
    ]);
  }

  // ── Tables ─────────────────────────────────────────────────────────────────
  Stream<List<BanTableModel>> watchTablesForZone(String zoneId) => watchAllTables()
      .map((all) => all.where((t) => t.zoneId == zoneId).toList());

  Stream<List<BanTableModel>> watchAllTables() async* {
    final storeId = await _storeId();
    if (storeId == null) {
      yield [];
      return;
    }
    yield* watchByRefetch(
      table: 'ban_dining_tables',
      storeId: storeId,
      fetch: () async {
        final rows = await _sb
            .from('ban_dining_tables')
            .select()
            .eq('store_id', storeId)
            .eq('is_active', true);
        return rows.map(BanTableModel.fromMap).toList()
          ..sort((a, b) => compareNatural(a.label, b.label));
      },
    );
  }

  Future<void> upsertTable(BanTableModel table) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _sb.from('ban_dining_tables').upsert({
      'id': table.id,
      'zone_id': table.zoneId,
      'store_id': table.storeId,
      'name': table.label, // DB có 'name', không phải 'label'
      'capacity': table.seats, // DB có 'capacity', không phải 'seats'
      'sort_order': table.sortOrder,
      'is_active': table.isActive,
      'pos_x': table.posX ?? 100.0, // NOT NULL trong DB — dùng default 100
      'pos_y': table.posY ?? 100.0, // NOT NULL trong DB — dùng default 100
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> deactivateTable(String id) async =>
      _sb.from('ban_dining_tables').update({'is_active': false}).eq('id', id);

  Future<void> updateTablePosition(String id, double x, double y) async => _sb
      .from('ban_dining_tables')
      .update({'pos_x': x, 'pos_y': y})
      .eq('id', id);

  // ── Sessions ───────────────────────────────────────────────────────────────
  /// Bò Đen 11/11 (5G chập chờn): lỗi mạng từng trả {} làm cả sơ đồ bàn nháy "trống",
  /// request treo không hạn chót, và vòng cũ bị hủy (invalidate) vẫn hỏi thêm một lượt.
  Stream<Map<String, BanSessionModel>> watchActiveSessions() {
    var active = true;
    final out = StreamController<Map<String, BanSessionModel>>();
    out.onCancel = () => active = false;
    out.onListen = () => _pollActiveSessions(out, () => active);
    return out.stream;
  }

  Future<void> _pollActiveSessions(
    StreamController<Map<String, BanSessionModel>> out,
    bool Function() active,
  ) async {
    Map<String, BanSessionModel>? lastGood;
    while (active()) {
      final storeId = await _storeId();
      if (!active()) break;
      if (storeId == null) {
        out.add({});
      } else {
        try {
          final rows = await _sb
              .from('ban_sessions')
              .select()
              .eq('store_id', storeId)
              .eq('status', 'open')
              .timeout(_sessionItemsTimeout);
          if (!active()) break;
          final sessions = rows.map(BanSessionModel.fromMap).toList();
          lastGood = {for (final s in sessions) s.tableId: s};
          out.add(lastGood);
        } catch (e) {
          if (!active()) break;
          debugPrint('[BanRepository] watchActiveSessions fetch error: $e');
          // Giữ trạng thái bàn tốt gần nhất; chỉ trả rỗng khi chưa từng tải được.
          out.add(lastGood ?? {});
        }
      }
      // Poll every 8 seconds
      await Future.delayed(const Duration(seconds: 8));
    }
    await out.close();
  }

  /// Mã nhân viên (waiter_id) theo "quán|người dùng": tra 1 lần mỗi phiên app.
  /// Bò Đen 12/11: tra theo user_id nhưng lưu staff_members bằng store_members.id nên lần nào
  /// cũng hụt → mỗi lần mở bàn thêm 3 chuyến (staff_members, store_members, upsert) ra Singapore.
  static final Map<String, String> _waiterIdCache = {};

  Future<BanSessionModel> openSession(
    String tableId, {
    int guestCount = 1,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    // ‼️ FIX Bug #33: idempotency guard — kiểm tra session đang mở trước khi tạo mới
    // Tránh double-tap hoặc network retry tạo 2 session cùng 1 bàn
    final existing = await _sb
        .from('ban_sessions')
        .select(
          'id, table_id, store_id, status, opened_at, closed_at, total_amount, guest_count, waiter_id, gio_bat_dau',
        )
        .eq('store_id', storeId)
        .eq('table_id', tableId)
        .eq('status', 'open')
        .maybeSingle();
    if (existing != null) return BanSessionModel.fromMap(existing);

    // Tìm store_members.id và đồng bộ sang staff_members để làm khoá ngoại cho ban_sessions.waiter_id
    String? waiterRecordId;
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentStaffId =
          prefs.getString('auth_staff_id') ?? prefs.getString('auth_user_id');
      final cacheKey = '$storeId|$currentStaffId';
      waiterRecordId = _waiterIdCache[cacheKey];
      if (currentStaffId != null && waiterRecordId == null) {
        final staffRow = await _sb
            .from('staff_members')
            .select('id')
            .eq('id', currentStaffId)
            .maybeSingle();

        if (staffRow != null) {
          waiterRecordId = staffRow['id'] as String?;
        } else {
          final memberRow = await _sb
              .from('store_members')
              .select('id, role, user_accounts(display_name, phone)')
              .eq('store_id', storeId)
              .eq('user_id', currentStaffId)
              .maybeSingle();

          if (memberRow != null) {
            waiterRecordId = memberRow['id'] as String?;
            final userAcc = memberRow['user_accounts'] as Map<String, dynamic>?;
            final displayName = userAcc?['display_name'] as String? ?? 'Waiter';
            final phone = userAcc?['phone'] as String?;
            final role = memberRow['role'] as String? ?? 'waiter';

            if (waiterRecordId != null) {
              await _sb.from('staff_members').upsert({
                'id': waiterRecordId,
                'store_id': storeId,
                'name': displayName,
                'role': role,
                'phone': phone,
                'is_active': true,
                'updated_at': DateTime.now().millisecondsSinceEpoch,
              });
            }
          }
        }
      }
      if (waiterRecordId != null) _waiterIdCache[cacheKey] = waiterRecordId;
    } catch (e) {
      debugPrint('[BanRepository] Sync waiter record failed: $e');
    }

    final id = const Uuid().v4(); // UUID hợp lệ cho ban_sessions.id
    final now = DateTime.now().toUtc().toIso8601String();
    await _sb.from('ban_sessions').insert({
      'id': id,
      'table_id': tableId,
      'store_id': storeId,
      'status': 'open',
      'opened_at': now,
      'total_amount': 0,
      'guest_count': guestCount,
      if (waiterRecordId != null) 'waiter_id': waiterRecordId,
    });
    return BanSessionModel(
      id: id,
      tableId: tableId,
      storeId: storeId,
      status: 'open',
      openedAt: DateTime.now().millisecondsSinceEpoch,
      totalAmount: 0,
      guestCount: guestCount,
      waiterId: waiterRecordId,
    );
  }

  // Không có hàm "đóng phiên" ở client: phiên bàn chỉ kết thúc qua thanh toán
  // (settle_ban_session_v5), huỷ bàn có duyệt (runCancelSteps) hoặc gộp bàn.

  // ── Session Items ──────────────────────────────────────────────────────────
  /// Mỗi lần hỏi máy chủ phải có hạn chót: một request treo (mạng chập chờn) từng
  /// làm danh sách món của bàn đứng yên vô thời hạn.
  static const Duration _sessionItemsTimeout = Duration(seconds: 10);

  Future<List<BanSessionItemModel>> _querySessionItems(String sessionId) async {
    final rows = await _sb
        .from('ban_session_items')
        .select()
        .eq('session_id', sessionId)
        .timeout(_sessionItemsTimeout);
    return rows.map(BanSessionItemModel.fromMap).toList()
      ..sort((a, b) => a.addedAt.compareTo(b.addedAt));
  }

  /// Tải mới danh sách món còn hiệu lực (bỏ món đã hủy) trực tiếp từ máy chủ.
  /// Trả null khi không tải được để nơi gọi tự quyết (không bao giờ trả danh sách rỗng giả).
  Future<List<BanSessionItemModel>?> fetchActiveSessionItems(
    String sessionId,
  ) async {
    try {
      final items = await _querySessionItems(sessionId);
      return items.where((i) => i.kitchenStatus != 'huy').toList();
    } catch (e) {
      AppLogger.warning(
        'ban_items',
        'Không tải mới được món của phiên $sessionId: $e',
      );
      return null;
    }
  }

  /// Bò Đen 11/11: mỗi lần làm mới (invalidate) vòng cũ vẫn chạy thêm một lượt hỏi
  /// sau khi bị hủy (async* chỉ dừng ở yield) → 3 lượt hỏi trùng cùng lúc trên 5G yếu.
  /// Dùng cờ `active` để vòng cũ dừng ngay sau mỗi lần chờ.
  /// Món của MỌI bàn đang mở, gom theo phiên — 1 yêu cầu cho cả sơ đồ bàn.
  /// Bò Đen 12/11: mỗi thẻ bàn có khách tự hỏi món riêng mỗi 5 giây (≈ 2 yêu cầu/giây mỗi máy
  /// khi 10 bàn có khách). Giờ tải khi máy chủ báo món đổi (gộp 400 ms), mất kết nối thì 10 giây.
  Stream<Map<String, List<BanSessionItemModel>>> watchOpenSessionItems() async* {
    final storeId = await _storeId();
    if (storeId == null) {
      yield const {};
      return;
    }
    yield* watchByRefetch(
      table: 'ban_session_items',
      storeId: storeId,
      fetch: () async {
        final rows = await _sb
            .from('ban_session_items')
            .select('*, ban_sessions!inner(status)')
            .eq('store_id', storeId)
            .eq('ban_sessions.status', 'open');
        return groupItemsBySession(rows.map(BanSessionItemModel.fromMap));
      },
    );
  }

  Stream<List<BanSessionItemModel>> watchSessionItems(String sessionId) {
    var active = true;
    final out = StreamController<List<BanSessionItemModel>>();
    out.onCancel = () => active = false;
    out.onListen = () => _pollSessionItems(sessionId, out, () => active);
    return out.stream;
  }

  Future<void> _pollSessionItems(
    String sessionId,
    StreamController<List<BanSessionItemModel>> out,
    bool Function() active,
  ) async {
    List<BanSessionItemModel>? lastGood;
    var failures = 0;
    while (active()) {
      // App chạy nền (tắt màn hình, về trang chủ): không hỏi máy chủ, quay lại là tải ngay.
      final life = WidgetsBinding.instance.lifecycleState;
      if (life != null && life != AppLifecycleState.resumed) {
        await Future.delayed(const Duration(seconds: 2));
        continue;
      }
      try {
        final items = await _querySessionItems(sessionId);
        if (!active()) break;
        if (failures > 0) {
          AppLogger.info(
            'ban_items',
            'Danh sách món phiên $sessionId hoạt động lại sau $failures lần lỗi',
          );
        }
        failures = 0;
        lastGood = items;
        out.add(items);
      } catch (e) {
        if (!active()) break;
        failures++;
        // Ghi lên cloud ở lần lỗi đầu và mỗi 12 lần sau đó (tránh spam log).
        if (failures == 1 || failures % 12 == 0) {
          AppLogger.warning(
            'ban_items',
            'Danh sách món phiên $sessionId lỗi lần $failures: $e',
          );
        }
        // Giữ danh sách tốt gần nhất thay vì xóa trắng màn hình.
        if (lastGood != null) {
          out.add(lastGood);
        } else if (failures == 1) {
          out.add([]);
        }
      }
      await Future.delayed(Duration(seconds: failures > 0 ? 2 : 5));
    }
    await out.close();
  }

  Future<void> addSessionItem({
    required String sessionId,
    required String productId,
    required String productName,
    required double price,
    required double quantity,
    String? note,
    String? modifiersJson,
  }) async {
    await addSessionItems(
      sessionId: sessionId,
      items: [
        {
          'productId': productId,
          'productName': productName,
          'price': price,
          'quantity': quantity,
          'note': note,
          'modifiersJson': modifiersJson,
        },
      ],
    );
  }

  // ── Thêm món chạy nền (Bò Đen 12/11) ─────────────────────────────────────
  /// Lô món đang lưu lên máy chủ, theo phiên bàn. Màn bàn hiện ngay các lô này,
  /// Gửi bếp / Thanh toán chờ lưu xong. Lô lỗi giữ lại kèm lỗi để bấm Thử lại.
  static final ValueNotifier<Map<String, List<PendingItemAdd>>> pendingAdds =
      ValueNotifier(const {});

  static List<PendingItemAdd> pendingFor(String sessionId) =>
      pendingAdds.value[sessionId] ?? const [];

  static void _setPending(String sessionId, List<PendingItemAdd> list) {
    final next = Map<String, List<PendingItemAdd>>.from(pendingAdds.value);
    if (list.isEmpty) {
      next.remove(sessionId);
    } else {
      next[sessionId] = List.unmodifiable(list);
    }
    pendingAdds.value = next;
  }

  /// Thêm món không bắt người dùng chờ mạng: trả về ngay, lưu phía sau (1 yêu cầu),
  /// tự thử lại 3 lần. Mỗi dòng có mã tạo sẵn ở máy nên gửi lại không bao giờ nhân đôi
  /// (không gộp vào dòng cũ trên máy chủ: phép cộng số lượng gửi lại sẽ cộng hai lần).
  void addSessionItemsInBackground({
    required String sessionId,
    required List<Map<String, dynamic>> items,
    String? addedBy,
    String? storeId,
  }) {
    final batch = PendingItemAdd(
      sessionId: sessionId,
      storeId: storeId,
      rows: [
        for (final it in mergeSameLines(items))
          {
            'id': const Uuid().v4(),
            'session_id': sessionId,
            'product_id': it['productId'],
            'product_name': it['productName'],
            'unit_price': it['price'],
            'quantity': it['quantity'],
            'subtotal':
                (it['price'] as num).toDouble() * (it['quantity'] as num).toDouble(),
            'note': _blankToNull(it['note'] as String?),
            'modifiers_json': _blankToNull(it['modifiersJson'] as String?),
            'kitchen_status': 'chua_gui',
            'added_at': DateTime.now().toUtc().toIso8601String(),
            if (addedBy != null && addedBy.isNotEmpty) 'added_by': addedBy,
          },
      ],
    );
    _setPending(sessionId, [...pendingFor(sessionId), batch]);
    _runPending(batch);
  }

  /// Bấm "Thử lại" các lô đang lỗi của phiên.
  void retryPendingAdds(String sessionId) {
    for (final b in pendingFor(sessionId)) {
      if (b.error != null) _runPending(b);
    }
  }

  /// Chờ mọi lô của phiên lưu xong; còn lô lỗi thì ném lỗi (không được gửi bếp / thanh toán thiếu món).
  Future<void> waitPendingAdds(String sessionId) async {
    for (final b in pendingFor(sessionId)) {
      await b.done;
    }
    final failed = pendingFor(sessionId).where((b) => b.error != null);
    if (failed.isNotEmpty) throw PendingAddsFailed(failed.first.error!);
  }

  void _runPending(PendingItemAdd b) {
    b.error = null;
    _setPending(b.sessionId, [...pendingFor(b.sessionId)]);
    b.done = () async {
      final storeId = (b.storeId != null && b.storeId!.isNotEmpty)
          ? b.storeId
          : await _storeId();
      Object? lastErr;
      for (var attempt = 0; attempt < 3; attempt++) {
        if (attempt > 0) {
          await Future.delayed(
            Duration(milliseconds: attempt == 1 ? 600 : 1500),
          );
        }
        try {
          if (storeId == null) throw Exception('Chưa chọn quán');
          await _sb
              .from('ban_session_items')
              .upsert(
                [for (final r in b.rows) {...r, 'store_id': storeId}],
                onConflict: 'id',
                ignoreDuplicates: true,
              )
              .timeout(const Duration(seconds: 8));
          _setPending(b.sessionId, pendingFor(b.sessionId).where((x) => x != b).toList());
          return;
        } catch (e) {
          lastErr = e;
        }
      }
      b.error = '$lastErr';
      AppLogger.warning('ban_items', 'Lưu món nền thất bại (phiên ${b.sessionId}): $lastErr');
      _setPending(b.sessionId, [...pendingFor(b.sessionId)]);
    }();
  }

  static String? _blankToNull(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();

  // Khóa chống Race Condition cho mỗi session_id khi thêm món
  static final Set<String> _activeSessionWrites = {};

  Future<void> addSessionItems({
    required String sessionId,
    required List<Map<String, dynamic>> items,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) throw Exception('Chưa chọn quán');

    // Chờ nếu có tác vụ ghi khác đang diễn ra cho session này
    while (_activeSessionWrites.contains(sessionId)) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    _activeSessionWrites.add(sessionId);

    try {
      // Máy chủ không có RPC add_session_items (gọi thử chỉ tốn thêm 1 lượt mạng rồi 404).
      final now = DateTime.now().toUtc().toIso8601String();

      // Lấy tất cả items của session để thực hiện gộp trùng ở client
      final List<dynamic> allRows = await _sb
          .from('ban_session_items')
          .select()
          .eq('session_id', sessionId);

      // Lọc ra các món nháp chưa gửi bếp (bao gồm chua_gui, pending, null)
      final List<Map<String, dynamic>> existingRows = allRows
          .map((r) => r as Map<String, dynamic>)
          .where((r) {
            final status = r['kitchen_status'];
            return status == null ||
                status == 'chua_gui' ||
                status == 'pending';
          })
          .toList();

      final List<Map<String, dynamic>> insertRows = [];
      final List<Future<void>> updateFutures = [];

      for (final item in items) {
        final productId = item['productId'] as String;
        final productName = item['productName'] as String;
        final price = (item['price'] as num).toDouble();
        final quantity = (item['quantity'] as num).toDouble();
        final note = item['note'] as String?;
        final modifiersJson = item['modifiersJson'] as String?;

        // Kiểm tra xem sản phẩm có cùng thuộc tính (note, modifiers) đã tồn tại chưa gửi bếp hay chưa
        Map<String, dynamic>? match;
        for (final ext in existingRows) {
          final sameProduct = ext['product_id'] == productId;

          final extNote = ext['note'] as String?;
          final sameNote = (note == null || note.trim().isEmpty)
              ? (extNote == null || extNote.trim().isEmpty)
              : (extNote != null && extNote.trim() == note.trim());

          final extMods = ext['modifiers_json'] as String?;
          final sameMods = _areModifiersEqual(extMods, modifiersJson);

          final extPrice =
              (ext['unit_price'] as num?)?.toDouble() ??
              (ext['price'] as num?)?.toDouble() ??
              0.0;
          final samePrice = (extPrice - price).abs() < 0.01;

          // Món có topping ghi số tổng cả dòng: gộp thì số ly tăng mà số topping giữ nguyên → dòng mới.
          if (sameProduct && samePrice && sameNote && sameMods &&
              !hasLineTotalToppings(modifiersJson)) {
            match = ext as Map<String, dynamic>;
            break;
          }
        }

        if (match != null) {
          // Gộp số lượng
          final currentQty = (match['quantity'] as num).toDouble();
          final newQty = currentQty + quantity;
          final newSubtotal = price * newQty;
          final itemId = match['id'] as String;

          updateFutures.add(
            _sb
                .from('ban_session_items')
                .update({'quantity': newQty, 'subtotal': newSubtotal})
                .eq('id', itemId),
          );
        } else {
          // Tạo dòng mới
          final id = const Uuid().v4();
          insertRows.add({
            'id': id,
            'store_id': storeId,
            'session_id': sessionId,
            'product_id': productId,
            'product_name': productName,
            'unit_price': price,
            'quantity': quantity,
            'subtotal': price * quantity,
            'note': (note == null || note.trim().isEmpty) ? null : note.trim(),
            'modifiers_json':
                (modifiersJson == null || modifiersJson.trim().isEmpty)
                ? null
                : modifiersJson.trim(),
            'added_at': now,
            'kitchen_status': 'chua_gui',
          });
        }
      }

      // 3. Thực thi Batch Insert các món mới
      if (insertRows.isNotEmpty) {
        await _sb.from('ban_session_items').insert(insertRows);
      }

      // 4. Thực thi Parallel Updates các món được gộp
      if (updateFutures.isNotEmpty) {
        await Future.wait(updateFutures);
      }
    } finally {
      _activeSessionWrites.remove(sessionId);
    }
  }

  Future<void> removeSessionItem(String itemId) async =>
      _sb.from('ban_session_items').delete().eq('id', itemId);

  Future<void> updateSessionTotal(String sessionId, double total) async => _sb
      .from('ban_sessions')
      .update({'total_amount': total})
      .eq('id', sessionId);

  // ── Bàn tính giờ (migration 20261123_ban_tinh_gio_v1.sql) ───────────────────────
  /// Gọi hàm máy chủ trả `{success, data | error_code, message}`; lỗi văng ra thành `success: false`.
  Future<Map<String, dynamic>> _tinhGioRpc(String fn, Map<String, dynamic> params) async {
    final storeId = await _storeId();
    if (storeId == null) {
      return {'success': false, 'error_code': 'NO_STORE', 'message': 'Chưa chọn quán'};
    }
    try {
      final res = await _sb
          .rpc(fn, params: {...params, 'p_store_id': storeId})
          .timeout(const Duration(seconds: 15));
      if (res is Map) return Map<String, dynamic>.from(res);
      return {'success': false, 'error_code': 'RPC_ERROR', 'message': 'Máy chủ trả kết quả lạ'};
    } catch (e) {
      AppLogger.warning('tinh_gio', '$fn lỗi: $e');
      return {'success': false, 'error_code': 'RPC_ERROR', 'message': '$e'};
    }
  }

  /// Chốt giờ: máy chủ ghi (hoặc ghi đè) đúng một dòng tiền giờ cho đoạn đang chạy của phiên.
  /// Phiên không tính giờ: `data.tinh_gio = false`, không ghi gì.
  Future<Map<String, dynamic>> chotGio(String sessionId) =>
      _tinhGioRpc('ban_chot_gio_v1', {'p_session_id': sessionId});

  /// Chuyển bàn (bàn đích trống) hoặc gộp bàn (bàn đích đang có khách) khi phiên nguồn đang tính giờ
  /// hoặc bàn đích là bàn tính giờ. Giờ ở bàn cũ được chốt theo giá bàn cũ trước khi dời.
  Future<Map<String, dynamic>> chuyenBanTinhGio(String sessionId, String tableDichId) async {
    final r = await _tinhGioRpc('ban_chuyen_ban_tinh_gio_v1', {
      'p_session_id': sessionId,
      'p_table_dich': tableDichId,
    });
    if (r['success'] == true) {
      AppLogger.logUserAction(
        tag: 'order',
        action: 'Chuyển / gộp bàn tính giờ [Session $sessionId sang bàn $tableDichId]',
        details: {'session_id': sessionId, 'new_table_id': tableDichId, 'kieu': (r['data'] as Map?)?['kieu']},
      );
    }
    return r;
  }

  /// Gắn (hoặc gỡ, [productId] = null) món giá giờ cho các bàn. Máy chủ chỉ cho Chủ quán / Quản lý,
  /// và từ chối bàn đang có khách tính giờ → trả về câu lỗi để hiện cho người dùng, null = xong.
  Future<String?> datGiaGio(List<String> tableIds, String? productId) async {
    if (tableIds.isEmpty) return null;
    try {
      final rows = await _sb
          .from('ban_dining_tables')
          .update({'gia_gio_product_id': productId})
          .inFilter('id', tableIds)
          .select('id');
      if (rows.length != tableIds.length) return 'Không có quyền đổi giá giờ của bàn';
      return null;
    } catch (e) {
      final s = '$e';
      if (s.contains('TINH_GIO_CHI_QUAN_LY')) return 'Chỉ Chủ quán / Quản lý đặt được giá giờ';
      if (s.contains('TINH_GIO_BAN_DANG_CHAY')) return 'Bàn đang có khách tính giờ, tính tiền xong mới đổi giá giờ được';
      if (s.contains('TINH_GIO_MON_SAI')) return 'Món giá giờ không hợp lệ';
      return 'Chưa lưu được giá giờ: $s';
    }
  }

  /// Khung giá + làm tròn cho một hoặc nhiều bàn (`ban_gia_gio_luu_v1`, đợt 1 lộ trình tính giờ). [khung] theo
  /// thứ tự ưu tiên, mỗi phần tử {"thu":[1..7],"tu":"17:00","den":"23:00","gia":70000}. Trả null khi đã lưu.
  Future<String?> luuGiaGioCaiDat(
    List<String> tableIds, {
    required int block,
    required int toiThieu,
    required int anHan,
    required List<Map<String, dynamic>> khung,
  }) async {
    if (tableIds.isEmpty) return null;
    final storeId = await _storeId();
    if (storeId == null) return 'Chưa chọn quán';
    try {
      final r = await _sb.rpc('ban_gia_gio_luu_v1', params: {
        'p_store_id': storeId,
        'p_table_ids': tableIds,
        'p_block': block,
        'p_toi_thieu': toiThieu,
        'p_an_han': anHan,
        'p_khung': khung,
      }).timeout(const Duration(seconds: 15));
      if (r is Map && r['success'] == true) return null;
      return (r is Map ? r['message'] as String? : null) ?? 'Chưa lưu được khung giá giờ';
    } catch (e) {
      final s = '$e';
      if (s.contains('PERMISSION_DENIED')) return 'Chỉ Chủ quán / Quản lý đặt được giá giờ';
      if (s.contains('PGRST202') || s.contains('Could not find the function')) {
        return 'Máy chủ chưa có khung giá giờ. Báo chủ app cập nhật máy chủ.';
      }
      return 'Chưa lưu được khung giá giờ. Kiểm tra mạng rồi thử lại.';
    }
  }

  /// Gói giờ cho một hoặc nhiều bàn (`ban_goi_gio_luu_v1`, đợt 7). [goi]: [{"so_phut":120,"gia":100000}].
  Future<String?> luuGoiGio(List<String> tableIds, List<Map<String, dynamic>> goi) async {
    if (tableIds.isEmpty) return null;
    final storeId = await _storeId();
    if (storeId == null) return 'Chưa chọn quán';
    try {
      final r = await _sb.rpc('ban_goi_gio_luu_v1', params: {
        'p_store_id': storeId,
        'p_table_ids': tableIds,
        'p_goi': goi,
      }).timeout(const Duration(seconds: 15));
      if (r is Map && r['success'] == true) return null;
      return (r is Map ? r['message'] as String? : null) ?? 'Chưa lưu được gói giờ';
    } catch (e) {
      final s = '$e';
      if (s.contains('PERMISSION_DENIED')) return 'Chỉ Chủ quán / Quản lý đặt được gói giờ';
      if (s.contains('PGRST202') || s.contains('Could not find the function')) {
        return 'Máy chủ chưa có gói giờ. Báo chủ app cập nhật máy chủ.';
      }
      return 'Chưa lưu được gói giờ. Kiểm tra mạng rồi thử lại.';
    }
  }

  /// Chọn gói cho bàn đang chơi (`ban_chon_goi_gio_v1`); [goiId] null = bỏ gói. Trả null khi đã lưu.
  Future<String?> chonGoiGio(String sessionId, String? goiId) async {
    final storeId = await _storeId();
    if (storeId == null) return 'Chưa chọn quán';
    try {
      final r = await _sb.rpc('ban_chon_goi_gio_v1', params: {
        'p_store_id': storeId,
        'p_session_id': sessionId,
        'p_goi_id': goiId,
      }).timeout(const Duration(seconds: 15));
      if (r is Map && r['success'] == true) return null;
      return (r is Map ? r['message'] as String? : null) ?? 'Chưa chọn được gói';
    } catch (e) {
      final s = '$e';
      if (s.contains('manage permission')) return 'Đổi hoặc bỏ gói đã chọn cần Chủ quán / Quản lý';
      if (s.contains('PERMISSION_DENIED')) return 'Tài khoản không có quyền thu tiền, chưa chọn được gói';
      if (s.contains('PGRST202') || s.contains('Could not find the function')) {
        return 'Máy chủ chưa có gói giờ. Báo chủ app cập nhật máy chủ.';
      }
      return 'Chưa chọn được gói. Kiểm tra mạng rồi thử lại.';
    }
  }

  /// Thêm / xoá ngày lễ của quán (`ban_ngay_le_luu_v1`, đợt 6). [them]: ngày → tên. Trả null khi đã lưu.
  Future<String?> luuNgayLe({Map<DateTime, String> them = const {}, List<DateTime> xoa = const []}) async {
    String ngay(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final storeId = await _storeId();
    if (storeId == null) return 'Chưa chọn quán';
    try {
      final r = await _sb.rpc('ban_ngay_le_luu_v1', params: {
        'p_store_id': storeId,
        'p_them': [for (final e in them.entries) {'ngay': ngay(e.key), 'ten': e.value.trim()}],
        'p_xoa': [for (final d in xoa) ngay(d)],
      }).timeout(const Duration(seconds: 15));
      if (r is Map && r['success'] == true) return null;
      return (r is Map ? r['message'] as String? : null) ?? 'Chưa lưu được ngày lễ';
    } catch (e) {
      final s = '$e';
      if (s.contains('PERMISSION_DENIED')) return 'Chỉ Chủ quán / Quản lý sửa được ngày lễ';
      if (s.contains('NGAY_LE_QUA_NHIEU')) return 'Quán đã có quá 500 ngày lễ. Xoá bớt ngày cũ rồi thử lại.';
      if (s.contains('PGRST202') || s.contains('Could not find the function')) {
        return 'Máy chủ chưa có ngày lễ. Báo chủ app cập nhật máy chủ.';
      }
      return 'Chưa lưu được ngày lễ. Kiểm tra mạng rồi thử lại.';
    }
  }

  // ── Chuyển bàn ────────────────────────────────────────────────────────────
  /// Chuyển toàn bộ session (và tất cả items) sang bàn khác.
  /// Items không cần di chuyển vì chúng link qua session_id, không phải table_id.
  Future<void> transferSession(String sessionId, String newTableId) async {
    await _sb
        .from('ban_sessions')
        .update({'table_id': newTableId})
        .eq('id', sessionId);

    AppLogger.logUserAction(
      tag: 'order',
      action: 'Chuyển bàn [Session $sessionId sang Bàn mới]',
      details: {'session_id': sessionId, 'new_table_id': newTableId},
    );
  }

  /// Gộp bàn: Chuyển toàn bộ món từ sourceSessionId sang targetSessionId và đóng sourceSessionId.
  Future<void> mergeSession({
    required String sourceSessionId,
    required String targetTableId,
    String? targetSessionId,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return;

    if (targetSessionId == null || targetSessionId.isEmpty) {
      // Bàn đích chưa có session -> Chuyển bàn
      await transferSession(sourceSessionId, targetTableId);
      return;
    }

    AppLogger.logUserAction(
      tag: 'order',
      action:
          'Gộp bàn [Gộp Session $sourceSessionId vào Session $targetSessionId]',
      details: {
        'source_session_id': sourceSessionId,
        'target_session_id': targetSessionId,
        'target_table_id': targetTableId,
      },
    );

    // 1. Chuyển toàn bộ món từ session nguồn sang session đích
    await _sb
        .from('ban_session_items')
        .update({'session_id': targetSessionId})
        .eq('session_id', sourceSessionId);

    // 2. Đóng session nguồn
    final now = DateTime.now().toUtc().toIso8601String();
    await _sb
        .from('ban_sessions')
        .update({'status': 'closed', 'closed_at': now, 'total_amount': 0})
        .eq('id', sourceSessionId);

    // 3. Tính lại tổng tiền của session đích
    try {
      final items = await _sb
          .from('ban_session_items')
          .select('subtotal')
          .eq('session_id', targetSessionId);
      double total = 0;
      for (final r in items) {
        total += (r['subtotal'] as num? ?? 0).toDouble();
      }
      await updateSessionTotal(targetSessionId, total);
    } catch (e) {
      debugPrint('[BanRepository] mergeSession update total err: $e');
    }
  }

  /// Lấy tất cả bàn của quán — dùng để pick bàn đích khi chuyển
  Future<List<BanTableModel>> getAllTables() async {
    final storeId = await _storeId();
    if (storeId == null) return [];
    final rows = await _sb
        .from('ban_dining_tables')
        .select()
        .eq('store_id', storeId)
        .eq('is_active', true);
    return rows.map(BanTableModel.fromMap).toList();
  }

  /// Ghi lịch sử kiểm toán huỷ bàn / huỷ món vào bảng void_audit_logs
  Future<bool> logVoidEvent({
    required String voidType, // 'cancel_table' | 'void_item' | 'cancel_order'
    required String referenceId,
    required String label,
    required String requestedByUserId,
    required String requestedByName,
    required String approvedByUserId,
    required String approvedByName,
    required String reason,
    required double amount,
    List<dynamic>? details,
  }) async {
    final storeId = await _storeId();
    if (storeId == null) return false;
    try {
      await _sb.from('void_audit_logs').insert({
        'id': const Uuid().v4(),
        'store_id': storeId,
        'void_type': voidType,
        'reference_id': referenceId,
        'label': label,
        'requested_by_user_id': requestedByUserId,
        'requested_by_name': requestedByName,
        'approved_by_user_id': approvedByUserId,
        'approved_by_name': approvedByName,
        'reason': reason,
        'amount': amount,
        'details_json': details,
      });
      AppLogger.action(
        'void_audit',
        'Ghi audit hủy ($voidType)',
        sessionId: voidType == 'cancel_table' ? referenceId : null,
        table: label,
        total: amount,
        approver: approvedByName,
        reason: reason,
        result: 'ok',
        critical: true,
        extra: {'void_type': voidType, 'requested_by': requestedByName},
      );
      return true;
    } catch (e) {
      print('[BanRepository] logVoidEvent error: $e');
      AppLogger.action(
        'void_audit',
        'Ghi audit hủy ($voidType)',
        table: label,
        approver: approvedByName,
        reason: reason,
        result: 'LỖI $e',
        critical: true,
        level: 'ERROR',
      );
      return false;
    }
  }

  /// Quyết toán mọi phiên bàn bằng đúng một transaction server-side V5.
  /// Single-flight chặn hai request đồng thời cho cùng một bàn ngay cả khi UI
  /// vô tình phát hai callback.
  Future<Map<String, dynamic>> settleBanSession({
    required String sessionId,
    required String storeId,
    required String paymentMethod,
    required String idempotencyKey,
    String? customerId,
    int pointsUsed = 0,
    double discount = 0,
    String? couponCode,
    double surcharge = 0,
    double traVi = 0,
  }) {
    final flightScope = '$storeId:$sessionId';
    final existing = _settlementFlights[flightScope];
    if (existing != null) {
      if (_settlementFlightKeys[flightScope] == idempotencyKey) return existing;
      return Future.value({
        'success': false,
        'error_code': 'CHECKOUT_IN_PROGRESS',
        'message': 'Bàn này đang được xử lý thanh toán. Vui lòng chờ.',
      });
    }

    final flight = _settleBanSessionV5(
      sessionId: sessionId,
      storeId: storeId,
      paymentMethod: paymentMethod,
      idempotencyKey: idempotencyKey,
      customerId: customerId,
      pointsUsed: pointsUsed,
      discount: discount,
      couponCode: couponCode,
      surcharge: surcharge,
      traVi: traVi,
    );
    _settlementFlights[flightScope] = flight;
    _settlementFlightKeys[flightScope] = idempotencyKey;
    return flight.whenComplete(() {
      if (identical(_settlementFlights[flightScope], flight)) {
        _settlementFlights.remove(flightScope);
        _settlementFlightKeys.remove(flightScope);
      }
    });
  }

  Future<Map<String, dynamic>> _settleBanSessionV5({
    required String sessionId,
    required String storeId,
    required String paymentMethod,
    required String idempotencyKey,
    String? customerId,
    int pointsUsed = 0,
    double discount = 0,
    String? couponCode,
    double surcharge = 0,
    double traVi = 0,
  }) async {
    try {
      try {
        _sb.rest.headers['x-store-id'] = storeId;
      } catch (_) {}

      final params = {
        'p_session_id': sessionId,
        'p_store_id': storeId,
        'p_payment_method': paymentMethod,
        'p_idempotency_key': idempotencyKey,
        'p_customer_id': customerId,
        'p_points_used': pointsUsed,
        'p_discount': discount,
        'p_coupon_code': couponCode,
        'p_surcharge': surcharge,
      };
      // v6 (đợt 4) = v5 + trừ cọc / ví khách. Máy chủ chưa có v6 (chưa áp) thì chưa ghi gì → gọi v5 như cũ,
      // trừ khi thu ngân chọn trả bằng ví (v5 không làm được).
      dynamic res;
      try {
        res = await _sb.rpc('settle_ban_session_v6', params: {...params, 'p_tra_vi': traVi});
      } on PostgrestException catch (e) {
        final thieuV6 = e.code == 'PGRST202' && '${e.message}'.contains('settle_ban_session_v6');
        if (!thieuV6) rethrow;
        if (traVi > 0) {
          return {
            'success': false,
            'error_code': 'SERVER_SCHEMA_OUTDATED',
            'message': 'Máy chủ chưa hỗ trợ trả bằng ví khách ở bàn. Chưa ghi nhận thanh toán; bỏ chọn ví rồi thu lại.',
          };
        }
        res = await _sb.rpc('settle_ban_session_v5', params: params);
      }

      if (res is Map) {
        return Map<String, dynamic>.from(res);
      }
      return {
        'success': false,
        'error_code': 'RPC_ERROR',
        'message': 'Quyết toán phiên bàn thất bại',
      };
    } catch (e, st) {
      // Bàn tính giờ: máy chủ TỪ CHỐI hẳn (chưa ghi gì) khi chưa chốt giờ hoặc chốt đã quá 15 phút.
      // Không phải lỗi mạng mơ hồ → không đối soát, không giữ khoá; thu ngân mở lại để tính lại giờ.
      final loi = '$e';
      if (loi.contains('CHUA_CHOT_GIO') || loi.contains('CHOT_GIO_QUA_CU')) {
        AppLogger.warning('checkout', 'Thanh toán bàn tính giờ bị từ chối, cần chốt giờ lại: $loi');
        return {
          'success': false,
          'error_code': 'CAN_CHOT_GIO',
          'message':
              'Giờ chơi cần tính lại (chưa chốt hoặc đã chốt quá 15 phút). '
              'Đóng màn thanh toán rồi bấm Thanh toán lại.',
        };
      }
      AppLogger.error(
        'checkout',
        'settle_ban_session_v5 failed before a confirmed response',
        e,
        st,
      );
      final reconciled = await reconcileBanSettlement(
        sessionId: sessionId,
        storeId: storeId,
        idempotencyKey: idempotencyKey,
      );
      if (reconciled['success'] == true &&
          reconciled['is_settled'] == true &&
          reconciled['data'] is Map &&
          ((reconciled['data'] as Map)['settlement_id'] as String?)
                  ?.isNotEmpty ==
              true) {
        return reconciled;
      }

      final classified = classifyBanSettlementTransportFailure(e);
      return {'success': false, ...classified};
    }
  }

  Future<Map<String, dynamic>> reconcileBanSettlement({
    required String sessionId,
    required String storeId,
    required String idempotencyKey,
  }) async {
    try {
      final res = await _sb.rpc(
        'reconcile_ban_settlement_v1',
        params: {
          'p_store_id': storeId,
          'p_session_id': sessionId,
          'p_idempotency_key': idempotencyKey,
        },
      );
      if (res is Map) return Map<String, dynamic>.from(res);
    } catch (e) {
      debugPrint('[BanRepository] reconcileBanSettlement error: $e');
    }
    return {
      'success': false,
      'error_code': 'NOT_RECONCILED',
      'message': 'Chưa tìm thấy kết quả quyết toán đã commit.',
    };
  }
}

/// Phân loại lỗi transport/schema sau khi reconcile không tìm thấy kết quả.
/// Lỗi không nhận diện được luôn fail-closed thành NETWORK_UNCERTAIN để client
/// giữ nguyên idempotency key và không tạo một ý định thanh toán mới.
Map<String, dynamic> classifyBanSettlementTransportFailure(Object error) {
  final code = error is PostgrestException
      ? (error.code ?? '').toUpperCase()
      : '';
  final message = error.toString().toLowerCase();

  final isMissingOrDriftedSchema =
      code == 'PGRST202' ||
      code == '42883' ||
      code == '42P01' ||
      code == '42703' ||
      message.contains('could not find the function') ||
      message.contains('schema cache') ||
      (message.contains('settle_ban_session_v5') &&
          message.contains('does not exist'));
  if (isMissingOrDriftedSchema) {
    return {
      'error_code': 'SERVER_SCHEMA_OUTDATED',
      'message':
          'Máy chủ thanh toán chưa được cập nhật đồng bộ với ứng dụng. Chưa ghi nhận thanh toán; vui lòng báo quản lý kỹ thuật.',
    };
  }

  final isPermissionFailure =
      code == '42501' ||
      message.contains('pos_checkout_permission_denied') ||
      message.contains('staff_membership_required') ||
      message.contains('permission denied');
  if (isPermissionFailure) {
    return {
      'error_code': 'PERMISSION_DENIED',
      'message': 'Tài khoản hiện tại không có quyền thanh toán tại quán này.',
    };
  }

  return {
    'error_code': 'NETWORK_UNCERTAIN',
    'message':
        'Chưa xác định được trạng thái thanh toán. Không đổi nội dung thanh toán; hãy thử lại để hệ thống đối soát.',
  };
}

int _toMs(dynamic val) {
  if (val is int) return val;
  if (val is String) return DateTime.tryParse(val)?.millisecondsSinceEpoch ?? 0;
  return 0;
}

int compareNatural(String a, String b) {
  final regExp = RegExp(r'(\d+|\D+)');
  final aParts = regExp.allMatches(a).map((m) => m.group(0)!).toList();
  final bParts = regExp.allMatches(b).map((m) => m.group(0)!).toList();

  final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;
  for (int i = 0; i < minLen; i++) {
    final aPart = aParts[i];
    final bPart = bParts[i];

    if (aPart != bPart) {
      final aIsDigit = RegExp(r'^\d+$').hasMatch(aPart);
      final bIsDigit = RegExp(r'^\d+$').hasMatch(bPart);

      if (aIsDigit && bIsDigit) {
        final aNum = int.parse(aPart);
        final bNum = int.parse(bPart);
        return aNum.compareTo(bNum);
      }
      return aPart.compareTo(bPart);
    }
  }
  return aParts.length.compareTo(bParts.length);
}
