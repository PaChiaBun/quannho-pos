import 'package:flutter/foundation.dart';
import 'dart:convert';
import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'dart:math';
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/paged_query.dart' show watchByRefetch;
import '../core/utils/string_utils.dart';
import '../core/utils/cart_animation_helper.dart';
import '../core/utils/money_formatter.dart';
import '../core/widgets/cash_received_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// topping_group_repository.dart - đã deprecated, được thay bằng product_topping_links
import 'package:uuid/uuid.dart';
import '../core/providers/app_providers.dart';
import '../core/providers/dashboard_providers.dart'; // invalidate sau checkout
import '../modules/finance/providers/finance_providers.dart'; // invalidate financeStats sau checkout
import '../core/providers/session_provider.dart';
import '../core/providers/permission_provider.dart';
import '../core/repositories/ban_repository.dart';
import '../core/repositories/core_product_repository.dart';
import '../modules/kho_chuyen_nghiep/repository/kho_chuyen_nghiep_repository.dart';
import '../modules/kho_chuyen_nghiep/providers/kho_chuyen_nghiep_providers.dart'
    show khoProRepositoryProvider, recipeLowStockMapProvider;
import '../core/services/store_auth_service.dart';
import '../modules/quick_notes/quick_notes.dart';
import '../core/services/staff_service.dart';
import '../core/services/user_auth_service.dart';
import '../core/theme/app_colors.dart';
import '../core/services/thermal_printer_service.dart';
import '../core/services/printer_settings_service.dart';
import '../core/utils/kitchen_unsent.dart';
import '../core/utils/stale_lock.dart';
import '../modules/bill_printer/bill_print_guards.dart';
import '../modules/bill_printer/screens/bill_preview_screen.dart'
    show
        BillData,
        BillItem,
        BillType,
        StationPrintStatus,
        StationPrinterDispatcher;
import '../modules/bill_printer/providers/printer_settings_provider.dart';
import 'kitchen_screen.dart' show kitchenReadyStreamProvider;
import '../core/utils/responsive.dart';
import 'package:collection/collection.dart' hide compareNatural;
import '../modules/pos/models/coupon_model.dart';
import '../modules/bill_printer/providers/bill_template_provider.dart';
import '../core/services/vietqr_service.dart';
import '../modules/qr_order/providers/qr_order_providers.dart';
import '../modules/qr_order/widgets/qr_locked_banner.dart';
import '../modules/qr_order/widgets/qr_order_review_sheet.dart';
import '../modules/qr_order/widgets/qr_counter_queue_sheet.dart';
import '../modules/qr_order/services/settlement_operation_manager.dart';
import '../modules/qr_order/models/qr_order_model.dart'
    show QrErrorCode, AuthoritativeQuote, QrRequestModel;
import '../modules/kho/providers/kho_providers.dart' show recipeProductIdsProvider;
import '../modules/tinh_gio/dat_truoc.dart';
import '../modules/tinh_gio/dat_truoc_ui.dart';
import '../modules/tinh_gio/goi_gio_ui.dart';
import '../modules/tinh_gio/loai_hinh.dart';
import '../modules/tinh_gio/nganh_icon.dart' show NganhCumIcon;
import '../modules/tinh_gio/tinh_gio.dart';
import '../modules/tinh_gio/tinh_gio_widgets.dart';

// ─────────────────────────────────────────────────────────────────────────────
// BRAND COLORS
// ─────────────────────────────────────────────────────────────────────────────
const _kNavy = Color(0xFF1C2151);
const _kOrange = Color(0xFFFF6B35);
const _kCream = Color(0xFFFFF8F0);
const _kGreen = Color(0xFF22C55E);
const _kRed = Color(0xFFEF4444);
const _kAmber = Color(0xFFF59E0B);

/// Provider kiểm tra module Bếp có đang bật không
/// Dùng activeModulesProvider — tự refresh khi session có và khi module config thay đổi
final kitchenModuleActiveProvider = Provider<bool>((ref) {
  return ref
      .watch(activeModulesProvider)
      .maybeWhen(
        data: (modules) => modules.any((m) => m.id == 'kitchen'),
        orElse: () => false,
      );
});

/// Provider kiểm tra module In Hoá Đơn có đang bật không
final banBillPrinterModuleActiveProvider = Provider<bool>((ref) {
  return ref
      .watch(activeModulesProvider)
      .maybeWhen(
        data: (modules) => modules.any((m) => m.id == 'bill_printer'),
        orElse: () => false,
      );
});

// Màu preset cho zones
const _kZoneColors = [
  Color(0xFF1C2151), // Navy
  Color(0xFFFF6B35), // Orange
  Color(0xFF22C55E), // Green
  Color(0xFF3B82F6), // Blue
  Color(0xFFA855F7), // Purple
  Color(0xFF14B8A6), // Teal
  Color(0xFFF43F5E), // Rose
  Color(0xFF64748B), // Slate
  Color(0xFFD97706), // Amber dark
  Color(0xFF059669), // Emerald
];

// Zone icon options (MaterialIcons codepoints)
const _kZoneIconCodes = <int>[
  0xe318, // home_outlined
  0xe1a7, // deck (outdoor)
  0xe7f4, // star_border
  0xe838, // emoji_events (trophy)
  0xe56c, // restaurant_menu
  0xe555, // local_cafe
  0xe51c, // nightlight_round
  0xe0da, // flag_outlined
  0xe01a, // weekend (sofa)
  0xe206, // local_fire_department
  // Hình ngành của module Tính giờ (mã riêng, xem LoaiHinh.maKhuVuc)
  0xF1A01, // bi da
  0xF1A02, // karaoke
  0xF1A03, // cầu lông
  0xF1A04, // tennis
  0xF1A05, // pickleball
  0xF1A06, // bóng bàn
  0xF1A07, // sân bóng đá
];

/// Biểu tượng khu vực: mã ngành vẽ bằng hình riêng, còn lại là MaterialIcons.
Widget _zoneIconWidget(int code, {double? size, Color? color}) {
  final nganh = loaiHinhTheoMaKhuVuc(code);
  if (nganh != null) {
    return nganh.bieuTuong(size: size ?? 24, color: color ?? _kNavy);
  }
  return Icon(_zoneIconForCode(code), size: size, color: color);
}

/// Dùng các IconData hằng để Flutter web có thể tree-shake font icon.
IconData _zoneIconForCode(int code) {
  switch (code) {
    case 0xe318:
      return Icons.home_outlined;
    case 0xe1a7:
      return Icons.deck_outlined;
    case 0xe7f4:
      return Icons.star_border_rounded;
    case 0xe838:
      return Icons.emoji_events_outlined;
    case 0xe56c:
      return Icons.restaurant_menu_rounded;
    case 0xe555:
      return Icons.local_cafe_outlined;
    case 0xe51c:
      return Icons.nightlight_round;
    case 0xe0da:
      return Icons.flag_outlined;
    case 0xe01a:
      return Icons.weekend_outlined;
    case 0xe206:
      return Icons.local_fire_department_outlined;
    case 0xe145:
      return Icons.add_rounded;
    case 0xe1b1:
      return Icons.grid_view_rounded;
    default:
      return Icons.table_restaurant_outlined;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PROVIDERS
// ─────────────────────────────────────────────────────────────────────────────
final banZonesProvider = StreamProvider.autoDispose<List<BanZoneModel>>((ref) {
  ref.watch(sessionProvider); // Force rebuild on store switch
  return ref.watch(banRepositoryProvider).watchZones();
});

final banTablesForZoneProvider = StreamProvider.autoDispose
    .family<List<BanTableModel>, String>((ref, zoneId) {
      ref.watch(sessionProvider); // Force rebuild on store switch
      return ref.watch(banRepositoryProvider).watchTablesForZone(zoneId);
    });

final allBanTablesProvider = StreamProvider.autoDispose<List<BanTableModel>>((
  ref,
) {
  ref.watch(sessionProvider); // Force rebuild on store switch
  return ref.watch(banRepositoryProvider).watchAllTables();
});

/// Món của mọi bàn đang mở (1 yêu cầu chung) — chỉ cho thẻ bàn trên sơ đồ.
/// Màn chi tiết bàn vẫn dùng [sessionItemsProvider] để thấy ngay món vừa thêm.
final openSessionItemsProvider =
    StreamProvider.autoDispose<Map<String, List<BanSessionItemModel>>>((ref) {
      ref.watch(sessionProvider); // Force rebuild on store switch
      return ref.watch(banRepositoryProvider).watchOpenSessionItems();
    });

final activeSessionsProvider =
    StreamProvider.autoDispose<Map<String, BanSessionModel>>((ref) {
      ref.watch(sessionProvider); // Force rebuild on store switch
      return ref.watch(banRepositoryProvider).watchActiveSessions();
    });

/// Tên nhân viên theo mã (staff_members.id = ban_sessions.waiter_id) của quán đang mở: thẻ bàn ở màn
/// Các hoạt động tính giờ ghi người mở bàn. Đọc một lần khi màn mở; lỗi mạng thì trả rỗng (thẻ dùng tên
/// người gọi món thay).
final tenNhanVienTheoMaProvider = FutureProvider.autoDispose<Map<String, String>>((ref) async {
  final storeId = ref.watch(sessionProvider.select((s) => s?.storeId));
  if (storeId == null) return const {};
  try {
    final rows = await Supabase.instance.client
        .from('staff_members')
        .select('id, name')
        .eq('store_id', storeId)
        .timeout(const Duration(seconds: 10));
    return {
      for (final r in rows)
        if ((r['name'] as String?)?.trim().isNotEmpty ?? false) r['id'] as String: (r['name'] as String).trim(),
    };
  } catch (e) {
    AppLogger.warning('ban_screen', 'Tải tên nhân viên cho thẻ bàn thất bại: $e');
    return const {};
  }
});

final sessionItemsProvider = StreamProvider.autoDispose
    .family<List<BanSessionItemModel>, String>((ref, sessionId) {
      return ref.watch(banRepositoryProvider).watchSessionItems(sessionId);
    });

/// Ghi chú nhanh của cả quán, gom theo món (Bò Đen 28/10: trước đó 1 request cho từng món).
/// Bò Đen 12/11: vẫn tải lại 44 KB mỗi 30 giây và mỗi lần mở bảng chọn món (410 lượt / 4 giờ).
/// Giờ giữ trong máy suốt phiên (không autoDispose), chỉ tải lại khi máy chủ báo bảng đổi
/// (cần migration 20261113_realtime_product_modifiers.sql); đổi quán thì tải lại.
final storeModifiersProvider =
    StreamProvider<Map<String, List<Map<String, dynamic>>>>((ref) {
      final storeId = ref.watch(sessionProvider)?.storeId;
      if (storeId == null || storeId.isEmpty) return Stream.value(const {});
      return watchByRefetch(
        table: 'product_modifiers',
        storeId: storeId,
        fetch: () async => groupModifiersByProduct(
          await Supabase.instance.client
              .from('product_modifiers')
              .select()
              .eq('store_id', storeId)
              .eq('is_active', true)
              .order('group_name')
              .order('sort_order'),
        ),
      );
    });

/// Đổi tổng số lượng một món gộp nhiều dòng DB về [newTotal]: tăng thì cộng vào dòng đầu,
/// giảm thì bớt từ dòng cuối (dòng về 0 thì xoá). Trả các dòng cần ghi (qty ≤ 0 = xoá).
List<({String id, double qty})> unsentQtyOps({
  required List<String> ids,
  required Map<String, double> rowQty,
  required double newTotal,
}) {
  final current = ids.fold<double>(0, (s, id) => s + (rowQty[id] ?? 0));
  var delta = newTotal - current;
  if (delta == 0 || ids.isEmpty) return const [];
  if (delta > 0) return [(id: ids.first, qty: (rowQty[ids.first] ?? 0) + delta)];
  final ops = <({String id, double qty})>[];
  for (final id in ids.reversed) {
    if (delta >= 0) break;
    final q = rowQty[id] ?? 0;
    final take = (-delta < q) ? -delta : q;
    ops.add((id: id, qty: q - take));
    delta += take;
  }
  return ops;
}

Map<String, List<Map<String, dynamic>>> groupModifiersByProduct(List rows) {
  final out = <String, List<Map<String, dynamic>>>{};
  for (final r in rows) {
    final pid = r['product_id'] as String?;
    if (pid != null) (out[pid] ??= []).add(Map<String, dynamic>.from(r as Map));
  }
  return out;
}

/// Ghi chú nhanh của 1 món, cắt từ [storeModifiersProvider] (không tự gọi máy chủ).
final productModifiersProvider = Provider.autoDispose
    .family<AsyncValue<List<Map<String, dynamic>>>, String>(
      (ref, productId) => ref
          .watch(storeModifiersProvider)
          .whenData((m) => m[productId] ?? const []),
    );

// ── Topping catalog — lấy từ bảng products có is_topping=true ─────────────
final toppingCatalogProvider = StreamProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, storeId) async* {
      while (true) {
        try {
          final rows = await Supabase.instance.client
              .from('products')
              .select('id, name, sell_price, unit, topping_unit')
              .eq('store_id', storeId)
              .eq('is_topping', true)
              .eq('is_deleted', false)
              .order('name');
          yield List<Map<String, dynamic>>.from(rows as List);
        } catch (_) {
          yield [];
        }
        await Future.delayed(const Duration(seconds: 30));
      }
    });

// ── Topping products gắn với 1 sản phẩm (flat list, bảng mới) ────────────────
// autoDispose: mỗi lần mở "Tùy chọn" tải lại — gắn/bỏ topping ở Kho (máy này hay máy khác) thấy
// ngay; trước nhớ cả phiên, món đã mở trước khi gắn phải tắt hẳn app mới thấy topping.
final productToppingLinksProvider =
    FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((
      ref,
      productId,
    ) async {
      final sb = Supabase.instance.client;
      try {
        final links = await sb
            .from('product_topping_links')
            .select('topping_id')
            .eq('product_id', productId);
        if ((links as List).isEmpty) return [];
        // Giữ thứ tự theo danh sách links trả về (inserted_at tự nhiên)
        final orderedIds = links.map((l) => l['topping_id'] as String).toList();
        final products = await sb
            .from('products')
            .select('id, name, sell_price, unit, stock_qty')
            .inFilter('id', orderedIds)
            .eq('is_deleted', false);
        final productList = List<Map<String, dynamic>>.from(products as List);
        // Sort lại theo thứ tự orderedIds (inFilter không đảm bảo thứ tự)
        productList.sort((a, b) {
          final ai = orderedIds.indexOf(a['id'] as String);
          final bi = orderedIds.indexOf(b['id'] as String);
          return ai.compareTo(bi);
        });
        return productList;
      } catch (e) {
        return [];
      }
    });

// ─────────────────────────────────────────────────────────────────────────────
// ENUMS
// ─────────────────────────────────────────────────────────────────────────────
// MAIN SCREEN
// ─────────────────────────────────────────────────────────────────────────────
class BanScreen extends ConsumerStatefulWidget {
  /// Mở từ ô "Các hoạt động tính giờ": tên theo ngành, chỉ hiện bàn tính giờ.
  final bool cheDoTinhGio;

  const BanScreen({super.key, this.cheDoTinhGio = false});

  @override
  ConsumerState<BanScreen> createState() => _BanScreenState();
}

class _BanScreenState extends ConsumerState<BanScreen> {
  int _selectedZoneIndex = 0;
  List<BanZoneModel> _cachedZones = [];
  String? _syncedStoreId;
  String _statusFilter = 'all'; // 'all' | 'occupied' | 'empty'
  String _tableCardSize = 'vua'; // 'to' | 'vua' | 'nho'

  BanRepository get _banRepo => ref.read(banRepositoryProvider);

  bool get _tinhGio => widget.cheDoTinhGio;

  LoaiHinh get _loaiHinh => ref.read(tinhGioLoaiHinhProvider).value ?? kLoaiHinh.last;

  /// "bàn" / "sân" / "phòng" theo ngành ở chế độ tính giờ; màn Bàn thường luôn là "bàn".
  String get _danhXung => _tinhGio ? _loaiHinh.danhXung : 'bàn';

  @override
  void dispose() {
    super.dispose();
  }

  /// Gọi khi session có storeId — khởi động sync
  Future<void> _startBanSync(String storeId) async {
    // BanRepository Supabase đã làm realtime sync
    _syncedStoreId = storeId;
  }

  // ── Zone ──
  Future<void> _addZone() async {
    final perms = await ref.read(userActionPermsProvider.future);
    final hasPerm = perms.contains('ban.manage_structure');
    if (!hasPerm) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bạn không có quyền "Thêm khu vực".',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ZoneFormSheet(nganhMacDinh: _tinhGio ? _loaiHinh.maKhuVuc : null),
    );
    if (result == null) return;
    try {
      final zones = await _banRepo.getZones();
      final zoneId = const Uuid().v4();
      final storeId = await StoreAuthService.getStoreInfo().then(
        (m) => m['store_id'] as String? ?? '',
      );
      if (storeId.isEmpty)
        throw Exception('Chưa đăng ký quán. Vui lòng đăng xuất và thử lại.');
      await _banRepo.upsertZone(
        BanZoneModel(
          id: zoneId,
          storeId: storeId,
          name: result['name'] as String,
          colorValue:
              int.tryParse(
                ((result['color'] as String? ?? '#1C2151')).replaceAll(
                  '#',
                  '0xFF',
                ),
              ) ??
              0xFF1C2151,
          iconCode: result['iconCode'] as int,
          sortOrder: zones.length,
          isActive: true,
        ),
      );
      if (mounted) setState(() => _selectedZoneIndex = 0);
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Thêm khu thất bại: $e', e, st);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Thêm khu vực thất bại. Hãy chụp lại báo chủ app.',
            style: GoogleFonts.plusJakartaSans(),
          ),
          backgroundColor: _kRed,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  Future<void> _editZone(BanZoneModel zone) async {
    final perms = await ref.read(userActionPermsProvider.future);
    final hasPerm = perms.contains('ban.manage_structure');
    if (!hasPerm) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bạn không có quyền "Sửa khu vực".',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _ZoneFormSheet(existing: zone),
    );
    if (result == null) return;
    if (result['delete'] == true) {
      await _banRepo.deactivateZone(zone.id);
      if (mounted) setState(() => _selectedZoneIndex = 0);
    } else {
      await _banRepo.updateZoneName(zone.id, result['name'] as String);
    }
  }

  Future<void> _handleReorderZones(
    List<BanZoneModel> currentZones,
    int oldIndex,
    int newIndex,
  ) async {
    final perms = await ref.read(userActionPermsProvider.future);
    final hasPerm = perms.contains('ban.manage_structure');
    if (!hasPerm) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Bạn không có quyền "Sắp xếp khu vực".',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    if (oldIndex < 0 || oldIndex >= currentZones.length) return;
    if (newIndex < 0) newIndex = 0;
    if (newIndex > currentZones.length) newIndex = currentZones.length;

    // Flutter ReorderableListView index shift
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) return;

    // Save selected zone ID to preserve selection after reordering
    String? selectedZoneId;
    if (_selectedZoneIndex > 0 &&
        _selectedZoneIndex - 1 < currentZones.length) {
      selectedZoneId = currentZones[_selectedZoneIndex - 1].id;
    }

    final reorderedList = List<BanZoneModel>.from(currentZones);
    final movedItem = reorderedList.removeAt(oldIndex);
    reorderedList.insert(newIndex, movedItem);

    setState(() {
      _cachedZones = reorderedList;
      if (selectedZoneId != null) {
        final newIdx = reorderedList.indexWhere((z) => z.id == selectedZoneId);
        if (newIdx != -1) {
          _selectedZoneIndex = newIdx + 1;
        }
      }
    });

    try {
      final ids = reorderedList.map((z) => z.id).toList();
      await _banRepo.reorderZones(ids);
      ref.invalidate(banZonesProvider);
    } catch (e) {
      debugPrint('[BanScreen] reorderZones error: $e');
    }
  }

  Future<void> _addTable(String? defaultZoneId) async {
    final perms = await ref.read(userActionPermsProvider.future);
    final hasPerm = perms.contains('ban.manage_structure');
    if (!hasPerm) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bạn không có quyền "Thêm bàn".',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    // Chế độ tính giờ: chỉ thêm vào khu đang hiện ở màn này, không thì bàn mới thêm xong lại không thấy.
    Future<List<BanZoneModel>> layKhu() async {
      final ds = await _banRepo.getZones();
      return _tinhGio ? locKhuTinhGio(ds, await _banRepo.getAllTables()) : ds;
    }

    var zones = await layKhu();
    if (zones.isEmpty) {
      await _addZone();
      zones = await layKhu();
      if (zones.isEmpty || !mounted) return;
    }
    if (!mounted) return;
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _TableFormSheet(
        zones: zones,
        defaultZoneId: defaultZoneId ?? zones.first.id,
      ),
    );
    if (result == null) return;
    try {
      final batchCount = (result['batchCount'] as int?) ?? 1;
      final zoneId = result['zoneId'] as String;
      final baseName = result['name'] as String;
      final capacity = result['capacity'] as int;
      final storeInfo = await StoreAuthService.getStoreInfo();
      final storeId = storeInfo['store_id'] as String? ?? '';
      if (storeId.isEmpty)
        throw Exception('Chưa đăng ký quán. Vui lòng đăng xuất và thử lại.');
      final allTables = await _banRepo.getAllTables();
      final existingTables = allTables
          .where((t) => t.zoneId == zoneId)
          .toList();
      final baseOrder = existingTables.isEmpty
          ? 0
          : existingTables.map((t) => t.sortOrder).reduce(max) + 1;
      final moi = <String>[];
      for (int i = 0; i < batchCount; i++) {
        final finalName = batchCount == 1 ? baseName : '$baseName ${i + 1}';
        final tableId = const Uuid().v4();
        moi.add(tableId);
        await _banRepo.upsertTable(
          BanTableModel(
            id: tableId,
            zoneId: zoneId,
            storeId: storeId,
            label: finalName,
            seats: capacity,
            sortOrder: baseOrder + i,
            isActive: true,
          ),
        );
      }
      // Chế độ tính giờ: bàn mới theo luôn giá của bàn cùng khu (khu chưa có giá thì chờ Chủ quán đặt).
      final giaCungKhu = existingTables.where((t) => t.tinhGio).firstOrNull?.giaGioProductId;
      if (_tinhGio && giaCungKhu != null) {
        final loi = await _banRepo.datGiaGio(moi, giaCungKhu);
        if (loi != null && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Đã thêm nhưng chưa đặt được giá giờ: $loi'),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      HapticFeedback.lightImpact();
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Thêm bàn thất bại: $e', e, st);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Tạo bàn thất bại. Hãy chụp lại báo chủ app.',
            style: GoogleFonts.plusJakartaSans(),
          ),
          backgroundColor: _kRed,
          duration: const Duration(seconds: 6),
        ),
      );
    }
  }

  bool _isOpeningTable = false;

  /// Màn Lịch đặt. Quay về thì đọc lại lượt đặt gần đây: màn này bị che nên luồng theo dõi bị tạm dừng, thẻ bàn
  /// không thấy lượt vừa đặt cho tới khi mở lại app (thử Demo 28/11).
  Future<void> _moLichDat(BuildContext context) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LichDatScreen()));
    if (mounted) ref.invalidate(datTruocGanDayProvider);
  }

  Future<void> _openTable(BanTableModel table, BanZoneModel zone) async {
    if (_isOpeningTable) return;
    _isOpeningTable = true;
    try {
      // Bàn có lượt đặt trước trong 60 phút tới (hoặc đang trong khung đặt): hỏi ai đang nhận bàn.
      String? nhanLuotDat;
      DatTruoc? datKe;
      if (ref.read(tinhGioModuleActiveProvider)) {
        // Hỏi thẳng máy chủ (danh sách trong máy có thể cũ — 28/11 đặt ở Lịch đặt xong quay về, Mở bàn không hỏi
        // nhận khách nên không trừ cọc). Mất mạng thì dùng danh sách trong máy.
        try {
          datKe = await ref.read(datTruocRepositoryProvider).luotKeTiepCuaBan(table.id);
        } catch (_) {
          datKe = luotDatKeTiep(
            ref.read(datTruocGanDayProvider).value ?? const <DatTruoc>[],
            table.id,
            DateTime.now(),
          );
        }
        if (!mounted) return;
      }
      final ke = datKe; // biến cục bộ final để dùng trong hộp thoại
      if (ke != null && ke.gioTu.difference(DateTime.now()) <= const Duration(minutes: 60)) {
        final chon = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('${table.label} có khách đặt ${gioPhut(ke.gioTu)}–${gioPhut(ke.gioDen)}'),
            content: Text('Lượt đặt của ${ke.tenKhach}. Ai đang nhận bàn này?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Thôi')),
              TextButton(onPressed: () => Navigator.pop(ctx, 'khac'), child: const Text('Khách khác')),
              TextButton(onPressed: () => Navigator.pop(ctx, 'dat'), child: Text('${ke.tenKhach} đã đến')),
            ],
          ),
        );
        if (chon == null || !mounted) return;
        if (chon == 'dat') nhanLuotDat = ke.id;
      }
      final session = await showModalBottomSheet<BanSessionModel>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (_) => _OpenTableSheet(
          table: table,
          zone: zone,
          onOpen: (count) => _banRepo.openSession(table.id, guestCount: count),
        ),
      );
      if (session == null) return;
      if (nhanLuotDat != null) {
        final r = await ref.read(datTruocRepositoryProvider).nhan(nhanLuotDat, session.id);
        if (r['success'] != true && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Bàn đã mở nhưng chưa gắn được lượt đặt: ${r['message'] ?? 'lỗi mạng'}'),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      AppLogger.action(
        'open_table',
        'Mở bàn',
        table: table.label,
        sessionId: session.id,
        extra: {'guests': session.guestCount},
      );
      ref.invalidate(activeSessionsProvider);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        enableDrag: false,
        builder: (_) => _TableSessionSheet(
          table: table,
          session: session,
          zone: zone,
          autoOpenOrder: true,
        ),
      );
    } finally {
      _isOpeningTable = false;
    }
  }

  Future<void> _manageSession(
    BanTableModel table,
    BanSessionModel session,
    BanZoneModel zone,
  ) async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      builder: (_) =>
          _TableSessionSheet(table: table, session: session, zone: zone),
    );
  }

  Future<void> _datGiaGio(BanTableModel table, BanZoneModel zone) async {
    final perms = await ref.read(userActionPermsProvider.future);
    if (!mounted) return;
    if (!perms.contains('ban.manage_structure')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bạn không có quyền đặt giá giờ. Nhờ Chủ quán hoặc Quản lý đặt giá cho ${table.label}.',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final tatCa = ref.read(allBanTablesProvider).value ?? const <BanTableModel>[];
    final daLuu = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => TinhGioGiaGioSheet(
        table: table,
        tenKhu: zone.name,
        banCuaKhu: tatCa.where((b) => b.zoneId == table.zoneId).toList(),
      ),
    );
    if (daLuu == true) {
      ref.invalidate(allBanTablesProvider);
      ref.invalidate(banTablesForZoneProvider);
    }
  }

  /// Chạm bàn trống. Ở chế độ tính giờ, bàn chưa có giá thì hỏi giá trước: mở luôn là đồng hồ không chạy.
  void _chamBanTrong(BanTableModel table, BanZoneModel zone) =>
      _tinhGio && !table.tinhGio ? _datGiaGio(table, zone) : _openTable(table, zone);

  void _showTableOptions(
    BanTableModel table,
    BanSessionModel? session,
    BanZoneModel zone,
  ) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _TableOptionsSheet(
        table: table,
        session: session,
        giaGio: ref.read(tinhGioGiaTheoMonProvider)[table.giaGioProductId]?.sellPrice,
        onGiaGio: !ref.read(tinhGioModuleActiveProvider)
            ? null
            : () {
                Navigator.pop(context);
                _datGiaGio(table, zone);
              },
        onEdit: () async {
          Navigator.pop(context);
          final perms = await ref.read(userActionPermsProvider.future);
          final hasPerm = perms.contains('ban.manage_structure');
          if (!hasPerm) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Bạn không có quyền "Sửa/Xóa bàn".',
                  style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
                ),
                backgroundColor: _kRed,
                behavior: SnackBarBehavior.floating,
              ),
            );
            return;
          }
          final zones = await _banRepo.getZones();
          if (!mounted) return;
          final result = await showModalBottomSheet<Map<String, dynamic>>(
            context: context,
            backgroundColor: Colors.transparent,
            isScrollControlled: true,
            builder: (_) => _TableFormSheet(
              zones: zones,
              defaultZoneId: table.zoneId,
              existing: table,
            ),
          );
          if (result == null) return;
          if (result['delete'] == true) {
            await _banRepo.deactivateTable(table.id);
          } else {
            await _banRepo.upsertTable(
              BanTableModel(
                id: table.id,
                zoneId: result['zoneId'] as String,
                storeId: table.storeId,
                label: result['name'] as String,
                seats: result['capacity'] as int,
                sortOrder: table.sortOrder,
                isActive: true,
              ),
            );
          }
        },
        onTransfer: session == null
            ? null
            : () {
                Navigator.pop(context); // đóng options sheet
                // Mở transfer sheet trực tiếp từ context menu
                final activeSessions =
                    ref.read(activeSessionsProvider).value ?? {};
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => _TransferTableSheet(
                    currentTableId: table.id,
                    currentTableLabel: table.label,
                    activeSessions: activeSessions,
                    onConfirm: (newTableId) async {
                      await _banRepo.transferSession(session!.id, newTableId);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Chuyển bàn thành công!',
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            backgroundColor: _kGreen,
                            behavior: SnackBarBehavior.floating,
                            margin: const EdgeInsets.all(12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        );
                      }
                    },
                  ),
                );
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zonesAsync = ref.watch(banZonesProvider);
    final allTablesAsync = ref.watch(allBanTablesProvider);
    final activeSessionsAsync = ref.watch(activeSessionsProvider);
    ref.watch(userActionPermsProvider);
    if (_tinhGio) ref.watch(tinhGioLoaiHinhProvider); // đổi loại hình thì đổi tên màn

    // Khi session load xong (từ null → có storeId) → bắt đầu sync
    ref.listen<SessionData?>(sessionProvider, (previous, next) {
      final storeId = next?.storeId;
      if (storeId != null) {
        _startBanSync(storeId);
      }
    });
    // Cũng check ngay tại build này (trường hợp session đã có sẵn)
    final currentStoreId = ref.read(sessionProvider)?.storeId;
    if (currentStoreId != null) _startBanSync(currentStoreId);

    // ── Thông báo nhân viên khi bếp báo xong món ──
    ref.listen<AsyncValue<String>>(kitchenReadyStreamProvider, (_, next) {
      next.whenData((tableLabel) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: Colors.white,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$tableLabel: Món ăn đã sẵn sàng!',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF16A34A),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            margin: const EdgeInsets.all(12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      });
    });

    return Scaffold(
      backgroundColor: _kCream,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: _kNavy), // theme đặt màu trắng, nút quay lại chìm mất
        title: FittedBox(
          fit: BoxFit.scaleDown, // "Các hoạt động tính giờ" trên máy 360
          child: Text(
            _tinhGio ? _loaiHinh.ten : 'Quản lý bàn',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
        ),
        actions: [
          Consumer(
            builder: (context, ref, _) {
              if (!ref.watch(qrModuleEnabledProvider)) {
                return const SizedBox.shrink();
              }
              final count = ref.watch(activeQrRequestsProvider).length;
              final stale = ref.watch(qrPipelineErrorProvider) != null;
              return IconButton(
                tooltip: stale
                    ? 'Đơn QR (mất kết nối, danh sách có thể cũ)'
                    : 'Đơn gọi món QR',
                onPressed: () => _openQrQueue(context, ref),
                icon: Badge(
                  isLabelVisible: count > 0 || stale,
                  label: Text(stale ? '!' : '$count'),
                  child: const Icon(Icons.qr_code_2_rounded, color: _kNavy),
                ),
              );
            },
          ),
          if (!_tinhGio && ref.watch(tinhGioModuleActiveProvider))
            IconButton(
              icon: const Icon(Icons.event_note_rounded, color: _kNavy),
              tooltip: 'Lịch đặt',
              onPressed: () => _moLichDat(context),
            ),
          IconButton(
            icon: const Icon(Icons.add_location_alt_rounded, color: _kNavy),
            tooltip: 'Thêm khu vực',
            onPressed: _addZone,
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: const Color(0xFFEEEBE6)),
        ),
      ),
      body: Column(
        children: [
          const QrLockedBanner(),
          Expanded(
            child: zonesAsync.when(
              loading: () =>
                  const Center(child: CircularProgressIndicator(color: _kNavy)),
              error: (e, st) {
                AppLogger.error(
                  'ban_screen',
                  'Tải danh sách khu vực thất bại: $e',
                  e,
                  st,
                );
                return const Center(
                  child: Text(
                    'Tải danh sách khu vực thất bại. Hãy chụp lại báo chủ app.',
                  ),
                );
              },
              data: (tatCaKhu) {
                final zones = _tinhGio
                    ? locKhuTinhGio(tatCaKhu, allTablesAsync.value ?? const <BanTableModel>[])
                    : tatCaKhu;
                if (_tinhGio ||
                    _cachedZones.length != zones.length ||
                    _cachedZones.isEmpty) {
                  _cachedZones = zones;
                }

                final displayZones =
                    _cachedZones.isNotEmpty &&
                        _cachedZones.length == zones.length
                    ? _cachedZones
                    : zones;

                // Chế độ tính giờ: sơ đồ riêng tự co giãn, không có cột tổng quan bên phải.
                if (_tinhGio) return _buildLuoiTinhGio(displayZones);

                // ── Grid bàn (dùng chung cho cả phone lẫn tablet) ──────────────
                Widget tableGrid = _buildTableGrid(displayZones);

                // ── Tablet: Two Column ──────────────────────────────────────────
                return LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth > 700) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Cột trái: ZoneTabBar + Grid bàn
                          Expanded(flex: 3, child: tableGrid),
                          // Cột phải: Panel tổng quan (fixed 280px)
                          SizedBox(
                            width: 280,
                            child: _BanRightPanel(zones: zones, chiTinhGio: _tinhGio),
                          ),
                        ],
                      );
                    }
                    // Phone: layout cũ, không thay đổi gì
                    return tableGrid;
                  },
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: _tinhGio
          ? null // mỗi khu có nút "Thêm bàn" riêng
          : FloatingActionButton.extended(
        heroTag: 'ban_screen_fab',
        onPressed: () {
          final zoneId =
              _selectedZoneIndex > 0 &&
                  _selectedZoneIndex - 1 < _cachedZones.length
              ? _cachedZones[_selectedZoneIndex - 1].id
              : null;
          _addTable(zoneId);
        },
        backgroundColor: _kNavy,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: Text(
          'Thêm $_danhXung',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  // ── Chế độ tính giờ: sơ đồ tự co giãn ────────────────────────────────────────
  // Thẻ rộng ít nhất 320: điện thoại 1 cột, máy tính bảng / Sunmi 3 cột, máy tính 4 cột; nội dung rộng tối đa
  // 1440 rồi nằm giữa. Bản thiết kế 27/11 (khung vẽ "Sơ đồ bàn tính giờ").
  static const double _kTheTinhGioToiThieu = 320; // 300 thì tên người mở bị cắt sát số tiền (QC 28/11)
  static const double _kRongTinhGioToiDa = 1440;

  Widget _buildLuoiTinhGio(List<BanZoneModel> zones) {
    final phienAsync = ref.watch(activeSessionsProvider);
    final banAsync = ref.watch(allBanTablesProvider);
    // Giữ danh sách tên nhân viên sống suốt màn (thẻ có khách đọc nó; lọc "Trống" không làm tải lại).
    ref.watch(tenNhanVienTheoMaProvider);
    final phien = phienAsync.value;
    final moiBan = banAsync.value;
    if (phien == null || moiBan == null) {
      final loi = phienAsync.error ?? banAsync.error;
      if (loi != null) {
        AppLogger.error('ban_screen', 'Tải phiên bàn / danh sách bàn thất bại: $loi', loi);
        return const Center(child: Text('Tải danh sách bàn thất bại. Hãy chụp lại báo chủ app.'));
      }
      return const Center(child: CircularProgressIndicator(color: _kNavy));
    }
    // Chỉ tính bàn thuộc khu đang hiện: bàn còn sót của khu đã xoá không được đếm mà không có thẻ để bấm.
    final khuHien = {for (final k in zones) k.id};
    final ban = locBanTinhGio(moiBan, zones).where((t) => khuHien.contains(t.zoneId)).toList();
    if (ban.isEmpty) {
      return _EmptyState(cheDoTinhGio: true, onAddZone: _addZone, onAddTable: () => _addTable(null));
    }
    final soChoi = ban.where((t) => phien.containsKey(t.id)).length;
    final loc = switch (_statusFilter) {
      'occupied' => ban.where((t) => phien.containsKey(t.id)).toList(),
      'empty' => ban.where((t) => !phien.containsKey(t.id)).toList(),
      _ => ban,
    };
    return LayoutBuilder(
      builder: (context, c) {
        final le = c.maxWidth > _kRongTinhGioToiDa ? (c.maxWidth - _kRongTinhGioToiDa) / 2 + 16 : 16.0;
        final rong = c.maxWidth - le * 2;
        final cot = ((rong + 12) / (_kTheTinhGioToiThieu + 12)).floor().clamp(1, 6);
        // máy để chữ hệ thống to thì thẻ cao theo, không tràn
        final caoThe = MediaQuery.textScalerOf(context).scale(112).clamp(112.0, 190.0);
        final tomTat = _TomTatTinhGio(ban: ban, phien: phien, danhXung: _danhXung);
        final hangLoc = _hangLocTinhGio(ban.length, soChoi);
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(le, 14, le, 0),
              sliver: SliverToBoxAdapter(
                // màn rộng: tóm tắt và hàng lọc chung một dòng; màn hẹp: xếp chồng
                child: rong >= 700
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(child: tomTat),
                          const SizedBox(width: 12),
                          Expanded(child: hangLoc),
                        ],
                      )
                    : Column(children: [tomTat, const SizedBox(height: 12), hangLoc]),
              ),
            ),
            if (loc.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 48),
                  child: Text(
                    _statusFilter == 'occupied'
                        ? 'Hiện không có $_danhXung nào đang chơi'
                        : 'Không có $_danhXung nào trống',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF5E5A7A),
                    ),
                  ),
                ),
              ),
            // "Tất cả": hiện mọi khu, kể cả khu chưa có bàn (để còn nút Thêm bàn, Sửa khu); đang lọc thì chỉ khu có bàn khớp.
            for (final k in zones)
              if (_statusFilter == 'all' || loc.any((t) => t.zoneId == k.id)) ...[
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(le, 22, le, 10),
                  sliver: SliverToBoxAdapter(
                    child: _dauKhuTinhGio(k, ban.where((t) => t.zoneId == k.id).toList(), phien),
                  ),
                ),
                if (!ban.any((t) => t.zoneId == k.id))
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: le),
                    sliver: SliverToBoxAdapter(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: const Color(0xFFD9D1C4)),
                        ),
                        child: Text(
                          'Khu này chưa có $_danhXung. Bấm "Thêm $_danhXung" ở trên để thêm.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF5E5A7A),
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: le),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cot,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      mainAxisExtent: caoThe, // đủ 4 dòng: tên, giờ vào, người mở + số món, lượt đặt kế
                    ),
                    delegate: SliverChildListDelegate([
                      for (final t in loc.where((t) => t.zoneId == k.id))
                        _TheBanTinhGio(
                          danhXung: _danhXung,
                          table: t,
                          session: phien[t.id],
                          zone: k,
                          onTap: () => phien[t.id] != null
                              ? _manageSession(t, phien[t.id]!, k)
                              : _chamBanTrong(t, k),
                          onLongPress: () => _showTableOptions(t, phien[t.id], k),
                        ),
                    ]),
                  ),
                ),
              ],
            const SliverToBoxAdapter(child: SizedBox(height: 96)), // chừa chỗ nút Boom giữa thanh dưới
          ],
        );
      },
    );
  }

  /// Nút Lịch đặt + bộ lọc ba ô có kèm số bàn.

  Widget _hangLocTinhGio(int tong, int choi) {
    Widget o(String nhan, String gt, int flex) {
      final chon = _statusFilter == gt;
      return Expanded(
        flex: flex,
        child: Material(
          color: chon ? _kNavy : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _statusFilter = gt),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    nhan,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: chon ? Colors.white : _kNavy,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFFE6DDD0)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _moLichDat(context),
            child: SizedBox(
              height: 48,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    const Icon(Icons.event_note_rounded, color: _kNavy, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      'Lịch đặt',
                      style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w700, color: _kNavy),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Báo cáo tính giờ: 28/11 Chủ Quán chuyển sang module Báo cáo (tab "Tính giờ"), bỏ nút ở đây.
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 48,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFEFE7DC),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                o('Tất cả $tong', 'all', 10),
                const SizedBox(width: 2),
                o('Đang chơi $choi', 'occupied', 13),
                const SizedBox(width: 2),
                o('Trống ${tong - choi}', 'empty', 10),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Đầu mỗi khu: biểu tượng, tên, số bàn đang chơi, nút sửa khu và nút thêm bàn vào khu.
  Widget _dauKhuTinhGio(BanZoneModel k, List<BanTableModel> banKhu, Map<String, BanSessionModel> phien) {
    final choi = banKhu.where((t) => phien.containsKey(t.id)).length;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: _kNavy, borderRadius: BorderRadius.circular(11)),
          child: Center(child: _zoneIconWidget(k.iconCode, size: 19, color: Colors.white)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                k.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w800, color: _kNavy),
              ),
              Text(
                '$choi/${banKhu.length} đang chơi',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF5E5A7A),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Sửa khu',
          onPressed: () => _editZone(k),
          icon: const Icon(Icons.more_horiz_rounded, color: _kNavy),
        ),
        OutlinedButton.icon(
          onPressed: () => _addTable(k.id),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text('Thêm $_danhXung'),
          style: OutlinedButton.styleFrom(
            foregroundColor: _kNavy,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            side: const BorderSide(color: Color(0xFFB9B2CC)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            textStyle: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required String value,
    required Color color,
  }) {
    final isSelected = _statusFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _statusFilter = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? color : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? Colors.transparent : const Color(0xFFEEEBE6),
            width: 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: color.withValues(alpha: 0.2),
                    blurRadius: 6,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (value == 'occupied') ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: isSelected ? Colors.white : _kRed,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ] else if (value == 'empty') ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: isSelected ? Colors.white : _kGreen,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? Colors.white : const Color(0xFF1C2151),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSizeToggleItem(String size, String label) {
    final isSelected = _tableCardSize == size;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _tableCardSize = size);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? _kNavy : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: isSelected ? Colors.white : _kNavy.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }

  int _getCrossAxisCount(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    final isTablet = Responsive.isTablet(context);
    if (_tableCardSize == 'nho') {
      return isMobile
          ? 4
          : isTablet
          ? 5
          : 6;
    } else if (_tableCardSize == 'vua') {
      return isMobile
          ? 3
          : isTablet
          ? 4
          : 5;
    } else {
      // 'to'
      return isMobile
          ? 2
          : isTablet
          ? 3
          : 4;
    }
  }

  double _getAspectRatio(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    if (_tableCardSize == 'nho') {
      return isMobile ? 0.78 : 1.15;
    } else if (_tableCardSize == 'vua') {
      return isMobile ? 0.84 : 1.3;
    } else {
      // 'to'
      return isMobile ? 0.88 : 1.45;
    }
  }

  // ── Helper: Grid bàn tách ra để dùng lại ─────────────────────────────────
  Widget _buildTableGrid(List<BanZoneModel> zones) {
    final activeSessionsAsync = ref.watch(activeSessionsProvider);
    final allTablesAsync = ref.watch(allBanTablesProvider);

    return Column(
      children: [
        _ZoneTabBar(
          zones: zones,
          selectedIndex: _selectedZoneIndex,
          onSelect: (i) => setState(() => _selectedZoneIndex = i),
          // đang lọc khu thì không sắp xếp: lưu thứ tự một phần sẽ làm lệch thứ tự các khu còn lại
          onReorder: (oldIdx, newIdx) {
            if (!_tinhGio) _handleReorderZones(zones, oldIdx, newIdx);
          },
          onEditZone: (zone) => _editZone(zone),
          onAddZone: _addZone,
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          color: Colors.white,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip(
                  label: 'Tất cả $_danhXung',
                  value: 'all',
                  color: _kNavy,
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: 'Đang có khách',
                  value: 'occupied',
                  color: _kRed,
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  label: '${_danhXung[0].toUpperCase()}${_danhXung.substring(1)} trống',
                  value: 'empty',
                  color: _kGreen,
                ),
                const SizedBox(width: 16),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.grey.shade300.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Row(
                    children: [
                      _buildSizeToggleItem('to', 'To'),
                      _buildSizeToggleItem('vua', 'Vừa'),
                      _buildSizeToggleItem('nho', 'Nhỏ'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1, color: Color(0xFFEEEBE6)),
        Expanded(
          child: activeSessionsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, st) {
              AppLogger.error(
                'ban_screen',
                'Tải phiên bàn thất bại: $e',
                e,
                st,
              );
              return const Center(
                child: Text(
                  'Tải phiên bàn thất bại. Hãy chụp lại báo chủ app.',
                ),
              );
            },
            data: (activeSessions) {
              return allTablesAsync.when(
                loading: () => const SizedBox(),
                error: (e, _) => const SizedBox(),
                data: (moiBan) {
                  // Khu truyền vào đã lọc; khu thường có bàn tính giờ vẫn chỉ hiện bàn tính giờ của nó.
                  final allTables = _tinhGio ? locBanTinhGio(moiBan, zones) : moiBan;
                  if (allTables.isEmpty) {
                    return _EmptyState(
                      cheDoTinhGio: _tinhGio,
                      onAddZone: _addZone,
                      onAddTable: () => _addTable(null),
                    );
                  }
                  final zoneFiltered = _selectedZoneIndex == 0
                      ? allTables
                      : zones.isNotEmpty &&
                            _selectedZoneIndex - 1 < zones.length
                      ? allTables
                            .where(
                              (t) =>
                                  t.zoneId == zones[_selectedZoneIndex - 1].id,
                            )
                            .toList()
                      : allTables;

                  var filtered = zoneFiltered;
                  if (_statusFilter == 'occupied') {
                    filtered = zoneFiltered
                        .where((t) => activeSessions.containsKey(t.id))
                        .toList();
                  } else if (_statusFilter == 'empty') {
                    filtered = zoneFiltered
                        .where((t) => !activeSessions.containsKey(t.id))
                        .toList();
                  }

                  if (filtered.isEmpty) {
                    if (_statusFilter != 'all') {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _statusFilter == 'occupied'
                                    ? Icons.people_outline_rounded
                                    : Icons.check_circle_outline_rounded,
                                size: 48,
                                color: const Color(0xFF9E9085),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _statusFilter == 'occupied'
                                    ? 'Hiện tại không có $_danhXung nào có khách'
                                    : 'Không có $_danhXung nào trống',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  color: const Color(0xFF9E9085),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return _EmptyState(
                      cheDoTinhGio: _tinhGio,
                      onAddZone: _addZone,
                      onAddTable: () => _addTable(
                        _selectedZoneIndex > 0 &&
                                _selectedZoneIndex - 1 < zones.length
                            ? zones[_selectedZoneIndex - 1].id
                            : null,
                      ),
                    );
                  }

                  // "Tất cả" — hiển thị phân nhóm theo khu vực
                  if (_selectedZoneIndex == 0) {
                    return CustomScrollView(
                      slivers:
                          zones.map((zone) {
                            final zoneTables = filtered
                                .where((t) => t.zoneId == zone.id)
                                .toList();
                            if (zoneTables.isEmpty)
                              return const SliverToBoxAdapter(
                                child: SizedBox.shrink(),
                              );
                            final zoneColor = Color(zone.colorValue);
                            return SliverMainAxisGroup(
                              slivers: [
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      16,
                                      16,
                                      8,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: zoneColor,
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              _zoneIconWidget(
zone.iconCode,
                                                color: Colors.white,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                zone.name,
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          '${zoneTables.length} $_danhXung  •  '
                                          '${zoneTables.where((t) => activeSessions.containsKey(t.id)).length} có khách',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: _kNavy.withValues(
                                              alpha: 0.65,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                SliverPadding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  sliver: SliverGrid(
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: _getCrossAxisCount(
                                            context,
                                          ),
                                          crossAxisSpacing: 12,
                                          mainAxisSpacing: 12,
                                          childAspectRatio: _getAspectRatio(
                                            context,
                                          ),
                                        ),
                                    delegate: SliverChildBuilderDelegate((
                                      ctx,
                                      i,
                                    ) {
                                      final table = zoneTables[i];
                                      final session = activeSessions[table.id];
                                      return _TableCard(
                                        table: table,
                                        session: session,
                                        zone: zone,
                                        cardSize: _tableCardSize,
                                        onTap: () => session != null
                                            ? _manageSession(
                                                table,
                                                session,
                                                zone,
                                              )
                                            : _chamBanTrong(table, zone),
                                        nhacDatGia: _tinhGio,
                                        onLongPress: () => _showTableOptions(
                                          table,
                                          session,
                                          zone,
                                        ),
                                      );
                                    }, childCount: zoneTables.length),
                                  ),
                                ),
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 4,
                                    ),
                                    child: Divider(
                                      height: 1,
                                      color: _kNavy.withValues(alpha: 0.07),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }).toList()..add(
                            const SliverToBoxAdapter(
                              child: SizedBox(height: 80),
                            ),
                          ),
                    );
                  }

                  // Zone cụ thể
                  return GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _getCrossAxisCount(context),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: _getAspectRatio(context),
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) {
                      final table = filtered[i];
                      final session = activeSessions[table.id];
                      final zone = zones.firstWhere(
                        (z) => z.id == table.zoneId,
                        orElse: () => zones.first,
                      );
                      return _TableCard(
                        table: table,
                        session: session,
                        zone: zone,
                        cardSize: _tableCardSize,
                        onTap: () => session != null
                            ? _manageSession(table, session, zone)
                            : _chamBanTrong(table, zone),
                        nhacDatGia: _tinhGio,
                        onLongPress: () =>
                            _showTableOptions(table, session, zone),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RIGHT PANEL — Tổng quan bàn (chỉ hiện trên tablet)
// ─────────────────────────────────────────────────────────────────────────────
class _BanRightPanel extends ConsumerWidget {
  final List<BanZoneModel> zones;
  final bool chiTinhGio;
  const _BanRightPanel({required this.zones, this.chiTinhGio = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allTablesAsync = ref.watch(allBanTablesProvider);
    final activeSessionsAsync = ref.watch(activeSessionsProvider);

    return Container(
      color: const Color(0xFFF5F0EA),
      child: allTablesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => const SizedBox(),
        data: (moiBan) => activeSessionsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => const SizedBox(),
          data: (moiPhien) {
            final allTables = chiTinhGio ? locBanTinhGio(moiBan, zones) : moiBan;
            final hien = {for (final t in allTables) t.id};
            final activeSessions = chiTinhGio
                ? ({...moiPhien}..removeWhere((id, _) => !hien.contains(id)))
                : moiPhien;
            final occupied = allTables
                .where((t) => activeSessions.containsKey(t.id))
                .toList();
            final emptyCount = allTables.length - occupied.length;

            final totalGuests = activeSessions.values.fold<int>(
              0,
              (s, sess) => s + sess.guestCount,
            );

            return ListView(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 80),
              children: [
                // ── Tổng quan ────────────────────────────────────────────
                _RightCard(
                  title: 'Tổng quan',
                  icon: Icons.dashboard_rounded,
                  child: Column(
                    children: [
                      _StatusRow(
                        label: 'Trống',
                        value: '$emptyCount bàn',
                        color: const Color(0xFF2E7D32),
                      ),
                      const Divider(height: 1),
                      _StatusRow(
                        label: 'Đang phục vụ',
                        value: '${occupied.length} bàn',
                        color: const Color(0xFFE65100),
                      ),
                      const Divider(height: 1),
                      _StatusRow(
                        label: 'Tổng',
                        value: '${allTables.length} bàn',
                        color: _kNavy,
                      ),
                      const Divider(height: 1),
                      _StatusRow(
                        label: 'Số khách',
                        value: '$totalGuests người',
                        color: const Color(0xFF1565C0),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── Bàn đang phục vụ ─────────────────────────────────────
                _RightCard(
                  title: 'Đang phục vụ',
                  icon: Icons.people_rounded,
                  child: occupied.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Chưa có bàn nào có khách',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: const Color(0xFF9E9085),
                            ),
                          ),
                        )
                      : Column(
                          children: occupied.map((table) {
                            final session = activeSessions[table.id]!;
                            final zone = zones.firstWhere(
                              (z) => z.id == table.zoneId,
                              orElse: () => zones.first,
                            );
                            return _ActiveTableRow(
                              table: table,
                              session: session,
                              zone: zone,
                            );
                          }).toList(),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Row bàn đang phục vụ — watch sessionItems riêng để lấy số tiền
class _ActiveTableRow extends ConsumerWidget {
  final BanTableModel table;
  final BanSessionModel session;
  final BanZoneModel zone;
  const _ActiveTableRow({
    required this.table,
    required this.session,
    required this.zone,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeItems =
        ref.watch(openSessionItemsProvider).value?[session.id]
            ?.where((i) => i.kitchenStatus != 'huy') ??
        const <BanSessionItemModel>[];
    final total = activeItems.fold<double>(0, (s, item) => s + item.subtotal);
    final totalQty = activeItems
        .fold<double>(0, (sum, item) => sum + item.quantity)
        .toInt();
    final waiters = activeItems
        .map((i) => i.addedBy)
        .where((name) => name != null && name.isNotEmpty)
        .toSet()
        .join(', ');

    final elapsed = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(session.openedAt),
    );
    final minutes = elapsed.inMinutes;
    final timeStr = minutes >= 60
        ? '${elapsed.inHours}h${(minutes % 60).toString().padLeft(2, '0')}p'
        : '${minutes}p';

    final isLong = minutes > 180; // > 3 tiếng → cảnh báo
    final zoneColor = Color(zone.colorValue);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Hàng 1: Dot + Tên bàn + Thời gian + Nút đóng
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: zoneColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  table.label,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _kNavy,
                  ),
                ),
              ),
              if (isLong)
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 13,
                  color: Color(0xFFC62828),
                ),
              const SizedBox(width: 2),
              Text(
                timeStr,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isLong
                      ? const Color(0xFFC62828)
                      : const Color(0xFF9E9085),
                ),
              ),
            // Mở bàn — đóng bàn chỉ qua "Thanh toán" hoặc "Huỷ bàn" (có lý do,
            // duyệt quản lý, audit) trong bảng phiên. Nút "X" cũ đóng phiên
            // không thu tiền nên đã bỏ.
            Tooltip(
                message: 'Mở bàn',
                child:
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => _openSession(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE3F2FD),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                                size: 16, color: Color(0xFF1565C0)),
                    ),
                  ),
                ),
              ),
            ],
          ),
          // Hàng 2: Zone + số khách + số món + số tiền
          Padding(
            padding: const EdgeInsets.only(left: 16, top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        zone.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          color: const Color(0xFF9E9085),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Số khách
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE3F2FD),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${session.guestCount} khách • $totalQty món',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1565C0),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Spacer(),
                    if (total > 0)
                      Text(
                        fmtVnd(total),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kNavy,
                        ),
                      ),
                  ],
                ),
                if (waiters.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    'NV: $waiters',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF9E9085),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Divider(height: 1, color: Color(0xFFF0EDE9)),
          ),
        ],
      ),
    );
  }

  Future<void> _openSession(BuildContext context) => showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      enableDrag: false,
      builder: (_) =>
          _TableSessionSheet(table: table, session: session, zone: zone));
}

// ─────────────────────────────────────────────────────────────────────────────
// RIGHT PANEL HELPERS
// ─────────────────────────────────────────────────────────────────────────────
class _RightCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _RightCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [
        BoxShadow(
          color: _kNavy.withValues(alpha: 0.07),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: [
              Icon(icon, size: 16, color: _kNavy),
              const SizedBox(width: 6),
              Text(
                title,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(padding: const EdgeInsets.all(14), child: child),
      ],
    ),
  );
}

class _StatusRow extends StatelessWidget {
  final String label, value;
  final Color color;
  const _StatusRow({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.plusJakartaSans(fontSize: 13, color: _kNavy),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// ZONE TAB BAR
// ─────────────────────────────────────────────────────────────────────────────
class _ZoneTabBar extends StatelessWidget {
  final List<BanZoneModel> zones;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final void Function(int oldIndex, int newIndex) onReorder;
  final ValueChanged<BanZoneModel> onEditZone;
  final VoidCallback onAddZone;

  const _ZoneTabBar({
    required this.zones,
    required this.selectedIndex,
    required this.onSelect,
    required this.onReorder,
    required this.onEditZone,
    required this.onAddZone,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: ReorderableListView(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              header: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _ZoneChip(
                  label: 'Tất cả',
                  iconCode: 0xe1b1,
                  color: _kNavy,
                  isSelected: selectedIndex == 0,
                  onTap: () => onSelect(0),
                  onLongPress: null,
                ),
              ),
              footer: Padding(
                padding: const EdgeInsets.only(left: 0),
                child: _ZoneChip(
                  label: 'Thêm khu',
                  iconCode: 0xe145,
                  color: AppColors.inkFaded,
                  isSelected: false,
                  onTap: onAddZone,
                  onLongPress: null,
                  isDashed: true,
                ),
              ),
              onReorder: onReorder,
              proxyDecorator: (child, index, animation) {
                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) {
                    final double animValue = Curves.easeInOut.transform(
                      animation.value,
                    );
                    final double elevation = lerpDouble(0, 6, animValue) ?? 0;
                    return Material(
                      elevation: elevation,
                      color: Colors.transparent,
                      shadowColor: Colors.black26,
                      borderRadius: BorderRadius.circular(20),
                      child: Transform.scale(scale: 1.05, child: child),
                    );
                  },
                  child: child,
                );
              },
              children: [
                for (int i = 0; i < zones.length; i++)
                  ReorderableDelayedDragStartListener(
                    key: ValueKey(zones[i].id),
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _ZoneChip(
                        label: zones[i].name,
                        iconCode: zones[i].iconCode,
                        color: Color(zones[i].colorValue),
                        isSelected: selectedIndex == i + 1,
                        onTap: () => onSelect(i + 1),
                        onDoubleTap: () => onEditZone(zones[i]),
                        onEdit: () => onEditZone(zones[i]),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Container(height: 1, color: const Color(0xFFEEEBE6)),
        ],
      ),
    );
  }
}

class _ZoneChip extends StatelessWidget {
  final String label;
  final int iconCode;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onEdit;
  final bool isDashed;

  const _ZoneChip({
    required this.label,
    required this.iconCode,
    required this.color,
    required this.isSelected,
    required this.onTap,
    this.onLongPress,
    this.onDoubleTap,
    this.onEdit,
    this.isDashed = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: onEdit != null
          ? '$label\n• Chạm lâu để di chuyển\n• Chạm đúp để sửa'
          : label,
      waitDuration: const Duration(milliseconds: 600),
      child: GestureDetector(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: isSelected ? color : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDashed
                  ? color.withValues(alpha: 0.4)
                  : isSelected
                  ? color
                  : color.withValues(alpha: 0.3),
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _zoneIconWidget(
iconCode,
                size: 16,
                color: isSelected ? Colors.white : color,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? Colors.white : color,
                ),
              ),
              if (isSelected && onEdit != null) ...[
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: onEdit,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.edit_rounded,
                      size: 12,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLE CARD (Grid mode)
// ─────────────────────────────────────────────────────────────────────────────
/// Mở sheet duyệt đơn QR; sau duyệt/từ chối thì làm mới danh sách bàn.
void _openQrReview(BuildContext context, WidgetRef ref, QrRequestModel req) {
  void refresh() {
    ref.invalidate(banZonesProvider);
    ref.invalidate(
      activeSessionsProvider,
    ); // thẻ bàn đổi sang "Có khách" ngay sau khi duyệt
    ref.invalidate(qrActivePipelineStreamProvider);
  }

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => QrOrderReviewSheet(
      request: req,
      onApproved: refresh,
      onRejected: refresh,
    ),
  ).then((_) => refresh());
}

/// Mở hàng chờ QR chung rồi duyệt đơn được chọn.
Future<void> _openQrQueue(BuildContext context, WidgetRef ref) async {
  final picked = await showModalBottomSheet<QrRequestModel>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const QrCounterQueueSheet(),
  );
  if (picked != null && context.mounted) _openQrReview(context, ref, picked);
}

/// Huy hiệu QR của bàn: 1 đơn thì mở thẳng, nhiều đơn thì mở hàng chờ.
void _openQrForTable(
  BuildContext context,
  WidgetRef ref,
  List<QrRequestModel> orders,
) {
  if (orders.length == 1) {
    _openQrReview(context, ref, orders.first);
  } else {
    _openQrQueue(context, ref);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHẾ ĐỘ TÍNH GIỜ — ô tóm tắt và thẻ bàn hàng ngang
// ─────────────────────────────────────────────────────────────────────────────

/// Số tiền vàng nổi khối: lớp dưới viền xanh đen đổ bóng (cứng lệch xuống + mềm), lớp trên chữ vàng.
/// Chủ Quán chọn 27/11 (viền trắng, viền vàng sẫm bị chê).
Widget _soVangNoi(String chu, double co, {Color mau = const Color(0xFFFFC94D)}) {
  TextStyle kieu({Paint? net, Color? mauChu, List<Shadow>? bong}) => GoogleFonts.plusJakartaSans(
    fontSize: co,
    height: 1.05,
    fontWeight: FontWeight.w800,
    color: mauChu,
    foreground: net,
    shadows: bong,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
  return Stack(
    children: [
      Text(
        chu,
        maxLines: 1,
        style: kieu(
          net: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = co * 0.12
            ..strokeJoin = StrokeJoin.round
            ..color = const Color(0xFF0A0926),
          bong: [
            Shadow(color: const Color(0xFF05041A), offset: Offset(0, co * 0.12)),
            Shadow(color: const Color(0xB3000000), offset: Offset(0, co * 0.24), blurRadius: co * 0.4),
          ],
        ),
      ),
      Text(chu, maxLines: 1, style: kieu(mauChu: mau)),
    ],
  );
}

/// Nền xanh đậm nổi khối dùng chung cho ô tóm tắt và thẻ bàn đang chơi.
BoxDecoration _nenXanhNoi(double bo) => BoxDecoration(
  gradient: const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0, 0.55, 1],
    colors: [Color(0xFF403BA3), Color(0xFF2A2679), Color(0xFF1E1B5E)],
  ),
  borderRadius: BorderRadius.circular(bo),
  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
  boxShadow: [
    const BoxShadow(color: Color(0xFF15134A), offset: Offset(0, 3)),
    BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 12, offset: const Offset(0, 8)),
    BoxShadow(color: _kNavy.withValues(alpha: 0.38), blurRadius: 24, spreadRadius: -8, offset: const Offset(0, 16)),
  ],
);

/// Ô tóm tắt đầu màn: số bàn đang chơi và tổng tiền giờ tạm tính của các bàn đang chạy.
class _TomTatTinhGio extends ConsumerWidget {
  final List<BanTableModel> ban;
  final Map<String, BanSessionModel> phien;
  final String danhXung;
  const _TomTatTinhGio({required this.ban, required this.phien, required this.danhXung});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moiMon = ref.watch(openSessionItemsProvider).value;
    final giaTheoMon = ref.watch(tinhGioGiaTheoMonProvider);
    final luc = ref.watch(tinhGioTickProvider).value ?? DateTime.now();
    final dsDat = ref.watch(tinhGioModuleActiveProvider)
        ? (ref.watch(datTruocGanDayProvider).value ?? const <DatTruoc>[])
        : const <DatTruoc>[];
    var soChoi = 0;
    var tienGio = 0.0;
    for (final t in ban) {
      final s = phien[t.id];
      if (s == null) continue;
      soChoi++;
      if (s.gioBatDau == null) continue;
      tienGio += tinhGioTamTinhBan(
        gioBatDauMs: s.gioBatDau!,
        giaMotGio: t.tinhGio ? giaTheoMon[t.giaGioProductId]?.sellPrice : null,
        mon: moiMon?[s.id] ?? const <BanSessionItemModel>[],
        luc: luc,
        khungDatDen: khungDatCuaPhien(dsDat, s.id, t.id),
        caiDat: giaGioCuaBan(ref, t.id),
        goiPhut: s.goiPhut,
        goiGia: s.goiGia,
      ).tienGio;
    }
    final nhan = GoogleFonts.plusJakartaSans(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: Colors.white.withValues(alpha: 0.88),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 14),
      decoration: _nenXanhNoi(20),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(
              flex: 10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Đang chơi', style: nhan),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '$soChoi',
                            style: GoogleFonts.plusJakartaSans(fontSize: 26, height: 1.05, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                          TextSpan(
                            text: ' / ${ban.length} $danhXung',
                            style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.85)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 14), color: Colors.white.withValues(alpha: 0.18)),
            Expanded(
              flex: 15,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tiền giờ đang chạy', style: nhan),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: _soVangNoi(fmtVnd(tienGio), 24),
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

/// Thẻ bàn hàng ngang của chế độ tính giờ. Có khách: nền xanh nổi, bên trái tên + giờ vào + khách, bên phải
/// đồng hồ đã chơi và tổng tạm tính. Trống: nền trắng, giá giờ và nút Mở bàn (chưa có giá thì nút Đặt giá).
class _TheBanTinhGio extends ConsumerWidget {
  final BanTableModel table;
  final BanSessionModel? session;
  final BanZoneModel zone;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  /// "bàn", "sân", "phòng" theo loại hình quán.
  final String danhXung;
  const _TheBanTinhGio({
    required this.danhXung,
    required this.table,
    required this.session,
    required this.zone,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = session;
    final moiMon = ref.watch(openSessionItemsProvider).value;
    final monPhien = s != null ? (moiMon?[s.id] ?? const <BanSessionItemModel>[]) : const <BanSessionItemModel>[];
    final monCon = monPhien.where((i) => i.kitchenStatus != 'huy').toList();
    final tongMon = monCon.fold<double>(0, (a, i) => a + i.subtotal);
    final soMon = monCon.where((i) => !i.laTienGio).fold<double>(0, (a, i) => a + i.quantity).toInt();
    final giaGio = table.tinhGio ? ref.watch(tinhGioGiaTheoMonProvider)[table.giaGioProductId] : null;
    final dsDat = ref.watch(tinhGioModuleActiveProvider)
        ? (ref.watch(datTruocGanDayProvider).value ?? const <DatTruoc>[])
        : const <DatTruoc>[];
    final gioVao = s?.gioBatDau != null ? DateTime.fromMillisecondsSinceEpoch(s!.gioBatDau!) : null;
    final luc = gioVao != null ? (ref.watch(tinhGioTickProvider).value ?? DateTime.now()) : DateTime.now();
    final tamTinh = gioVao != null
        ? tinhGioTamTinhBan(
            gioBatDauMs: s!.gioBatDau!,
            giaMotGio: giaGio?.sellPrice,
            mon: monPhien,
            luc: luc,
            khungDatDen: khungDatCuaPhien(dsDat, s.id, table.id),
            caiDat: giaGioCuaBan(ref, table.id),
            goiPhut: s.goiPhut,
            goiGia: s.goiGia,
          )
        : null;
    final chayLau = gioVao != null && luc.difference(gioVao) >= kTinhGioCanhBaoLau;
    final datKe = luotDatKeTiep(dsDat, table.id, DateTime.now());
    final hienDatKe = datKe != null && datKe.gioTu.difference(DateTime.now()) < const Duration(hours: 12);
    final treBep = s != null ? overdueUnsentItems(monCon, DateTime.now()) : const <BanSessionItemModel>[];
    if (treBep.isNotEmpty) _logUnsentOverdueOnce(table.label, s!.id, treBep);
    final qr = ref.watch(activeQrRequestsForTableProvider(table.id));

    Widget nhanNho(String chu, Color nen, Color mau, {IconData? icon, VoidCallback? bam}) {
      final o = Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: nen, borderRadius: BorderRadius.circular(999)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, size: 12, color: mau), const SizedBox(width: 3)],
            Text(chu, style: GoogleFonts.plusJakartaSans(fontSize: 11.5, fontWeight: FontWeight.w800, color: mau)),
          ],
        ),
      );
      return bam == null ? o : GestureDetector(behavior: HitTestBehavior.opaque, onTap: bam, child: o);
    }

    final nhan = <Widget>[
      if (qr.isNotEmpty)
        nhanNho('QR (${qr.length})', Colors.amber, Colors.black,
            icon: Icons.bolt_rounded, bam: () => _openQrForTable(context, ref, qr)),
      if (treBep.isNotEmpty)
        nhanNho('${treBep.length} món chưa gửi', const Color(0xFFFFE4E4), const Color(0xFFB42318)),
      if (chayLau)
        nhanNho('Quá ${kTinhGioCanhBaoLau.inHours} giờ', const Color(0xFFFFE4E4), const Color(0xFFB42318),
            icon: Icons.warning_amber_rounded),
      // Gói giờ (đợt 7): "gói còn 25'" / "hết gói, lố 8'"
      if (goiNganChu(s?.goiPhut, gioVao, luc) case final g?)
        g.startsWith('hết')
            ? nhanNho(g, const Color(0xFFFFE4E4), const Color(0xFFB42318), icon: Icons.timer_off_rounded)
            : nhanNho(g, const Color(0xFFDDF5F1), const Color(0xFF0F766E), icon: Icons.timer_outlined),
    ];
    Widget dongTen(Color mau, {Widget? sau}) => Row(
      children: [
        Flexible(
          child: Text(
            table.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(fontSize: 19, fontWeight: FontWeight.w800, color: mau),
          ),
        ),
        if (sau != null) ...[const SizedBox(width: 8), sau],
        if (nhan.isNotEmpty) ...[
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(children: [for (final n in nhan) Padding(padding: const EdgeInsets.only(right: 4), child: n)]),
            ),
          ),
        ],
      ],
    );
    Widget? dongDat(Color mau) => hienDatKe
        ? Text(
            'Đặt ${gioPhut(datKe.gioTu)} • ${datKe.tenKhach}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w700, color: mau),
          )
        : null;

    final Widget the;
    if (s != null) {
      final vao = gioVao != null ? 'Vào ${tinhGioGioVao(gioVao, luc)}' : null;
      final phu = [
        if (vao != null) vao,
        if (tamTinh?.daHuy ?? false) 'đã bỏ tiền giờ' else if (tamTinh?.theoKhungDat ?? false) 'tính đủ khung đặt',
        '${s.guestCount}\u00A0khách', // không để "2" một dòng, "khách" một dòng
      ].join(' • ');
      // Người mở bàn: theo mã nhân viên của phiên; chưa tra được thì lấy người gọi món đầu tiên.
      final nguoiMo = ref.watch(tenNhanVienTheoMaProvider).value?[s.waiterId] ??
          monCon.map((i) => i.addedBy).firstWhere(
                (n) => n != null && n.isNotEmpty && n != 'Tính giờ',
                orElse: () => null,
              );
      final mo = Colors.white.withValues(alpha: 0.86);
      final dongNguoiMon = Row(
        children: [
          Icon(Icons.person_outline_rounded, size: 15, color: mo),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              nguoiMo ?? 'Không rõ',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(fontSize: 12.5, fontWeight: FontWeight.w700, color: mo),
            ),
          ),
          const SizedBox(width: 10),
          Icon(Icons.restaurant_menu_rounded, size: 14, color: mo),
          const SizedBox(width: 3),
          Text(
            soMon > 0 ? '$soMon\u00A0món' : 'Chưa gọi món',
            style: GoogleFonts.plusJakartaSans(fontSize: 12.5, fontWeight: FontWeight.w700, color: mo),
          ),
        ],
      );
      final dat = dongDat(const Color(0xFFFFC94D));
      the = Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
        decoration: _nenXanhNoi(18),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  dongTen(Colors.white),
                  const SizedBox(height: 4),
                  Text(
                    phu,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(fontSize: 12.5, fontWeight: FontWeight.w600, color: mo),
                  ),
                  const SizedBox(height: 2),
                  dongNguoiMon,
                  if (dat != null) dat,
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  gioVao != null ? 'Đã chơi' : 'Tạm tính',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
                if (gioVao != null)
                  Text(
                    tinhGioDongHo(gioVao, luc),
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 27,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                const SizedBox(height: 2),
                _soVangNoi(fmtVnd(tamTinh?.tong ?? tongMon), gioVao != null ? 17 : 22),
              ],
            ),
          ],
        ),
      );
    } else {
      final dat = dongDat(_kOrange);
      final coGia = table.tinhGio;
      the = Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE6DDD0), width: 1.5),
          boxShadow: [BoxShadow(color: _kNavy.withValues(alpha: 0.05), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  dongTen(
                    _kNavy,
                    sau: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(color: _kGreen, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Trống',
                          style: GoogleFonts.plusJakartaSans(fontSize: 12, fontWeight: FontWeight.w700, color: const Color(0xFF15803D)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text.rich(
                    coGia && giaGio != null
                        ? TextSpan(
                            children: [
                              TextSpan(
                                // khung giá (đợt 1): giá đang áp lúc này
                                text: fmtVnd(tinhGioGiaLuc(DateTime.now(), giaGio.sellPrice, giaGioCuaBan(ref, table.id))),
                                style: const TextStyle(fontWeight: FontWeight.w800, color: _kNavy),
                              ),
                              TextSpan(
                                text: '/giờ${giaGioCuaBan(ref, table.id).khung.isNotEmpty ? ' (theo khung)' : ''}'
                                    ' • ${table.seats} chỗ',
                              ),
                            ],
                          )
                        : TextSpan(
                            text: coGia ? '${table.seats} chỗ' : 'Chưa đặt giá giờ',
                            style: coGia ? null : const TextStyle(color: Color(0xFFC2410C), fontWeight: FontWeight.w700),
                          ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(fontSize: 13, fontWeight: FontWeight.w600, color: const Color(0xFF5E5A7A)),
                  ),
                  if (dat != null) dat,
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: onTap,
              icon: Icon(coGia ? Icons.play_arrow_rounded : Icons.sell_outlined, size: 18),
              label: Text(coGia ? 'Mở $danhXung' : 'Đặt giá'),
              style: FilledButton.styleFrom(
                backgroundColor: _kNavy,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                textStyle: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
    }
    return _PulsingTableBorder(
      isPulsing: qr.isNotEmpty,
      borderRadius: BorderRadius.circular(18),
      child: GestureDetector(onTap: onTap, onLongPress: onLongPress, child: the),
    );
  }
}

class _TableCard extends ConsumerWidget {
  final BanTableModel table;
  final BanSessionModel? session;
  final BanZoneModel zone;
  final String cardSize; // 'to' | 'vua' | 'nho'
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  /// Chế độ tính giờ: bàn chưa có giá thì ghi rõ trên thẻ.
  final bool nhacDatGia;

  const _TableCard({
    required this.table,
    required this.session,
    required this.zone,
    required this.cardSize,
    required this.onTap,
    required this.onLongPress,
    this.nhacDatGia = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOccupied = session != null;
    final zoneColor = Color(zone.colorValue);

    final allItems = ref.watch(openSessionItemsProvider).value;
    final sessionItems =
        isOccupied && allItems != null ? allItems[session!.id] : null;
    final activeItems =
        sessionItems?.where((i) => i.kitchenStatus != 'huy') ??
        const <BanSessionItemModel>[];
    final totalAmount = activeItems.fold<double>(
      0,
      (sum, item) => sum + item.subtotal,
    );
    final totalQty = activeItems
        .where((i) => !i.laTienGio)
        .fold<double>(0, (sum, item) => sum + item.quantity)
        .toInt();
    // Bàn tính giờ: đồng hồ + tiền giờ tạm tính tới lúc này. Số thật do máy chủ chốt lúc tính tiền.
    final giaGioMon = table.tinhGio
        ? ref.watch(tinhGioGiaTheoMonProvider)[table.giaGioProductId]
        : null;
    // Lượt đặt trước của quán (chỉ đọc khi quán bật module Tính giờ).
    final dsDat = ref.watch(tinhGioModuleActiveProvider)
        ? (ref.watch(datTruocGanDayProvider).value ?? const <DatTruoc>[])
        : const <DatTruoc>[];
    final gioVao = isOccupied && session!.gioBatDau != null
        ? DateTime.fromMillisecondsSinceEpoch(session!.gioBatDau!)
        : null;
    final luc = gioVao != null ? (ref.watch(tinhGioTickProvider).value ?? DateTime.now()) : DateTime.now();
    final tamTinh = gioVao != null
        ? tinhGioTamTinhBan(
            gioBatDauMs: session!.gioBatDau!,
            giaMotGio: giaGioMon?.sellPrice,
            mon: sessionItems ?? const <BanSessionItemModel>[],
            luc: luc,
            khungDatDen: khungDatCuaPhien(dsDat, session!.id, table.id),
            caiDat: giaGioCuaBan(ref, table.id),
            goiPhut: session!.goiPhut,
            goiGia: session!.goiGia,
          )
        : null;
    final chayLau = gioVao != null && luc.difference(gioVao) >= kTinhGioCanhBaoLau;
    final tongHien = tamTinh?.tong ?? totalAmount;
    // Lượt đặt trước kế tiếp của bàn (trong 12 giờ tới).
    final datKe = luotDatKeTiep(dsDat, table.id, DateTime.now());
    final hienDatKe = datKe != null && datKe.gioTu.difference(DateTime.now()) < const Duration(hours: 12);
    final waiters = activeItems
        .where((i) => !i.laTienGio)
        .map((i) => i.addedBy)
        .where((name) => name != null && name.isNotEmpty)
        .toSet()
        .join(', ');
    // Món chưa gửi bếp quá 3 phút -> huy hiệu đỏ trên thẻ bàn + ghi log (một lần mỗi đợt).
    final overdueUnsent = isOccupied
        ? overdueUnsentItems(activeItems, DateTime.now())
        : const <BanSessionItemModel>[];
    if (overdueUnsent.isNotEmpty) {
      _logUnsentOverdueOnce(table.label, session!.id, overdueUnsent);
    }

    // QR Calling check for this table (chỉ hiển thị khi đơn đã được gán assignedTableId)
    final activeForTable = ref.watch(
      activeQrRequestsForTableProvider(table.id),
    );
    final hasPendingQr = activeForTable.isNotEmpty;

    // Kích thước động theo cardSize
    final double paddingVal = cardSize == 'nho'
        ? 8.0
        : cardSize == 'vua'
        ? 11.0
        : 14.0;
    final double iconSizeVal = cardSize == 'nho'
        ? 16.0
        : cardSize == 'vua'
        ? 20.0
        : 24.0;
    final double statusFontSize = cardSize == 'nho'
        ? 9.0
        : cardSize == 'vua'
        ? 10.0
        : 11.0;
    final double labelFontSize = cardSize == 'nho'
        ? 15.0
        : cardSize == 'vua'
        ? 18.5
        : 22.0;
    final double infoFontSize = cardSize == 'nho'
        ? 10.5
        : cardSize == 'vua'
        ? 11.5
        : 13.0;
    final double amountFontSize = cardSize == 'nho'
        ? 13.0
        : cardSize == 'vua'
        ? 15.5
        : 18.0;

    final borderRadiusVal = BorderRadius.circular(cardSize == 'nho' ? 12 : 16);

    return _PulsingTableBorder(
      isPulsing: hasPendingQr,
      borderRadius: borderRadiusVal,
      child: GestureDetector(
        onTap: onTap, // đơn QR không chặn việc mở bàn

        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: isOccupied ? zoneColor : Colors.white,
            borderRadius: borderRadiusVal,
            border: Border.all(
              color: isOccupied ? zoneColor : zoneColor.withValues(alpha: 0.3),
              width: isOccupied ? 0 : 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: isOccupied
                    ? zoneColor.withValues(alpha: 0.3)
                    : Colors.black.withValues(alpha: 0.05),
                blurRadius: isOccupied ? 12 : 6,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.all(paddingVal),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _zoneIconWidget(
zone.iconCode,
                      size: iconSizeVal,
                      color: isOccupied
                          ? Colors.white.withValues(alpha: 0.8)
                          : Color(zone.colorValue),
                    ),
                    if (hasPendingQr)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            _openQrForTable(context, ref, activeForTable),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.amber,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.bolt_rounded,
                                size: 12,
                                color: Colors.black,
                              ),
                              Text(
                                'QR (${activeForTable.length})',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: statusFontSize,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.black,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: cardSize == 'nho'
                                ? 6
                                : cardSize == 'vua'
                                ? 8
                                : 10,
                            vertical: cardSize == 'nho'
                                ? 2
                                : cardSize == 'vua'
                                ? 3
                                : 4,
                          ),
                          decoration: BoxDecoration(
                            color: isOccupied
                                ? Colors.white.withValues(alpha: 0.2)
                                : _kGreen.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(
                              cardSize == 'nho' ? 6 : 8,
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              isOccupied ? '● Có khách' : '○ Trống',
                              maxLines: 1,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: statusFontSize,
                                fontWeight: FontWeight.w600,
                                color: isOccupied ? Colors.white : _kGreen,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.bottomLeft,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          table.label,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: labelFontSize,
                            fontWeight: FontWeight.w900,
                            color: isOccupied ? Colors.white : _kNavy,
                          ),
                        ),
                        SizedBox(height: cardSize == 'nho' ? 0 : 2),
                        if (isOccupied) ...[
                          Text(
                            '${session!.guestCount} khách • $totalQty món',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: infoFontSize,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.9),
                            ),
                          ),
                          if (waiters.isNotEmpty && cardSize != 'nho') ...[
                            const SizedBox(height: 1),
                            Text(
                              'NV: $waiters',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: infoFontSize - 1.5,
                                fontWeight: FontWeight.w400,
                                color: Colors.white.withValues(alpha: 0.75),
                              ),
                            ),
                          ],
                          if (tamTinh != null) ...[
                            SizedBox(height: cardSize == 'nho' ? 2 : 4),
                            // Đồng hồ đã chơi (giờ:phút) chạy theo nhịp 20 giây; quá 6 giờ thì nền trắng chữ đỏ.
                            Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: chayLau ? 6 : 0,
                                vertical: chayLau ? 1 : 0,
                              ),
                              decoration: chayLau
                                  ? BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(6),
                                    )
                                  : null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    chayLau ? Icons.warning_amber_rounded : Icons.timer_rounded,
                                    size: amountFontSize,
                                    color: chayLau ? _kRed : Colors.white,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    tinhGioDongHo(gioVao!, luc),
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: amountFontSize,
                                      fontWeight: FontWeight.w900,
                                      color: chayLau ? _kRed : Colors.white,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              tamTinh.daHuy
                                  ? 'Vào ${tinhGioGioVao(gioVao, luc)} • đã bỏ tiền giờ'
                                  : tamTinh.theoKhungDat
                                  ? 'Vào ${tinhGioGioVao(gioVao, luc)} • khung đặt ${fmtVnd(tamTinh.tienGio)}'
                                  : 'Vào ${tinhGioGioVao(gioVao, luc)} • giờ ${fmtVnd(tamTinh.tienGio)}'
                                      '${[goiNganChu(session?.goiPhut, gioVao, luc)].nonNulls.map((g) => ' • $g').join()}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: infoFontSize,
                                fontWeight: FontWeight.w700,
                                color: Colors.white.withValues(alpha: 0.95),
                              ),
                            ),
                          ],
                        ] else
                          Text(
                            giaGioMon != null
                                ? '${table.seats} chỗ • ${fmtVnd(giaGioMon.sellPrice)}/giờ'
                                : nhacDatGia && !table.tinhGio
                                ? 'Chưa đặt giá giờ'
                                : '${table.seats} chỗ',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: infoFontSize,
                              fontWeight: FontWeight.w500,
                              color: _kNavy.withValues(alpha: 0.55),
                            ),
                          ),
                        if (hienDatKe)
                          Text(
                            'Đặt ${gioPhut(datKe.gioTu)} • ${datKe.tenKhach}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: infoFontSize,
                              fontWeight: FontWeight.w700,
                              color: isOccupied ? Colors.white : _kOrange,
                            ),
                          ),
                        if (isOccupied && tongHien > 0) ...[
                          SizedBox(height: cardSize == 'nho' ? 2 : 6),
                          Text(
                            fmtVnd(tongHien),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: amountFontSize,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ],
                        if (overdueUnsent.isNotEmpty) ...[
                          SizedBox(height: cardSize == 'nho' ? 2 : 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '⚠ ${overdueUnsent.length} món chưa gửi bếp',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: infoFontSize - 1,
                                fontWeight: FontWeight.w800,
                                color: _kRed,
                              ),
                            ),
                          ),
                        ],
                      ],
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

  // Dùng fmtVnd() từ money_formatter.dart
}

// ─────────────────────────────────────────────────────────────────────────────
// EMPTY STATE
// ─────────────────────────────────────────────────────────────────────────────
class _EmptyState extends StatelessWidget {
  final VoidCallback onAddZone;
  final VoidCallback onAddTable;
  final bool cheDoTinhGio;
  const _EmptyState({required this.onAddZone, required this.onAddTable, this.cheDoTinhGio = false});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (cheDoTinhGio)
              const NganhCumIcon(size: 48, color: _kNavy)
            else
              const Text('🪑', style: TextStyle(fontSize: 64)),
            const SizedBox(height: 16),
            Text(
              'Bắt đầu thiết lập',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: _kNavy,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              cheDoTinhGio
                  ? 'Thêm khu (Bi da, Sân cầu lông, Phòng hát...), thêm bàn hoặc sân vào khu, '
                        'rồi chạm vào để đặt giá giờ.\nBàn đã có sẵn ở màn Bàn: giữ lâu vào bàn, chọn "Đặt giá giờ".'
                  : 'Thêm khu vực (Trong nhà, Ngoài trời...)\nRồi thêm bàn vào từng khu',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                height: 1.6,
                color: _kNavy.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onAddTable,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kNavy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  'Bắt đầu thiết lập ngay',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// OPEN TABLE SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _OpenTableSheet extends StatefulWidget {
  final BanTableModel table;
  final BanZoneModel zone;
  final Future<BanSessionModel> Function(int count) onOpen;
  const _OpenTableSheet({
    required this.table,
    required this.zone,
    required this.onOpen,
  });

  @override
  State<_OpenTableSheet> createState() => _OpenTableSheetState();
}

class _OpenTableSheetState extends State<_OpenTableSheet> {
  int _count = 1;
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    final zoneColor = Color(widget.zone.colorValue);
    return PopScope(
      canPop: !_isLoading,
      child: Stack(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            decoration: BoxDecoration(
              color: _kCream,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: zoneColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _zoneIconWidget(
widget.zone.iconCode,
                        size: 20,
                        color: zoneColor,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${widget.zone.name} · ${widget.table.label}',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: zoneColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Số khách',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    color: _kNavy.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _CounterButton(
                      icon: Icons.remove_rounded,
                      onTap: _isLoading
                          ? () {}
                          : () {
                              if (_count > 1) setState(() => _count--);
                            },
                    ),
                    SizedBox(
                      width: 80,
                      child: Text(
                        '$_count',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                        ),
                      ),
                    ),
                    _CounterButton(
                      icon: Icons.add_rounded,
                      onTap: _isLoading
                          ? () {}
                          : () {
                              setState(() => _count++);
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Sức chứa tiêu chuẩn: ${widget.table.seats} người (Có thể thêm ghế)',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: _kNavy.withValues(alpha: 0.4),
                  ),
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton(
                      onPressed: _isLoading
                          ? null
                          : () async {
                              setState(() => _isLoading = true);
                              try {
                                final session = await widget.onOpen(_count);
                                if (mounted) {
                                  Navigator.pop(context, session);
                                }
                              } catch (e, st) {
                                AppLogger.error(
                                  'ban_screen',
                                  'Mở bàn thất bại: $e',
                                  e,
                                  st,
                                );
                                if (mounted) {
                                  setState(() => _isLoading = false);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Mở bàn thất bại. Hãy chụp lại báo chủ app.',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      backgroundColor: _kRed,
                                      behavior: SnackBarBehavior.floating,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: zoneColor,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: zoneColor.withValues(
                          alpha: 0.6,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        elevation: 0,
                      ),
                      child: _isLoading
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Colors.white,
                                ),
                              ),
                            )
                          : Text(
                              'Mở bàn',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
          if (_isLoading)
            Positioned.fill(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Đang mở bàn...',
                        style: GoogleFonts.plusJakartaSans(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CounterButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CounterButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: _kNavy.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(icon, color: _kNavy, size: 22),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLE SESSION SHEET
// ─────────────────────────────────────────────────────────────────────────────
/// Món vừa bấm Thêm, đang lưu nền lên máy chủ (hoặc lưu lỗi → Thử lại).
class _PendingAddsBox extends StatelessWidget {
  final List<PendingItemAdd> batches;
  final VoidCallback onRetry;
  const _PendingAddsBox({required this.batches, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final failed = batches.any((b) => b.error != null);
    final color = failed ? Colors.red.shade700 : _kNavy.withValues(alpha: 0.6);
    final names = [
      for (final b in batches)
        for (final r in b.rows)
          '${r['product_name']} x${(r['quantity'] as num).toStringAsFixed(0)}',
    ].join(', ');
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: failed ? Colors.red.shade50 : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          if (failed)
            Icon(Icons.cloud_off_rounded, size: 18, color: color)
          else
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              failed ? 'Chưa lưu được (mất mạng): $names' : 'Đang lưu: $names',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
          if (failed)
            TextButton(onPressed: onRetry, child: const Text('Thử lại')),
        ],
      ),
    );
  }
}

class _TableSessionSheet extends ConsumerStatefulWidget {
  final BanTableModel table;
  final BanSessionModel session;
  final BanZoneModel zone;
  final bool autoOpenOrder; // A1: tự mở gọi món sau khi mở bàn

  const _TableSessionSheet({
    required this.table,
    required this.session,
    required this.zone,
    this.autoOpenOrder = false,
  });

  @override
  ConsumerState<_TableSessionSheet> createState() => _TableSessionSheetState();
}

class _TableSessionSheetState extends ConsumerState<_TableSessionSheet> {
  bool _isCancelling = false;
  // Bàn đã thanh toán: giữ danh sách món cuối, ngừng hỏi máy chủ (Bò Đen 30/10: màn
  // "Thanh toán thành công" để mở qua đêm, app hỏi món Bàn 6 suốt 3 tiếng).
  List<BanSessionItemModel>? _settledItems;
  final _settlementOpManager = SettlementOperationManager();
  // Map lưu TextEditingController theo item.id — tránh tạo mới mỗi build
  final Map<String, TextEditingController> _noteControllers = {};
  final Map<String, FocusNode> _noteFocusNodes = {};

  BanRepository get _banRepo => ref.read(banRepositoryProvider);

  @override
  void initState() {
    super.initState();
    BanRepository.pendingAdds.addListener(_onPendingAdds);
    // A1: Tự động mở gỌd món sau khi mở bàn lần đầu
    if (widget.autoOpenOrder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addItems();
      });
    }
  }

  int _pendingCount = 0;

  /// Món lưu nền xong → tải lại danh sách (món hiện thật thay dòng "Đang lưu").
  void _onPendingAdds() {
    if (!mounted) return;
    final n = BanRepository.pendingFor(widget.session.id).length;
    if (n < _pendingCount) ref.invalidate(sessionItemsProvider(widget.session.id));
    _pendingCount = n;
    setState(() {});
  }

  /// Chờ món lưu nền xong trước khi gửi bếp / thanh toán / chuyển / gộp / huỷ bàn.
  /// false = còn món chưa lưu được (đã báo người dùng), không làm tiếp.
  Future<bool> _awaitPendingAdds({bool invalidateAfter = true}) async {
    if (BanRepository.pendingFor(widget.session.id).isEmpty) return true;
    try {
      await _banRepo.waitPendingAdds(widget.session.id);
      if (invalidateAfter && mounted) {
        ref.invalidate(sessionItemsProvider(widget.session.id));
      }
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Còn món chưa lưu được (mất mạng). Bấm "Thử lại" ở danh sách món.'),
          backgroundColor: Colors.red.shade700,
          behavior: SnackBarBehavior.floating,
        ));
      }
      return false;
    }
  }

  @override
  void dispose() {
    BanRepository.pendingAdds.removeListener(_onPendingAdds);
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    for (final fn in _noteFocusNodes.values) {
      fn.dispose();
    }
    super.dispose();
  }

  void _printInterimBill(
    double total,
    List<BanSessionItemModel> activeItems,
  ) async {
    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) return;

      final settings = ref.read(printerSettingsProvider);

      final session = ref.read(sessionProvider);
      final billData = BillData(
        shopName: info['store_name'] ?? 'Quán Nhỏ',
        shopAddress: info['address'],
        shopPhone: info['phone'],
        orderNumber: 'TẠM TÍNH',
        createdAt: DateTime.now(),
        tableName: widget.table.label,
        items: activeItems
            .map(
              (i) => BillItem(
                name: i.productName,
                qty: i.quantity.toInt(),
                price: i.price,
                note: i.note,
                extras: billItemExtras(i.modifiersJson, lineQty: i.quantity),
              ),
            )
            .toList(),
        subtotal: total,
        discount: 0,
        total: total,
        paymentMethod: 'cash',
        type: BillType.receipt,
        waiterName: _resolveWaiterName(activeItems, session?.displayName),
      );

      await StationPrinterDispatcher.printBill(
        billData,
        settings,
        onlyReceipt: true,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã gửi lệnh in tạm tính'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('ban_screen', 'In tạm tính thất bại: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'In tạm tính thất bại. Hãy chụp lại báo chủ app.',
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // Dùng fmtVnd() từ money_formatter.dart

  Future<void> _addItems() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _AddItemsSheet(sessionId: widget.session.id),
    );
  }

  /// Trạng thái bếp mới nhất của món trên máy chủ; null = không đọc được (đã báo lỗi) hoặc món đã mất.
  Future<String?> _freshKitchenStatus(BanSessionItemModel item) async {
    try {
      final row = await Supabase.instance.client
          .from('ban_session_items')
          .select('kitchen_status')
          .eq('id', item.id)
          .maybeSingle();
      if (row == null) {
        ref.invalidate(sessionItemsProvider(widget.session.id));
        return null;
      }
      return (row['kitchen_status'] as String?) ?? 'chua_gui';
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Đọc trạng thái món lỗi: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Mất kết nối, chưa sửa được món. Thử lại.'),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating));
      }
      return null;
    }
  }

  Future<void> _removeItem(BanSessionItemModel item) async {
    final fresh = await _freshKitchenStatus(item);
    if (fresh == null) return;
    if (fresh != item.kitchenStatus) {
      ref.invalidate(sessionItemsProvider(widget.session.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Món vừa đổi trạng thái (đã gửi bếp). Đã tải lại — thao tác lại nếu cần.'),
            behavior: SnackBarBehavior.floating));
      }
      return;
    }
    final status = item.kitchenStatus;

    // Món chưa gửi bếp → xoá bình thường
    if (status == 'chua_gui') {
      // Món gộp nhiều dòng (vd. thêm 2 lần): xoá cả nhóm, không chỉ dòng đại diện.
      await Supabase.instance.client
          .from('ban_session_items')
          .delete()
          .inFilter('id', _noteGroupIds[item.id] ?? [item.id])
          .eq('kitchen_status', 'chua_gui');
      AppLogger.action(
        'remove_item',
        'Xóa món chưa gửi bếp',
        table: widget.table.label,
        sessionId: widget.session.id,
        total: item.subtotal,
        extra: {'item': item.productName, 'qty': item.quantity},
      );
      ref.invalidate(sessionItemsProvider(widget.session.id));
      HapticFeedback.lightImpact();
      return;
    }

    // Món đã gửi / đang làm / đã xong → confirm dialog có lý do bắt buộc
    final label = status == 'xong'
        ? '⚠️ Món này bếp đã làm xong!'
        : (status == 'dang_lam'
              ? '⚠️ Bếp đang làm món này!'
              : '📋 Món đã gửi bếp');
    final showWastageOption = status == 'dang_lam' || status == 'xong';
    String? selectedReason;
    // Bếp chưa làm (chỉ "đã gửi") thì không hao hụt nguyên liệu; công tắc chỉ hiện khi đang làm/xong.
    bool deductAsLoss = showWastageOption;

    final confirm = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            'Huỷ món?',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label\nBếp sẽ thấy thông báo huỷ.',
                style: GoogleFonts.plusJakartaSans(height: 1.5, fontSize: 14),
              ),
              const SizedBox(height: 14),
              Text(
                'Lý do huỷ *',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 6),
              for (final r in [
                'Khách đổi ý',
                'Nhân viên nhập nhầm',
                'Hết món',
                'Khác',
              ])
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r, style: GoogleFonts.plusJakartaSans(fontSize: 13)),
                  value: r,
                  groupValue: selectedReason,
                  onChanged: (v) => setS(() => selectedReason = v),
                  activeColor: _kOrange,
                ),
              if (showWastageOption) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Checkbox(
                        value: deductAsLoss,
                        activeColor: _kOrange,
                        onChanged: (val) =>
                            setS(() => deductAsLoss = val ?? true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Trừ kho nguyên liệu (hao hụt)',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _kNavy,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Không', style: GoogleFonts.plusJakartaSans(color: _kNavy)),
            ),
            TextButton(
              onPressed: selectedReason == null
                  ? null
                  : () => Navigator.pop(ctx, {
                      'reason': selectedReason,
                      'deductAsLoss': deductAsLoss,
                    }),
              child: Text(
                'Huỷ món',
                style: GoogleFonts.plusJakartaSans(
                  color: selectedReason == null ? Colors.grey : _kRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (confirm == null) return;
    final reason = confirm['reason'] as String;
    final finalDeduct = confirm['deductAsLoss'] as bool? ?? false;

    // Phê duyệt Quản lý khi huỷ món đã gửi bếp
    final approval = await _verifyManagerApproval();
    if (approval == null) return;

    await _executeCancelItem(
      item,
      reason,
      approvedBy: approval,
      deductAsLoss: finalDeduct,
    );
  }

  /// Trừ kho nguyên liệu/sản phẩm thô dưới dạng hao hụt (loss)
  Future<void> _deductStockForWastage({
    required String productId,
    required String productName,
    required double quantity,
    required String reason,
    required String tableLabel,
    required String sessionId,
  }) async {
    try {
      final storeInfo = await StoreAuthService.getStoreInfo();
      final storeId = storeInfo['store_id'] as String?;
      if (storeId == null) return;

      final now = DateTime.now().toUtc().toIso8601String();
      final khoProRepo = ref.read(khoProRepositoryProvider);
      final productRepo = ref.read(productRepositoryProvider);
      final sb = Supabase.instance.client;

      Map<String, RecipeModel> recipeByPosId = {};
      try {
        final allRecipes = await khoProRepo.fetchRecipes();
        recipeByPosId = {
          for (final r in allRecipes)
            if (r.posProductId != null) r.posProductId!: r,
        };
      } catch (e) {
        debugPrint('[Wastage] fetchRecipes err: $e');
      }

      final recipe = recipeByPosId[productId];
      if (recipe != null && recipe.ingredients.isNotEmpty) {
        try {
          await khoProRepo.deductIngredients(
            recipe: recipe,
            quantity: quantity,
            reason: 'loss',
            note:
                'Hao hụt hủy món: "$productName" x ${quantity.toStringAsFixed(0)} tại Bàn "$tableLabel" (Lý do: $reason)',
            referenceId: sessionId,
          );
          debugPrint('[Wastage] ✅ deductIngredients loss success');
        } catch (e) {
          debugPrint('[Wastage] ❌ deductIngredients loss err: $e');
        }
      } else {
        try {
          await productRepo.updateStockQty(productId, -quantity);
          await sb.from('stock_movements').insert({
            'id': const Uuid().v4(),
            'store_id': storeId,
            'product_id': productId,
            'delta': double.parse((-quantity).toStringAsFixed(3)),
            'reason': 'loss',
            'note':
                'Hao hụt hủy món: "$productName" tại Bàn "$tableLabel" (Lý do: $reason)',
            'created_at': now,
            'reference_id': sessionId,
          });
          debugPrint('[Wastage] ✅ stock thô loss success');
        } catch (e) {
          debugPrint('[Wastage] ❌ stock thô loss err: $e');
        }
      }
    } catch (e) {
      debugPrint('[Wastage] General error in _deductStockForWastage: $e');
    }
  }

  /// Thực thi huỷ món (soft delete) — dùng chung cho _removeItem và _updateItemQty
  /// Không hiện dialog — reason đã được lấy từ dialog gọi trước
  Future<void> _executeCancelItem(
    BanSessionItemModel item,
    String reason, {
    required Map<String, String> approvedBy,
    bool deductAsLoss = false,
  }) async {
    final sb = Supabase.instance.client;
    // 1. Soft delete: đánh dấu 'huy' (KHÔNG hard delete để tránh FK violation)
    await sb
        .from('ban_session_items')
        .update({'kitchen_status': 'huy'})
        .eq('id', item.id);
    // 2. Đánh dấu kitchen_ticket_items done=true
    await sb
        .from('kitchen_ticket_items')
        .update({'done': true})
        .eq('session_item_id', item.id);
    // 3. Cancel ticket nếu toàn bộ items đều done
    try {
      final ticketRows = await sb
          .from('kitchen_ticket_items')
          .select('ticket_id')
          .eq('session_item_id', item.id);
      for (final row in ticketRows) {
        final ticketId = row['ticket_id'] as String?;
        if (ticketId == null) continue;
        final remaining = await sb
            .from('kitchen_ticket_items')
            .select('id')
            .eq('ticket_id', ticketId)
            .eq('done', false);
        // Phiếu còn món: bếp tự cập nhật qua thay đổi của kitchen_ticket_items (realtime + 10 giây).
        // Trước đây còn "chạm" cột order_note — cột này không có trên máy chủ nên luôn báo lỗi ngầm.
        if (remaining.isEmpty) {
          await sb
              .from('kitchen_tickets')
              .update({
                'status': 'huy',
                'done_at': DateTime.now().toUtc().toIso8601String(),
              })
              .eq('id', ticketId)
              .inFilter('status', ['cho', 'dang_lam']);
        }
      }
    } catch (e) {
      debugPrint('[Ban] _executeCancelItem ticket err: $e');
    }

    // ─── Nếu chọn trừ kho hao hụt: thực hiện trừ kho ─────────────────────────
    if (deductAsLoss) {
      await _deductStockForWastage(
        productId: item.productId,
        productName: item.productName,
        quantity: item.quantity,
        reason: reason,
        tableLabel: widget.table.label,
        sessionId: widget.session.id,
      );
    }

    // 4. Ghi void log → bếp thấy banner thông báo
    try {
      final storeInfo = await StoreAuthService.getStoreInfo();
      final storeId = storeInfo['store_id'] as String?;
      final staffName =
          storeInfo['display_name'] as String? ??
          storeInfo['email'] as String? ??
          'Nhân viên';
      if (storeId != null) {
        await sb.from('ban_session_void_logs').insert({
          'store_id': storeId,
          'session_id': widget.session.id,
          'table_label': widget.table.label,
          'product_name': item.productName,
          'action': 'cancel',
          'old_qty': item.quantity,
          'new_qty': 0,
          'reason': reason,
          'staff_name': staffName,
        });
        debugPrint('[Ban] ✅ void log CANCEL inserted');
      }
    } catch (e) {
      debugPrint('[Ban] void log err: $e');
    }

    // 5. Ghi nhận lịch sử kiểm toán huỷ món vào void_audit_logs
    try {
      final session = ref.read(sessionProvider);
      await _banRepo.logVoidEvent(
        voidType: 'void_item',
        referenceId: item.id,
        label: '${widget.table.label} (Món: ${item.productName})',
        requestedByUserId: session?.userId ?? '',
        requestedByName: session?.displayName ?? 'Nhân viên',
        approvedByUserId: approvedBy['id'] ?? '',
        approvedByName: approvedBy['name'] ?? 'Quản lý',
        reason: reason,
        amount: item.subtotal,
        details: [
          {
            'product_name': item.productName,
            'quantity': item.quantity,
            'subtotal': item.subtotal,
            'deducted_as_loss': deductAsLoss,
          },
        ],
      );
      debugPrint('[Ban] ✅ void audit log CANCEL_ITEM inserted');
    } catch (e) {
      debugPrint('[Ban] void_audit_logs void_item err: $e');
    }

    HapticFeedback.mediumImpact();
    ref.invalidate(sessionItemsProvider(widget.session.id));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '❌ Đã huỷ "${item.productName}" — bếp đã được thông báo',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: _kRed,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
  }

  Future<void> _updateItemQty(BanSessionItemModel item, int newQty) async {
    debugPrint(
      '[BAN-TEST] _updateItemQty: ${item.productName} newQty=$newQty status=${item.kitchenStatus}',
    );
    // Dòng tiền giờ do máy chủ tính, không sửa số lượng. Muốn bỏ tiền giờ: Quản lý huỷ cả dòng.
    if (item.laTienGio && newQty > 0) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Dòng tiền giờ'),
          content: const Text(
            'Tiền giờ do hệ thống tính theo đồng hồ, không sửa số lượng được. '
            'Muốn bỏ tiền giờ thì Quản lý huỷ dòng này.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đã hiểu')),
          ],
        ),
      );
      return;
    }
    // Món có topping ghi số tổng cả dòng ("2 ly + 1 trân châu"): đổi số ly thì tiền nhân theo đơn giá chia
    // đều còn số topping giữ nguyên (3 ly ra 112.500 thay vì 110.000) → không cho đổi, xoá rồi gọi lại.
    if (newQty > 0 && hasLineTotalToppings(item.modifiersJson)) {
      // Hộp thoại: bảng phiên bàn là bảng trượt nên thông báo dưới đáy (SnackBar) bị nó che mất.
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Món có topping'),
          content: const Text(
            'Không đổi được số ly của món có topping. Xoá dòng này rồi gọi lại đúng số ly và topping.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Đã hiểu')),
          ],
        ),
      );
      return;
    }
    // Màn hình có thể chưa kịp cập nhật: món vừa được gửi bếp ở máy khác thì không được
    // sửa/xoá tự do như món chưa gửi.
    final fresh = await _freshKitchenStatus(item);
    if (fresh == null) return;
    if (fresh != item.kitchenStatus) {
      ref.invalidate(sessionItemsProvider(widget.session.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Món vừa đổi trạng thái (đã gửi bếp). Đã tải lại — thao tác lại nếu cần.'),
            behavior: SnackBarBehavior.floating));
      }
      return;
    }
    final sentStatuses = ['da_gui', 'dang_lam', 'xong'];
    final isSent = sentStatuses.contains(item.kitchenStatus);

    // ─── Chưa gửi bếp: sửa tự do ───────────────────────────────────────────
    if (!isSent) {
      if (newQty <= 0) {
        await _removeItem(item);
        return;
      }
      final db = Supabase.instance.client.from('ban_session_items');
      for (final op in unsentQtyOps(
        ids: _noteGroupIds[item.id] ?? [item.id],
        rowQty: _rowQty,
        newTotal: newQty.toDouble(),
      )) {
        if (op.qty <= 0) {
          await db.delete().eq('id', op.id).eq('kitchen_status', 'chua_gui');
        } else {
          await db
              .update({'quantity': op.qty, 'subtotal': item.price * op.qty})
              .eq('id', op.id)
              .eq('kitchen_status', 'chua_gui');
        }
      }
      ref.invalidate(sessionItemsProvider(widget.session.id));
      HapticFeedback.selectionClick();
      return;
    }

    // ─── Đã gửi bếp: bắt buộc chọn lý do ───────────────────────────────────
    // Món vừa chuyển sang "đã gửi" trong lúc bấm "+": không tăng món đã gửi, chỉ tải lại.
    if (newQty >= item.quantity) {
      ref.invalidate(sessionItemsProvider(widget.session.id));
      return;
    }
    // Xác định hành động: giảm qty hay huỷ cả món
    final isCancel = newQty <= 0;
    final showWastageOption =
        item.kitchenStatus == 'dang_lam' || item.kitchenStatus == 'xong';
    String? selectedReason;
    // Bếp chưa làm thì không hao hụt; công tắc chỉ hiện khi đang làm/xong.
    bool deductAsLoss = showWastageOption;

    final confirm = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            decoration: BoxDecoration(
              color: _kCream,
              borderRadius: BorderRadius.circular(24),
            ),
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: (isCancel ? _kRed : _kOrange).withValues(
                          alpha: 0.12,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isCancel ? Icons.cancel_rounded : Icons.edit_rounded,
                        color: isCancel ? _kRed : _kOrange,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      isCancel ? 'Huỷ món?' : 'Giảm số lượng?',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: _kNavy,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isCancel
                        ? '"${item.productName}"\nHuỷ ${item.quantity.toStringAsFixed(0)} phần'
                        : '"${item.productName}"\n${item.quantity.toStringAsFixed(0)} → $newQty phần',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      height: 1.5,
                      color: _kNavy,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Lý do *',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: _kNavy,
                  ),
                ),
                const SizedBox(height: 8),
                for (final r in [
                  'Khách đổi ý',
                  'Nhân viên nhập nhầm',
                  'Hết món',
                  'Khác',
                ])
                  GestureDetector(
                    onTap: () => setS(() => selectedReason = r),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: selectedReason == r
                            ? _kOrange.withValues(alpha: 0.1)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selectedReason == r
                              ? _kOrange
                              : _kNavy.withValues(alpha: 0.12),
                          width: selectedReason == r ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selectedReason == r
                                    ? _kOrange
                                    : _kNavy.withValues(alpha: 0.3),
                                width: 2,
                              ),
                            ),
                            child: selectedReason == r
                                ? Center(
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _kOrange,
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            r,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: selectedReason == r
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: selectedReason == r ? _kOrange : _kNavy,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (showWastageOption) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: Checkbox(
                          value: deductAsLoss,
                          activeColor: _kOrange,
                          onChanged: (val) =>
                              setS(() => deductAsLoss = val ?? true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Trừ kho nguyên liệu (hao hụt)',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _kNavy,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kNavy,
                          side: BorderSide(
                            color: _kNavy.withValues(alpha: 0.2),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(
                          'Không',
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: selectedReason == null
                            ? null
                            : () => Navigator.pop(ctx, {
                                'reason': selectedReason,
                                'deductAsLoss': deductAsLoss,
                              }),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isCancel ? _kRed : _kOrange,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: _kNavy.withValues(
                            alpha: 0.1,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Text(
                          'Xác nhận',
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirm == null) return; // user cancel → không sửa
    final reason = confirm['reason'] as String;
    final finalDeduct = confirm['deductAsLoss'] as bool? ?? false;
    final sb2 = Supabase.instance.client;

    // Huỷ cả món khi qty → 0 — dùng _executeCancelItem (không dialog lần 2)
    if (isCancel) {
      final approval = await _verifyManagerApproval();
      if (approval == null) return;
      await _executeCancelItem(
        item,
        reason,
        approvedBy: approval,
        deductAsLoss: finalDeduct,
      );
      HapticFeedback.selectionClick();
      return;
    }

    // ─── Giảm qty từng phần ─────────────────────────────────────────────────
    // Món đã gửi bếp: giảm cũng phải Quản lý duyệt như huỷ (chặn né duyệt bằng cách giảm dần).
    final reduceApproval = await _verifyManagerApproval();
    if (reduceApproval == null) return;
    try {
      await sb2
          .from('ban_session_items')
          .update({
            'quantity': newQty.toDouble(),
            'subtotal': item.price * newQty,
          })
          .eq('id', item.id);

      // ‼️ FIX: Force UI refresh — stream cần invalidate để hiện qty mới
      ref.invalidate(sessionItemsProvider(widget.session.id));

      // Đồng bộ qty sang kitchen_ticket_items để bếp thấy số đúng
      try {
        await sb2
            .from('kitchen_ticket_items')
            .update({'quantity': newQty.toDouble()})
            .eq('session_item_id', item.id);
        // Touch kitchen_tickets → trigger Realtime cho màn bếp refresh
        final ticketRows = await sb2
            .from('kitchen_ticket_items')
            .select('ticket_id')
            .eq('session_item_id', item.id);
        for (final row in ticketRows) {
          final ticketId = row['ticket_id'] as String?;
          if (ticketId == null) continue;
          final t = await sb2
              .from('kitchen_tickets')
              .select('status')
              .eq('id', ticketId)
              .maybeSingle();
          if (t != null) {
            await sb2
                .from('kitchen_tickets')
                .update({'status': t['status']})
                .eq('id', ticketId);
          }
        }
      } catch (e) {
        debugPrint('[Ban] reduce_qty kitchen sync err: $e');
      }

      // Nếu có tùy chọn trừ hao hụt nguyên liệu
      if (finalDeduct) {
        final double qtyDelta = item.quantity - newQty;
        if (qtyDelta > 0) {
          await _deductStockForWastage(
            productId: item.productId,
            productName: item.productName,
            quantity: qtyDelta,
            reason: reason,
            tableLabel: widget.table.label,
            sessionId: widget.session.id,
          );
        }
      }

      // Ghi void log
      try {
        final storeInfo = await StoreAuthService.getStoreInfo();
        final storeId = storeInfo['store_id'] as String?;
        final staffName =
            storeInfo['display_name'] as String? ??
            storeInfo['email'] as String? ??
            'Nhân viên';
        if (storeId != null) {
          await sb2.from('ban_session_void_logs').insert({
            'store_id': storeId,
            'session_id': widget.session.id,
            'table_label': widget.table.label,
            'product_name': item.productName,
            'action': 'reduce_qty',
            'old_qty': item.quantity,
            'new_qty': newQty.toDouble(),
            'reason': reason,
            'staff_name': staffName,
          });
        }
      } catch (e) {
        debugPrint('[Ban] reduce_qty void log err: $e');
      }

      // Ghi nhận lịch sử kiểm toán giảm món vào void_audit_logs
      try {
        final session = ref.read(sessionProvider);
        final double qtyDelta = item.quantity - newQty;
        await _banRepo.logVoidEvent(
          voidType: 'void_item',
          referenceId: item.id,
          label: '${widget.table.label} (Giảm món: ${item.productName})',
          requestedByUserId: session?.userId ?? '',
          requestedByName: session?.displayName ?? 'Nhân viên',
          approvedByUserId: reduceApproval['id'] ?? '',
            approvedByName: reduceApproval['name'] ?? 'Quản lý',
          reason: reason,
          amount: item.price * qtyDelta,
          details: [
            {
              'product_name': item.productName,
              'quantity': qtyDelta,
              'subtotal': item.price * qtyDelta,
              'deducted_as_loss': finalDeduct,
            },
          ],
        );
        debugPrint('[Ban] ✅ void audit log REDUCE_QTY inserted');
      } catch (e) {
        debugPrint('[Ban] void_audit_logs reduce_qty err: $e');
      }

      HapticFeedback.selectionClick();
      ref.invalidate(sessionItemsProvider(widget.session.id));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✏️ "${item.productName}": ${item.quantity.toInt()} → $newQty phần',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: _kOrange,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Giảm số lượng món thất bại: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cập nhật món thất bại. Hãy chụp lại báo chủ app.',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    }
  } // end _updateItemQty

  Future<void> _checkout(
    double amountBeforeSurcharge,
    String payMethod,
    List<BanSessionItemModel> items, {
    String? customerId,
    int ptsUsed = 0,
    double discount = 0,
    String? couponCode,
    double surcharge = 0,
    double traVi = 0,
    double cashReceived = 0,
    bool allowQuoteReconfirmation = true,
  }) async {
    final banRepo = ref.read(banRepositoryProvider);
    final printerSettings = ref.read(printerSettingsProvider);
    try {
      final storeInfo = await StoreAuthService.getStoreInfo();
      final storeId = storeInfo['store_id'] as String?;
      if (storeId == null || storeId.isEmpty) {
        throw Exception('Không lấy được store_id — vui lòng đăng nhập lại');
      }

      final idempotencyKey = await _settlementOpManager
          .getOrCreatePersistentKey(
            storeId: storeId,
            sessionId: widget.session.id,
            paymentMethod: payMethod,
            customerId: customerId,
            pointsUsed: ptsUsed,
            couponCode: couponCode,
            surcharge: surcharge,
            discount: discount,
          );
      final response = await banRepo.settleBanSession(
        sessionId: widget.session.id,
        storeId: storeId,
        paymentMethod: payMethod,
        idempotencyKey: idempotencyKey,
        customerId: customerId,
        pointsUsed: ptsUsed,
        discount: discount,
        couponCode: couponCode,
        surcharge: surcharge,
        traVi: traVi,
      );

      if (response['success'] != true) {
        final errorCode = response['error_code'] as String?;
        final serverMessage = response['message'] as String?;
        AppLogger.warning(
          'checkout',
          'Thanh toán bàn ${widget.table.label} bị từ chối; '
              'session=${widget.session.id}; method=$payMethod; '
              'code=${errorCode ?? 'UNKNOWN'}; '
              'message=${serverMessage ?? 'Không có thông báo từ máy chủ'}',
        );
        // Bàn đã thu ở máy khác (A Đảnh 01/12, 04/12: in tạm tính ở máy này, thu ở máy kia rồi
        // bấm lại ở đây). Máy chủ đã chặn thu trùng; chỉ cần báo nhẹ và đóng bảng như lúc thành công.
        if (errorCode == QrErrorCode.sessionAlreadySettled) {
          await _settlementOpManager.clearPersistent(
            storeId: storeId,
            sessionId: widget.session.id,
          );
          if (!mounted) return;
          ref.invalidate(activeSessionsProvider);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Bàn ${widget.table.label} đã được thanh toán rồi (có thể ở máy khác). Không thu thêm.',
                style: GoogleFonts.plusJakartaSans(),
              ),
              backgroundColor: const Color(0xFFD97706),
              duration: const Duration(seconds: 5),
            ),
          );
          Navigator.of(context).pop();
          return;
        }
        if (errorCode == QrErrorCode.financialQuoteChanged) {
          if (!allowQuoteReconfirmation) {
            await _settlementOpManager.clearPersistent(
              storeId: storeId,
              sessionId: widget.session.id,
            );
            throw Exception(
              'Báo giá tiếp tục thay đổi. Vui lòng mở lại màn hình thanh toán.',
            );
          }
          final rawData = response['data'];
          final quote = AuthoritativeQuote.fromMap(
            rawData is Map
                ? Map<String, dynamic>.from(rawData)
                : <String, dynamic>{},
          );
          if (!mounted) return;
          final confirmed = await _showAuthoritativeQuoteDialog(
            oldTotal: SettlementQuoteHelper.computeOldPayableTotal(
              amountBeforeSurcharge: amountBeforeSurcharge,
              surcharge: surcharge,
            ),
            quote: quote,
          );
          if (confirmed == true && mounted) {
            return _checkout(
              SettlementQuoteHelper.computeConfirmedAmountBeforeSurcharge(
                quoteTotal: quote.total,
                quoteSurcharge: quote.surcharge,
              ),
              payMethod,
              items,
              customerId: customerId,
              ptsUsed: ptsUsed,
              discount: quote.discount,
              couponCode: couponCode,
              surcharge: quote.surcharge,
              traVi: traVi,
              cashReceived: cashReceived,
              allowQuoteReconfirmation: false,
            );
          }
          await _settlementOpManager.clearPersistent(
            storeId: storeId,
            sessionId: widget.session.id,
          );
          return;
        }

        final message = QrErrorCode.toUserMessage(errorCode, serverMessage);

        // NETWORK_UNCERTAIN có thể đã commit nhưng response bị mất: phải giữ
        // key để lần thử lại chỉ reconcile/replay. Các lỗi còn lại đã xác định
        // không commit nên có thể kết thúc operation hiện tại an toàn.
        if (errorCode != QrErrorCode.networkUncertain &&
            errorCode != QrErrorCode.checkoutInProgress) {
          await _settlementOpManager.clearPersistent(
            storeId: storeId,
            sessionId: widget.session.id,
          );
        }
        throw Exception(message);
      }

      if (response['is_settled'] == false) {
        final serverMessage =
            response['message'] as String? ?? 'Phiên bàn chưa được thanh toán';
        await _settlementOpManager.clearPersistent(
          storeId: storeId,
          sessionId: widget.session.id,
        );
        throw Exception(serverMessage);
      }

      final rawData = response['data'];
      final data = rawData is Map
          ? Map<String, dynamic>.from(rawData)
          : <String, dynamic>{};
      final settlementId = data['settlement_id'] as String?;
      if (settlementId == null || settlementId.isEmpty) {
        throw Exception('Server không trả settlement_id hợp lệ');
      }
      final isReplay = data['is_replay'] == true;
      final finalTotal = ((data['total_amount'] as num?) ?? 0).toDouble();
      // đợt 4: phần đã trừ ví khách (cọc + trả thêm bằng ví); v5 không trả trường này = 0
      var viDaTru = ((data['vi_da_tru'] as num?) ?? 0).toDouble();
      // Đối soát lại sau mạng chập (reconcile) không trả vi_da_tru: đọc từ bản ghi thanh toán để hộp thành công
      // và hoá đơn vẫn ghi phần đã trừ cọc (QC 28/11).
      if (!data.containsKey('vi_da_tru')) {
        try {
          final r = await Supabase.instance.client
              .from('payment_settlements')
              .select('vi_da_tru')
              .eq('id', settlementId)
              .maybeSingle()
              .timeout(const Duration(seconds: 8));
          viDaTru = ((r?['vi_da_tru'] as num?) ?? 0).toDouble();
        } catch (_) {}
      }
      final serverSubtotal = ((data['subtotal'] as num?) ?? 0).toDouble();
      final serverDiscount = ((data['discount'] as num?) ?? 0).toDouble();
      final clientItemsTotal = items.fold<double>(0, (s, i) => s + i.subtotal);
      if ((serverSubtotal - clientItemsTotal).abs() > 0.5) {
        AppLogger.warning(
          'checkout',
          'LỆCH tiền thanh toán phiên ${widget.session.id}: máy chủ tính '
              '${serverSubtotal.toInt()}đ, màn hình có ${items.length} dòng ${clientItemsTotal.toInt()}đ',
        );
      }
      final orderNumbers =
          (data['order_numbers'] as List?)
              ?.map((value) => value.toString())
              .where((value) => value.isNotEmpty)
              .toList() ??
          const <String>[];
      final orderNumber = orderNumbers.isEmpty
          ? settlementId.substring(0, 8).toUpperCase()
          : orderNumbers.join(' + ');

      // Server đã xác nhận commit hoặc replay: lúc này mới được xóa pending key.
      await _settlementOpManager.clearPersistent(
        storeId: storeId,
        sessionId: widget.session.id,
      );

      AppLogger.info(
        'checkout',
        'Atomic V5 settlement $settlementId completed; replay=$isReplay; total=${finalTotal.toInt()}',
      );
      AppLogger.action(
        'checkout_done',
        'Thanh toán',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: items.length,
        total: finalTotal,
        result: isReplay ? 'replay' : 'ok',
        critical: true,
        extra: {
          'method': payMethod,
          'settlement': settlementId,
          'orders': orderNumbers,
          'discount': serverDiscount.round(),
        },
      );

      // Replay không bao giờ tự in lại. Lần commit đầu dùng cache bền vững
      // settlementId:cashier để chống callback/print-server trùng nhau.
      BillPrintWatchdog? billWatch;
      BillData? billForReprint;
      if (!isReplay && printerSettings.autoPrintCheckout) {
        final hasOwner = hasActivePrintServerOwner(printerSettings.ownerState);
        if (shouldAutoPrintReceiptLocally(
          isWeb: kIsWeb,
          centralRoutingEnabled: printerSettings.centralPrintRoutingEnabled,
          hasPrintServerOwner: hasOwner,
          allowPrintServerFallback:
              printerSettings.isDesignatedPrintServerDevice,
          deviceOwnsBill: printerSettings.deviceHasBillRule,
        )) {
          final billData = BillData(
            shopName: storeInfo['store_name'] ?? 'QUÁN NHỎ POS',
            shopAddress: storeInfo['address'] ?? '',
            shopPhone: storeInfo['phone'] ?? '',
            orderNumber: orderNumber,
            createdAt: DateTime.now(),
            tableName: widget.table.label,
            transferCode: VietQrService.transferCode(widget.session.id),
            items: [
              for (final item in items)
                BillItem(
                  name: item.productName,
                  qty: item.quantity.toInt(),
                  price: item.price,
                  note: item.note,
                  extras: billItemExtras(item.modifiersJson, lineQty: item.quantity),
                ),
              if (surcharge > 0)
                BillItem(name: 'Phí dịch vụ / Ship', qty: 1, price: surcharge),
            ],
            subtotal: serverSubtotal,
            discount: serverDiscount,
            total: finalTotal,
            daTruVi: viDaTru,
            cashReceived: payMethod == 'cash' ? cashReceived : 0,
            paymentMethod: payMethod,
            type: BillType.receipt,
            waiterName: _resolveWaiterName(
              items,
              ref.read(sessionProvider)?.displayName,
            ),
          );
          billForReprint = billData;
          final watch = billWatch = BillPrintWatchdog(
            onOverdue: () => AppLogger.action(
              'bill_overdue',
              'Bill chưa in',
              table: widget.table.label,
              sessionId: widget.session.id,
              total: finalTotal,
              result: 'chưa xác nhận in',
              extra: {'settlement': settlementId},
              critical: true,
              level: 'WARNING',
            ),
          )..start();
          // Không chờ in xong mới hiện màn thành công: in chậm/treo không được chặn thu ngân.
          unawaited(() async {
            try {
              final printResult = await ref
                  .read(printerSettingsProvider.notifier)
                  .printCheckoutReceipt(
                    storeId: storeId,
                    settlementId: settlementId,
                    billData: billData,
                  );
              final st = printResult.stationResults['cashier']?.status;
              // Thành công, hoặc máy khác đã giành & in (skipped) = bill đã/ sẽ ra.
              if (printResult.isStationSuccess('cashier') ||
                  st == StationPrintStatus.skippedNoItems) {
                watch.markPrinted();
              } else {
                AppLogger.warning(
                  'printer',
                  '[Checkout Print] Failed settlement=$settlementId: '
                      '${printResult.stationResults['cashier']?.errorMessage}',
                );
                // Lỗi ngay thì báo ngay, không để "Đang in bill…" 30 giây.
                watch.markOverdue(
                  notConfigured: st == StationPrintStatus.notConfigured,
                );
              }
            } catch (e, st) {
              AppLogger.error(
                'printer',
                'In bill thanh toán lỗi settlement=$settlementId: $e',
                e,
                st,
              );
              watch.markOverdue();
            }
          }());
        }
      }

      if (!mounted) return;
      setState(() => _settledItems = items);
      ref.invalidate(activeSessionsProvider);
      ref.invalidate(todayStatsProvider);
      ref.invalidate(financeRecordsProvider);
      ref.invalidate(financeStatsProvider);
      ref.invalidate(todayFinanceStatsProvider);
      try {
        final player = AudioPlayer();
        player.play(AssetSource('sounds/payment_success.mp3'));
      } catch (_) {}
      // Chụp sẵn mọi thứ cần cho "In lại bill": sau khi đóng bảng bàn, `ref`/`context` của
      // màn này không còn dùng được (từng gây lỗi "Using ref when widget unmounted").
      final messenger = ScaffoldMessenger.of(context);
      final watchForDialog = billWatch;
      final billForDialog = billForReprint;
      final tableLabelForLog = widget.table.label;
      final sessionIdForLog = widget.session.id;
      Future<void> reprintBill() async {
        final watch = watchForDialog;
        final bill = billForDialog;
        if (watch == null || bill == null) return;
        AppLogger.action(
          'reprint_bill',
          'In lại bill',
          table: tableLabelForLog,
          sessionId: sessionIdForLog,
          total: bill.total,
          critical: true,
        );
        watch.restart();
        try {
          final r = await StationPrinterDispatcher.printBill(
            bill,
            printerSettings,
            onlyReceipt: true,
          );
          if (r.isStationSuccess('cashier')) {
            watch.markPrinted();
          } else {
            watch.markOverdue(
              notConfigured: r.stationResults['cashier']?.status ==
                  StationPrintStatus.notConfigured,
            );
          }
        } catch (e, st) {
          AppLogger.error('printer', 'In lại bill lỗi: $e', e, st);
          watch.markOverdue();
        }
      }

      void showReprintSnack() {
        // Máy chưa cài máy in: màn thành công đã báo, in lại cũng không ra.
        if (watchForDialog?.notConfigured ?? false) return;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Bill $tableLabelForLog CHƯA in. Kiểm tra máy in bill.',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
            // Ngắn + có nút tắt: dòng này từng che món trên màn Bếp suốt 30 giây. `persist: false`:
            // Flutter mới mặc định giữ mãi thông báo có nút bấm, bỏ qua `duration`.
            duration: const Duration(seconds: 10),
            persist: false,
            showCloseIcon: true,
            closeIconColor: Colors.white,
            action: SnackBarAction(
              label: 'IN LẠI BILL',
              textColor: Colors.white,
              onPressed: () => unawaited(reprintBill()),
            ),
          ),
        );
      }

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogCtx) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          backgroundColor: Colors.white,
          elevation: 16,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Icon thành công lớn
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: Color(0xFF10B981),
                    size: 48,
                  ),
                ),
                const SizedBox(height: 18),

                // Tiêu đề to rõ
                Text(
                  'Thanh toán thành công!',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1E293B),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),

                // Badge Bàn
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Bàn: ${widget.table.label.isNotEmpty ? widget.table.label : 'Bàn'}',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF475569),
                    ),
                  ),
                ),
                const SizedBox(height: 18),

                // Thẻ số tiền thanh toán to rõ
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    vertical: 14,
                    horizontal: 16,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFF10B981).withValues(alpha: 0.25),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        'Tổng thanh toán',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFF059669),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        fmtVnd(finalTotal),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFF047857),
                          letterSpacing: -0.5,
                        ),
                      ),
                      if (viDaTru > 0)
                        Text(
                          'Đã trừ ví khách ${fmtVnd(viDaTru)} · khách trả thêm ${fmtVnd(finalTotal - viDaTru)}',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0D9488),
                          ),
                        ),
                    ],
                  ),
                ),
                if (watchForDialog != null) ...[
                  _BillPrintStatusBar(
                    watch: watchForDialog,
                    onReprint: () => unawaited(reprintBill()),
                  ),
                  const SizedBox(height: 14),
                ],
                const SizedBox(height: 8),

                // Nút Đóng to, đậm, dễ bấm
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(dialogCtx).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF6B35),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      'ĐÓNG',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      // Đóng màn thành công mà bill chưa in xong: vẫn canh tiếp, quá hạn thì báo + nút In lại.
      final w = watchForDialog;
      if (w != null) {
        if (w.status.value == BillPrintStatus.overdue) {
          showReprintSnack();
        } else if (w.status.value == BillPrintStatus.pending) {
          void onChange() {
            if (w.status.value == BillPrintStatus.overdue) {
              showReprintSnack();
            }
            if (w.status.value != BillPrintStatus.pending) {
              w.status.removeListener(onChange);
            }
          }

          w.status.addListener(onChange);
        }
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e, st) {
      AppLogger.error(
        'checkout',
        'Thanh toán bàn ${widget.table.label} thất bại; '
            'session=${widget.session.id}; method=$payMethod',
        e,
        st,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Thanh toán thất bại. Hãy chụp lại báo chủ app.',
              style: GoogleFonts.plusJakartaSans(),
            ),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  /// Hiển thị dialog thông báo thay đổi báo giá tài chính từ server và yêu cầu xác nhận
  Future<bool?> _showAuthoritativeQuoteDialog({
    required double oldTotal,
    required AuthoritativeQuote quote,
  }) async {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.orange),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Báo giá hóa đơn thay đổi',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Số tiền giảm giá hoặc chiết khấu trên hệ thống đã được cập nhật lại theo dữ liệu mới nhất từ máy chủ:',
              style: GoogleFonts.plusJakartaSans(fontSize: 14),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Tổng tiền dự kiến cũ:',
                        style: GoogleFonts.plusJakartaSans(),
                      ),
                      Text(
                        fmtVnd(oldTotal),
                        style: GoogleFonts.plusJakartaSans(
                          decoration: TextDecoration.lineThrough,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Tạm tính mới:', style: GoogleFonts.plusJakartaSans()),
                      Text(fmtVnd(quote.subtotal), style: GoogleFonts.plusJakartaSans()),
                    ],
                  ),
                  if (quote.discount > 0)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Giảm giá mới:', style: GoogleFonts.plusJakartaSans()),
                        Text(
                          '-${fmtVnd(quote.discount)}',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.green,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  if (quote.surcharge > 0)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Phụ phí mới:', style: GoogleFonts.plusJakartaSans()),
                        Text(
                          '+${fmtVnd(quote.surcharge)}',
                          style: GoogleFonts.plusJakartaSans(),
                        ),
                      ],
                    ),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Tổng thanh toán mới:',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        fmtVnd(quote.total),
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.bold,
                          color: Colors.red,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Bạn có muốn xác nhận và tiếp tục thanh toán theo số tiền mới không?',
              style: GoogleFonts.plusJakartaSans(fontSize: 13, color: Colors.black87),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Hủy bỏ', style: GoogleFonts.plusJakartaSans()),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF6600),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(
              'Xác nhận & Thanh toán',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  // A2: Mở checkout sheet — 2-step confirm
  // ‼️ FIX Bug #38: _isCheckingOut guard — ngăn double-tap tạo 2 order, 2 finance record
  bool _isCheckingOut = false;
  // ‼️ Cờ khóa gửi bếp: Chặn 100% việc double-tap hoặc gửi trùng đơn bếp
  bool _isSendingToKitchen = false;
  // Khóa tự mở sau 45 giây: một lệnh gửi bếp treo không được làm nút chết vĩnh viễn.
  final StaleLock _sendKitchenLock = StaleLock(maxHold: const Duration(seconds: 45));

  /// Tạm tính tiền giờ của phiên (null với bàn thường). Gọi trong builder của Consumer để chỉ phần đó
  /// dựng lại theo nhịp đồng hồ. [items] = mọi dòng của phiên.
  ({TinhGioTamTinh t, DateTime? khung, DateTime vao, DateTime luc, double? gia})? _tamTinhGio(
    WidgetRef ref,
    List<BanSessionItemModel> items,
  ) {
    if (!widget.table.tinhGio && widget.session.gioBatDau == null) return null;
    final song = ref.watch(activeSessionsProvider).value?[widget.table.id];
    final moc = song?.gioBatDau ?? widget.session.gioBatDau;
    if (moc == null) return null;
    final khung = ref.watch(tinhGioModuleActiveProvider)
        ? khungDatCuaPhien(
            ref.watch(datTruocGanDayProvider).value ?? const <DatTruoc>[],
            widget.session.id,
            widget.table.id,
          )
        : null;
    final gia = ref.watch(tinhGioGiaTheoMonProvider)[widget.table.giaGioProductId]?.sellPrice;
    final luc = ref.watch(tinhGioTickProvider).value ?? DateTime.now();
    final t = tinhGioTamTinhBan(
      gioBatDauMs: moc,
      giaMotGio: gia,
      mon: items,
      luc: luc,
      khungDatDen: khung,
      caiDat: giaGioCuaBan(ref, widget.table.id),
      // gói (đợt 7): theo phiên đọc lại từ máy chủ, vì chọn / bỏ gói xảy ra khi màn đang mở
      goiPhut: song != null ? song.goiPhut : widget.session.goiPhut,
      goiGia: song != null ? song.goiGia : widget.session.goiGia,
    );
    return (t: t, khung: khung, vao: DateTime.fromMillisecondsSinceEpoch(moc), luc: luc, gia: gia);
  }

  /// Khối "Giờ chơi" của bàn tính giờ, kiểu đồng hồ bấm giờ: nền xanh đậm như thẻ bàn có khách, số giờ đã
  /// chơi và tiền giờ to, giờ vào ở góc phải, đơn giá ở chân (rỗng với bàn thường).
  Widget _daiDangTinhGio(List<BanSessionItemModel> items, {EdgeInsets margin = const EdgeInsets.only(bottom: 10)}) {
    if (!widget.table.tinhGio && widget.session.gioBatDau == null) return const SizedBox.shrink();
    return Consumer(
      builder: (context, ref, _) {
        final tg = _tamTinhGio(ref, items);
        if (tg == null) return const SizedBox.shrink();
        final (:t, :khung, :vao, :luc, :gia) = tg;
        final daChoi = luc.difference(vao);
        final chayLau = daChoi >= kTinhGioCanhBaoLau;
        final soPhutChoi = tinhGioSoPhut(vao, luc); // như máy chủ tính tiền: làm tròn lên, ít nhất 1 phút
        const mauTien = Color(0xFFFFC94D); // vàng ấm: gợi tiền, xa màu đỏ cảnh báo, rõ trên nền xanh đậm
        const mauDo = Color(0xFFFF9B9B);
        // Số giờ luôn trắng: đỏ cạnh số tiền cam khó tách; cảnh báo đã có dải riêng bên dưới.
        const mauGio = Colors.white;

        TextStyle so(Color mau) => GoogleFonts.plusJakartaSans(
          fontSize: 34,
          height: 1.05,
          fontWeight: FontWeight.w800,
          color: mau,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
        TextStyle donVi(Color mau) => GoogleFonts.plusJakartaSans(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: mau.withValues(alpha: 0.92),
        );
        TextStyle nhan = GoogleFonts.plusJakartaSans(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: Colors.white.withValues(alpha: 0.92),
        );
        final gio = soPhutChoi ~/ 60, phut = soPhutChoi % 60;
        // "11 giờ 42 phút": số to, chữ đơn vị nhỏ.
        final thoiLuong = Text.rich(
          TextSpan(children: [
            if (gio > 0) ...[
              TextSpan(text: '$gio', style: so(mauGio)),
              TextSpan(text: ' giờ ', style: donVi(mauGio)),
            ],
            TextSpan(text: gio > 0 ? phut.toString().padLeft(2, '0') : '$phut', style: so(mauGio)),
            TextSpan(text: ' phút', style: donVi(mauGio)),
          ]),
          maxLines: 1,
        );
        final chuTien = t.daHuy ? '0 đ' : fmtVnd(t.tienGio);
        final tien = t.daHuy
            ? Text(chuTien, maxLines: 1, style: so(Colors.white.withValues(alpha: 0.5)))
            : _soVangNoi(chuTien, 34, mau: mauTien);
        // Khung giá (đợt 1): đơn giá ĐANG áp lúc này, cách làm tròn, và giờ sắp đổi giá trong 2 giờ tới.
        final caiDat = giaGioCuaBan(ref, widget.table.id);
        final giaNay = gia == null ? null : tinhGioGiaLuc(luc, gia, caiDat);
        final khungNay = tinhGioKhungLuc(luc, caiDat);
        final doiGia = gia == null || t.daHuy ? null : tinhGioDoiGiaKe(luc, gia, caiDat);
        final cachTinh = caiDat.block > 1 ? 'làm tròn ${tinhGioThoiLuongDai(caiDat.block)}' : 'tính theo phút';
        String tienChu(double v) => fmtVnd(v).replaceAll(' ', '\u00A0');
        final chan = t.daHuy
            ? 'Quản lý đã bỏ tiền giờ của lượt này'
            : t.theoKhungDat
            ? 'Khách đặt trước: tính đủ khung tới ${gioPhut(khung!)}'
            : giaNay != null
            ? '${tienChu(giaNay)}/giờ${khungNay != null ? ' (${khungNay.chuaNgayLe(luc, caiDat.ngayLe) ? 'ngày lễ, ' : ''}khung ${khungNay.gioChu})' : ''}  •  $cachTinh, chốt khi Thanh toán'
                  '${doiGia != null ? '\nTừ ${gioPhut(doiGia.luc)}: ${tienChu(doiGia.gia)}/giờ' : ''}'
            : 'Tính theo phút, chốt khi Thanh toán';

        // Khối nổi 3D: lớp ngoài là "bề dày" xanh đậm lộ ra 4 điểm ảnh ở đáy (12 thì Chủ Quán chê đen nặng), hai lớp
        // bóng mờ (gần và xa) đổ xuống thẻ món; mặt khối sáng dần lên phía trên như bắt ánh đèn.
        return Container(
          width: double.infinity,
          margin: margin,
          padding: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: const Color(0xFF15134A),
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 10,
                offset: const Offset(0, 10),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 40,
                spreadRadius: -4,
                offset: const Offset(0, 30),
              ),
            ],
          ),
          child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, 0.45, 1],
              colors: [Color(0xFF4741B0), Color(0xFF2B2780), Color(0xFF1E1B5E)],
            ),
            borderRadius: BorderRadius.circular(24),
            // mép trên sáng như cạnh khối bắt ánh đèn
            border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: t.daHuy ? Colors.white38 : (chayLau ? _kRed : _kGreen),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    t.daHuy ? 'ĐÃ BỎ TIỀN GIỜ' : 'ĐANG TÍNH GIỜ',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Giờ vào ở góc phải; khác ngày thì kèm ngày ("Vào lúc 26/11 13:07").
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Vào lúc ${tinhGioGioVao(vao, luc)}',
                            maxLines: 1,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 11,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Đã chơi', style: nhan),
                          const SizedBox(height: 6),
                          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: thoiLuong),
                        ],
                      ),
                    ),
                    Container(
                      width: 1,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: Colors.white.withValues(alpha: 0.15),
                    ),
                    Expanded(
                      flex: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(t.theoKhungDat ? 'Tiền giờ (đủ khung)' : 'Tiền giờ', style: nhan),
                          const SizedBox(height: 6),
                          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: tien),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(height: 1, color: Colors.white.withValues(alpha: 0.1)),
              const SizedBox(height: 10),
              Text(
                chan,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
              ),
              // Gói giờ (đợt 7): gói đang dùng, còn / lố bao nhiêu, nút chọn / đổi gói.
              if (!t.daHuy)
                Builder(builder: (_) {
                  final song = ref.watch(activeSessionsProvider).value?[widget.table.id] ?? widget.session;
                  return GoiGioDongBan(
                    tableId: widget.table.id,
                    sessionId: song.id,
                    goiPhut: song.goiPhut,
                    goiGia: song.goiGia,
                    vao: vao,
                    luc: luc,
                    tenBan: widget.table.label,
                    giaGoc: gia,
                  );
                }),
              if (chayLau) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: _kRed.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _kRed.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.warning_amber_rounded, size: 17, color: mauDo),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Quá ${kTinhGioCanhBaoLau.inHours} giờ, xem khách còn chơi không.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFFFC9C9),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          ),
        );
      },
    );
  }

  Future<void> _openCheckout(
    double total,
    List<BanSessionItemModel> items,
  ) async {
    if (_isCheckingOut) return;
    // Món vừa thêm chưa lưu xong: tổng tiền đang thiếu món đó → lưu xong rồi bấm lại.
    if (BanRepository.pendingFor(widget.session.id).isNotEmpty) {
      if (await _awaitPendingAdds() && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Đã lưu món vừa thêm — bấm Thanh toán lại để tính đủ tiền.'),
            behavior: SnackBarBehavior.floating));
      }
      return;
    }
    // Khóa trước await đầu tiên: double-click Windows không thể mở hai sheet.
    _isCheckingOut = true;
    try {
      final perms = await ref.read(userActionPermsProvider.future);
      final session = ref.read(sessionProvider);
      final isPrivileged =
          session?.isOwner == true ||
          StaffService.canonicalRole(session?.role ?? '') == 'owner' ||
          StaffService.canonicalRole(session?.role ?? '') == 'manager' ||
          StaffService.canonicalRole(session?.role ?? '') == 'cashier';
      final hasPerm = perms.contains('pos.checkout') || isPrivileged;
      if (!hasPerm) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Bạn không có quyền "Thanh toán".',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
              ),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      if (!mounted) return;
      // Đối chiếu với máy chủ: tránh thu ngân thấy/in số tiền khác số thật.
      AppLogger.action(
        'open_checkout',
        'Mở thanh toán',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: items.length,
        total: total,
      );
      // Bàn tính giờ: máy chủ chốt giờ thành MỘT dòng món rồi mới tính tiền (tiền giờ do máy chủ tính).
      // Phiên vừa mở trên máy này chưa có mốc giờ trong bộ nhớ → dựa thêm vào bàn; phiên không tính giờ
      // thì máy chủ trả tinh_gio=false và không ghi gì.
      if (widget.table.tinhGio || widget.session.gioBatDau != null) {
        final repo = ref.read(banRepositoryProvider);
        final chot = await repo.chotGio(widget.session.id);
        if (!mounted) return;
        if (chot['success'] != true) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Chưa chốt được giờ: ${chot['message'] ?? 'lỗi mạng'}. Thử bấm Thanh toán lại.'),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
          return;
        }
        if ((chot['data'] as Map?)?['tinh_gio'] == true) {
          final moi = await repo.fetchActiveSessionItems(widget.session.id);
          if (!mounted) return;
          if (moi == null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Đã chốt giờ nhưng chưa tải lại được danh sách món. Bấm Thanh toán lại.'),
                backgroundColor: _kRed,
                behavior: SnackBarBehavior.floating,
              ),
            );
            return;
          }
          items = moi;
          total = items.fold<double>(0, (s, i) => s + i.subtotal);
          ref.invalidate(sessionItemsProvider(widget.session.id));
        }
      }
      final syncedItems = await reconcileSessionItems(
        repo: ref.read(banRepositoryProvider),
        where: 'mở thanh toán',
        sessionId: widget.session.id,
        shown: items,
      );
      if (!mounted) return;
      if (!identical(syncedItems, items)) {
        items = syncedItems;
        total = items.fold<double>(0, (s, i) => s + i.subtotal);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Danh sách món vừa được cập nhật theo máy chủ. Kiểm tra lại tổng tiền.',
            ),
            backgroundColor: _kOrange,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      // Đợt 4: cọc của lượt đặt nằm trong ví khách, máy chủ tự trừ → màn thu phải biết để không thu thừa.
      // Không đọc được thì dừng (thà bấm lại còn hơn thu đủ tổng mà máy chủ đã trừ cọc).
      CocCuaPhien? coc;
      try {
        coc = await ref.read(datTruocRepositoryProvider).docCocCuaPhien(widget.session.id);
      } catch (e) {
        AppLogger.warning('checkout', 'Không đọc được cọc của phiên ${widget.session.id}: $e');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa đọc được tiền cọc của bàn. Kiểm tra mạng rồi bấm Thanh toán lại.'),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      if (!mounted) return;
      final result = await showModalBottomSheet<Map<String, dynamic?>>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (_) => _CheckoutSheet(
          total: total,
          items: items,
          tableName: widget.table.label,
          zone: widget.zone,
          coc: coc,
        ),
      );
      if (result == null) return;
      final payMethod = result['pay'] as String? ?? 'cash';
      final customerId = result['customerId'] as String?;
      final ptsUsed = (result['ptsUsed'] as int?) ?? 0;
      final discount = ((result['discount'] as num?) ?? 0).toDouble();
      final amountBeforeSurcharge =
          (total - discount).clamp(0.0, double.infinity) as double;
      final couponCode = result['couponCode'] as String?;
      final surcharge = ((result['surcharge'] as num?) ?? 0).toDouble();
      await _checkout(
        amountBeforeSurcharge,
        payMethod,
        items,
        customerId: customerId,
        ptsUsed: ptsUsed,
        discount: discount,
        couponCode: couponCode,
        surcharge: surcharge,
        traVi: ((result['traVi'] as num?) ?? 0).toDouble(),
        cashReceived: ((result['cashReceived'] as num?) ?? 0).toDouble(),
      );
    } finally {
      _isCheckingOut = false;
    }
  }

  /// Ghi chú món mà nhân viên đã tự sửa trên máy này nhưng chưa lưu lên DB.
  /// Chỉ các item trong tập này mới được ghi đè `ban_session_items.note`,
  /// tránh việc controller cũ/rỗng trên máy khác xóa ghi chú đã lưu.
  final Set<String> _dirtyNoteIds = {};

  /// Món gộp (cùng sản phẩm/giá/ghi chú/trạng thái) hiển thị 1 dòng nhưng có
  /// nhiều dòng DB: id đại diện → mọi id; và id dòng DB → id đại diện.
  final Map<String, List<String>> _noteGroupIds = {};
  final Map<String, String> _noteRepOf = {};
  /// Số lượng riêng của từng dòng DB (món gộp hiển thị tổng): để +/− / xoá sửa đúng cả nhóm.
  final Map<String, double> _rowQty = {};

  Future<void> _updateItemNote(BanSessionItemModel item, String newNote) async {
    final clean = newNote.trim().isEmpty ? null : newNote.trim();
    final ids = _noteGroupIds[item.id] ?? [item.id];
    try {
      await Supabase.instance.client
          .from('ban_session_items')
          .update({'note': clean})
          .inFilter('id', ids);
      _dirtyNoteIds.remove(item.id);
      // Món đã gửi bếp: đồng bộ ghi chú sang phiếu bếp để KDS/in lại thấy.
      if (item.kitchenStatus != 'chua_gui') {
        try {
          await Supabase.instance.client
              .from('kitchen_ticket_items')
              .update({'free_note': clean})
              .inFilter('session_item_id', ids);
        } catch (e) {
          AppLogger.error(
            'order',
            'Dong bo ghi chu sang phieu bep that bai: $e',
          );
        }
      }
    } catch (e, st) {
      AppLogger.error(
        'order',
        'Luu ghi chu mon ${item.productName} that bai: $e',
        e,
        st,
      );
    }
    // Bảng bàn đã đóng trong lúc lưu thì không còn gì để làm mới (ref lúc này ném lỗi).
    if (mounted) ref.invalidate(sessionItemsProvider(widget.session.id));
  }

  // ── Gửi bếp ──────────────────────────────────────────────────────────────
  Future<void> _sendToKitchen(List<BanSessionItemModel> items) async {
    // Lấy kho provider ngay lúc bấm: bảng bàn đóng giữa chừng thì `ref` ném lỗi và món không tới bếp
    // (KAY 16/11, bàn C 2). Đã bấm Gửi bếp thì phải gửi xong dù bảng đã đóng.
    final container = ProviderScope.containerOf(context, listen: false);
    if (!_sendKitchenLock.tryAcquire(
      DateTime.now(),
      onStale: (heldFor) => AppLogger.action(
        'send_kitchen_unlock',
        'Tự mở khóa gửi bếp bị kẹt',
        table: widget.table.label,
        sessionId: widget.session.id,
        result: 'kẹt ${heldFor.inSeconds}s',
        level: 'WARNING',
        critical: true,
      ),
    )) {
      AppLogger.action(
        'send_kitchen_blocked',
        'Gửi bếp bị bỏ qua: đang gửi lần trước',
        table: widget.table.label,
        sessionId: widget.session.id,
        level: 'WARNING',
      );
      return;
    }
    final stopwatch = Stopwatch()..start();
    // Bật trạng thái đang gửi NGAY lúc bấm (kể cả khi còn món đang lưu nền) để nút phản hồi tức thì.
    if (mounted) {
      setState(() {
        _isSendingToKitchen = true;
      });
    }
    var unsentNow = items.where((i) => i.kitchenStatus == 'chua_gui').toList();
    try {
      // Món vừa thêm còn đang lưu nền: chờ lưu xong rồi ghép thẳng các dòng đã lưu (không tốn thêm
      // 1 chuyến mạng fetchActiveSessionItems thừa).
      final pendingSnapshot = BanRepository.pendingFor(widget.session.id);
      if (pendingSnapshot.isNotEmpty) {
        if (!await _awaitPendingAdds(invalidateAfter: false)) return;
        items = mergeSavedPendingItems(items, pendingSnapshot);
        unsentNow = items.where((i) => i.kitchenStatus == 'chua_gui').toList();
      }
      if (unsentNow.isEmpty) return;
      AppLogger.action(
        'send_kitchen_click',
        'Bấm Gửi bếp',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: unsentNow.length,
        extra: {'qty': unsentNow.fold<double>(0, (s, i) => s + i.quantity).toInt()},
      );
      final List<BanSessionItemModel> updatedItems = [];
      final savedReps = <String>{};
      final noteUpdates = <Future<void>>[];
      // Lưu ghi chú người dùng đã gõ vào database song song trước khi gửi (chống race condition).
      // Chỉ ghi các ô đã sửa trên máy này; món gộp dùng ô của dòng đại diện.
      for (final item in items) {
        if (item.kitchenStatus == 'chua_gui') {
          final rep = _noteRepOf[item.id] ?? item.id;
          final ctrl = _noteControllers[rep];
          if (ctrl != null && _dirtyNoteIds.contains(rep)) {
            final newNote = ctrl.text.trim();
            final oldNote = item.note?.trim() ?? '';
            if (newNote != oldNote) {
              noteUpdates.add(
                Supabase.instance.client
                    .from('ban_session_items')
                    .update({'note': newNote.isEmpty ? null : newNote})
                    .eq('id', item.id),
              );
              savedReps.add(rep);
              updatedItems.add(
                item.copyWith(
                  note: newNote.isEmpty ? null : newNote,
                  clearNote: newNote.isEmpty,
                ),
              );
              continue;
            }
          }
        }
        updatedItems.add(item);
      }
      if (noteUpdates.isNotEmpty) {
        await Future.wait(noteUpdates);
      }
      _dirtyNoteIds.removeAll(savedReps);
      await _sendToKitchenImpl(updatedItems, container).timeout(
        const Duration(seconds: 40),
        onTimeout: () => throw KitchenStepTimeout(
          'toàn bộ việc gửi bếp',
          const Duration(seconds: 40),
        ),
      );
      AppLogger.action(
        'send_kitchen',
        'Gửi bếp',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: unsentNow.length,
        result: 'ok ${stopwatch.elapsedMilliseconds}ms',
        critical: true,
      );
    } catch (e, st) {
      AppLogger.action(
        'send_kitchen',
        'Gửi bếp',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: unsentNow.length,
        result: 'LỖI $e',
        level: 'ERROR',
        critical: true,
      );
      debugPrint('[Kitchen] ❌ _sendToKitchen crash: $e\n$st');
      AppLogger.error(
        'order',
        'Gui bep that bai tai ${widget.zone.name} - ${widget.table.label}: $e',
        e,
        st,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '⚠️ Gửi bếp thất bại. Hãy chụp lại báo chủ app.',
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        );
      }
    } finally {
      _sendKitchenLock.release();
      if (mounted) {
        setState(() {
          _isSendingToKitchen = false;
        });
      }
    }
  }

  Future<void> _sendToKitchenImpl(
    List<BanSessionItemModel> items,
    ProviderContainer container,
  ) async {
    final unsent = items.where((i) => i.kitchenStatus == 'chua_gui').toList();
    if (unsent.isEmpty) return;

    final session = container.read(sessionProvider);
    // Ưu tiên lấy store_id có sẵn trong RAM (0ms); chỉ đọc storage nếu chưa có.
    String? storeId = session?.storeId;
    if (storeId == null || storeId.isEmpty) {
      final storeInfo = await kitchenStep(
        'lấy thông tin quán',
        StoreAuthService.getStoreInfo(),
        timeout: const Duration(seconds: 8),
      );
      storeId = storeInfo['store_id'];
    }
    if (storeId == null || storeId.isEmpty) {
      throw Exception('storeId null — chưa đăng nhập ?');
    }

    final unsentIds = unsent.map((i) => i.id).toList();

    // ‼️ BƯỚC 1: Ưu tiên gọi RPC nguyên tử send_kitchen_ticket_v2 (Chống duplicate & độ trễ < 200ms)
    try {
      final rpcRes = await Supabase.instance.client
          .rpc(
            'send_kitchen_ticket_v2',
            params: {
              'p_session_id': widget.session.id,
              'p_store_id': storeId,
              'p_table_label': widget.table.label,
              'p_zone_label': widget.zone.name,
              'p_note': session?.displayName,
              'p_item_ids': unsentIds,
            },
          )
          .timeout(const Duration(seconds: 8));

      if (rpcRes != null && rpcRes is Map) {
        final success = rpcRes['success'] == true;
        if (success) {
          container.invalidate(sessionItemsProvider(widget.session.id));
          final itemsSummary = unsent
              .map((i) => '${i.productName} (x${i.quantity.toInt()})')
              .join(', ');
          AppLogger.info(
            'order',
            'Gui bep thanh cong qua RPC tai ${widget.zone.name} - ${widget.table.label}: $itemsSummary (round: ${rpcRes['round']})',
          );
          HapticFeedback.heavyImpact();
          if (mounted) {
            final roundNum = (rpcRes['round'] as num?)?.toInt();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Text('🔥', style: TextStyle(fontSize: 18)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Đã gửi bếp${roundNum != null ? ' Đợt $roundNum' : ''} — ${unsent.length} món',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                backgroundColor: _kOrange,
                behavior: SnackBarBehavior.floating,
                duration: const Duration(seconds: 2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            );
          }
          return;
        }
      }
    } catch (rpcErr) {
      final errStr = rpcErr.toString();
      final isFunctionMissing =
          errStr.contains('PGRST202') ||
          errStr.contains('function') && errStr.contains('does not exist') ||
          errStr.contains('not found');
      if (!isFunctionMissing) {
        rethrow;
      }
      debugPrint(
        '[Kitchen] RPC send_kitchen_ticket_v2 chua deploy, fallback client steps: $rpcErr',
      );
    }

    // Fallback: Client-side steps nếu RPC chưa tồn tại trên backend cũ
    // ‼️ BƯỚC 2: Batch lookup station code TRƯỚC KHI tạo ticket trong DB
    final productIds = unsent.map((i) => i.productId).toList();
    try {
      Supabase.instance.client.rest.headers['x-store-id'] = storeId;
    } catch (_) {}
    final productRows = await kitchenStep(
      'đọc nhóm bếp của món',
      Supabase.instance.client
          .from('products')
          .select('id, category, station_code')
          .inFilter('id', productIds),
    );
    final productInfoMap = <String, Map<String, dynamic>>{
      for (final r in productRows) r['id'] as String: r,
    };

    // Đếm đợt hiện tại
    final ticketsResp = await kitchenStep(
      'đếm đợt gửi bếp',
      Supabase.instance.client
          .from('kitchen_tickets')
          .select('id')
          .eq('session_id', widget.session.id),
    );
    final round = (ticketsResp as List).length + 1;

    final ticketId = const Uuid().v4();
    final now = DateTime.now().toUtc().toIso8601String();

    // ‼️ BƯỚC 2: Tạo KitchenTicket + KitchenTicketItems trong cùng 1 khối bảo vệ nguyên tử
    bool ticketCreated = false;
    try {
      await kitchenStep('tạo phiếu bếp', Supabase.instance.client.from('kitchen_tickets').insert({
        'id': ticketId,
        'store_id': storeId,
        'session_id': widget.session.id,
        'table_label': widget.table.label,
        'zone_label': widget.zone.name,
        'round': round,
        'status': 'cho',
        'sent_at': now,
        'note': session?.displayName,
      }));
      ticketCreated = true;

      final List<Map<String, dynamic>> itemRows = [];
      for (final item in unsent) {
        final pInfo = productInfoMap[item.productId];
        final stationCode = pInfo?['station_code'] as String? ?? 'nong';
        itemRows.add({
          'id': const Uuid().v4(),
          'store_id': storeId,
          'ticket_id': ticketId,
          'session_item_id': item.id,
          'product_id': item.productId,
          'name':
              item.productName, // Hỗ trợ cột 'name' của schema cũ (NOT NULL)
          'product_name':
              item.productName, // Hỗ trợ cột 'product_name' của schema mới
          'qty': item.quantity.toInt(), // Hỗ trợ cột 'qty' của schema cũ
          'quantity': item.quantity, // Hỗ trợ cột 'quantity' của schema mới
          'free_note': item.note,
          'kitchen_note': item.modifiersJson, // Hỗ trợ cột 'kitchen_note'
          'modifiers_json': item.modifiersJson, // Hỗ trợ cột 'modifiers_json'
          'station_code': stationCode,
          'done': false,
        });
      }

      if (itemRows.isNotEmpty) {
        await kitchenStep(
          'ghi món vào phiếu bếp',
          Supabase.instance.client.from('kitchen_ticket_items').insert(itemRows),
        );
      }

      final unsentIds = unsent.map((i) => i.id).toList();
      await kitchenStep(
        'đánh dấu món đã gửi',
        Supabase.instance.client
            .from('ban_session_items')
            .update({'kitchen_status': 'da_gui'})
            .inFilter('id', unsentIds),
      );

      // Invalidate stream provider immediately so UI updates to 'da_gui' without waiting for realtime/poll
      container.invalidate(sessionItemsProvider(widget.session.id));

      final itemsSummary = unsent
          .map((i) => '${i.productName} (x${i.quantity.toInt()})')
          .join(', ');
      AppLogger.info(
        'order',
        'Gui bep thanh cong tai ${widget.zone.name} - ${widget.table.label}: $itemsSummary',
      );
    } catch (e) {
      debugPrint('[Kitchen] ❌ Lỗi gửi bếp: $e');
      if (ticketCreated) {
        try {
          await Supabase.instance.client
              .from('kitchen_tickets')
              .delete()
              .eq('id', ticketId);
        } catch (delErr) {
          debugPrint(
            '[Kitchen] ❌ Không thể rollback ticket $ticketId: $delErr',
          );
        }
      }
      final unsentIds = unsent.map((i) => i.id).toList();
      try {
        await Supabase.instance.client
            .from('ban_session_items')
            .update({'kitchen_status': 'chua_gui'})
            .inFilter('id', unsentIds);
      } catch (_) {}
      rethrow; // đẩy lỗi lên wrapper để hiện SnackBar và ghi AppLogger
    }

    // Tự động in bếp bằng StationPrinterDispatcher (hỗ trợ phân chia 4 trạm in mới)
    try {
      final settings = container.read(printerSettingsProvider);
      final kitchenCfg = StationPrinterDispatcher.effectiveSettings(settings);
      final hasKitchenPrinter =
          (kitchenCfg.bepNong.enabled &&
              kitchenCfg.bepNong.name.trim().isNotEmpty) ||
          (kitchenCfg.bepBar.enabled &&
              kitchenCfg.bepBar.name.trim().isNotEmpty);
      if (settings.autoPrintKitchen &&
          shouldAutoPrintLocally(
            isWeb: kIsWeb,
            centralRoutingEnabled: settings.centralPrintRoutingEnabled,
            hasPrintServerOwner: hasActivePrintServerOwner(settings.ownerState),
            allowPrintServerFallback: settings.isDesignatedPrintServerDevice,
          )) {
        final List<BillItem> billItems = [];
        for (final item in unsent) {
          final pInfo = productInfoMap[item.productId];
          final stationCode = pInfo?['station_code'] as String? ?? 'nong';
          billItems.add(
            BillItem(
              name: item.productName,
              qty: item.quantity.toInt(),
              price: 0, // In bếp không hiển thị giá
              // Trước chỉ in ghi chú: bếp không biết món có topping.
              note: noteWithExtras(
                item.note,
                item.modifiersJson,
                lineQty: item.quantity,
              ),
              stationCode: stationCode,
            ),
          );
        }

        final session = container.read(sessionProvider);
        final storeInfo = await StoreAuthService.getStoreInfo();
        final billData = BillData(
          shopName: storeInfo['store_name'] ?? 'QUÁN NHỎ POS',
          shopAddress: storeInfo['address'] ?? '',
          shopPhone: storeInfo['phone'] ?? '',
          orderNumber: 'Bep-$round',
          createdAt: DateTime.now(),
          tableName: widget.table.label,
          items: billItems,
          subtotal: 0,
          total: 0,
          type: BillType.kitchen,
          note: '',
          waiterName: _resolveWaiterName(unsent, session?.displayName),
        );

        await StationPrinterDispatcher.printBill(billData, settings);
      }
    } catch (e) {
      debugPrint('[Kitchen] ❌ Lỗi in bếp qua StationPrinterDispatcher: $e');
    }

    HapticFeedback.heavyImpact();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Text('🔥', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 8),
              Text(
                'Đã gửi bếp Đợt $round — ${unsent.length} món',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          backgroundColor: _kOrange,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  /// Auto-print phiếu bếp qua máy in nhiệt Wi-Fi (nếu enabled)
  Future<void> _autoPrintTicket({
    required String tableLabel,
    required String zoneLabel,
    required int round,
    required List<BanSessionItemModel> items,
    required int sentAt,
  }) async {
    try {
      final config = await PrinterSettingsService.load();
      if (!config.enabled || !config.isConfigured) return;

      final ticketItems = items.map((i) {
        // ✅ R3-01: Parse modifiersJson → modifiers list cho máy in nhiệt
        final List<String> modifierLines = [];
        if (i.modifiersJson != null) {
          try {
            final extras = jsonDecode(i.modifiersJson!) as List<dynamic>;
            for (final e in extras) {
              if (e is Map) {
                final name = e['name'] as String? ?? '';
                final qty = e['qty'];
                final type = e['type'] as String? ?? '';
                if (name.isEmpty) continue;
                modifierLines.add(
                  (type == 'topping' && qty != null && qty != 1)
                      ? '$name x$qty'
                      : name,
                );
              }
            }
          } catch (_) {}
        }
        return TicketItemData(
          name: i.productName,
          quantity: i.quantity,
          modifiers: modifierLines,
          note: i.note,
        );
      }).toList();

      final result = await ThermalPrinterService.printKitchenTicket(
        printerIp: config.ip,
        port: config.port,
        tableLabel: tableLabel,
        zoneLabel: zoneLabel,
        round: round,
        items: ticketItems,
        sentAt: sentAt,
      );

      if (!result.ok && mounted) {
        // Hiển thị lỗi nhẹ nhàng — không block workflow
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '🖨️ Không in được phiếu bếp: ${result.error}',
              style: GoogleFonts.plusJakartaSans(fontSize: 12),
            ),
            backgroundColor: Colors.orange.shade700,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (_) {
      // Lỗi in không được block workflow gửi bếp
    }
  }

  Future<Map<String, String>?> _verifyManagerApproval() async {
    if (!mounted) return null;
    final session = ref.read(sessionProvider);
    final canonical = StaffService.canonicalRole(session?.role ?? '');
    final isManager =
        session?.isOwner == true ||
        canonical == 'owner' ||
        canonical == 'manager';

    if (isManager) {
      AppLogger.action(
        'manager_approval',
        'Quản lý tự duyệt',
        table: widget.table.label,
        sessionId: widget.session.id,
        approver: session!.displayName,
        result: 'ok',
        critical: true,
      );
      return {'id': session.userId, 'name': session.displayName};
    }

    final storeId = session?.storeId;
    if (storeId == null || !mounted) return null;

    final approved = await showDialog<Map<String, String>?>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => ManagerPinInputDialog(storeId: storeId),
    );
    // Không bao giờ ghi PIN; chỉ ghi kết quả và tên người duyệt.
    AppLogger.action(
      'manager_approval',
      'Duyệt bằng PIN quản lý',
      table: widget.table.label,
      sessionId: widget.session.id,
      approver: approved?['name'],
      result: approved == null ? 'không duyệt/hủy' : 'ok',
      critical: true,
      level: approved == null ? 'WARNING' : 'INFO',
    );
    return approved;
  }

  Future<String?> _askCancelTableReason() async {
    String? selectedReason;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(
            'Lý do huỷ bàn *',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in [
                'Khách đổi ý',
                'Mở nhầm bàn',
                'Gộp/Chuyển bàn',
                'Khác',
              ])
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r, style: GoogleFonts.plusJakartaSans(fontSize: 13)),
                  value: r,
                  groupValue: selectedReason,
                  onChanged: (v) => setS(() => selectedReason = v),
                  activeColor: _kOrange,
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: selectedReason == null
                  ? null
                  : () => Navigator.pop(ctx, selectedReason),
              child: Text(
                'Đồng ý',
                style: GoogleFonts.plusJakartaSans(
                  color: selectedReason == null ? Colors.grey : _kRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _askWastageReasonAndResponsibilityCommitment(
    String managerName,
  ) async {
    String? selectedReason;
    bool committed = false;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              const Icon(Icons.gavel_rounded, color: _kRed, size: 22),
              const SizedBox(width: 8),
              Text(
                'Cam kết trách nhiệm',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w800,
                  color: _kRed,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Quản lý: $managerName',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: _kNavy,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Bàn đã có món đang làm hoặc đã làm xong. Vui lòng chọn lý do hao phí và tích xác nhận chịu trách nhiệm:',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 12),
              for (final r in [
                'Khách bỏ trốn / bùng bill',
                'Bếp làm sai món / hỏng đồ',
                'Nhân viên order nhầm đã nấu',
                'Khách đổi ý khi đang nấu',
                'Lý do hao phí khác',
              ])
                RadioListTile<String>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r, style: GoogleFonts.plusJakartaSans(fontSize: 13)),
                  value: r,
                  groupValue: selectedReason,
                  onChanged: (v) => setS(() => selectedReason = v),
                  activeColor: _kRed,
                ),
              const Divider(height: 24),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'Tôi xác nhận chịu trách nhiệm cho các món đã chế biến bị huỷ bỏ.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kRed,
                  ),
                ),
                value: committed,
                onChanged: (v) => setS(() => committed = v ?? false),
                activeColor: _kRed,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: Text('Hủy', style: GoogleFonts.plusJakartaSans(color: Colors.grey)),
            ),
            ElevatedButton(
              onPressed: (selectedReason == null || !committed)
                  ? null
                  : () => Navigator.pop(
                      ctx,
                      '[HAO PHÍ - $selectedReason] Đã ký cam kết chịu trách nhiệm',
                    ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _kRed,
                disabledBackgroundColor: Colors.grey.shade300,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                'Đồng ý huỷ bàn',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cancelSession() async {
    if (!await _awaitPendingAdds()) return;
    var items = ref.read(sessionItemsProvider(widget.session.id)).value ?? [];
    // Bàn tính giờ mở quá 5 phút: chốt giờ trước. Dòng tiền giờ ("xong") kéo theo luật duyệt huỷ bàn
    // sẵn có bên dưới (PIN Quản lý + lý do). Máy chủ cũng chặn huỷ khi chưa chốt (TINH_GIO_HUY_CAN_CHOT).
    final mocMs = ref.read(activeSessionsProvider).value?[widget.table.id]?.gioBatDau ??
        widget.session.gioBatDau ??
        (widget.table.tinhGio ? widget.session.openedAt : null);
    if (mocMs != null &&
        huyBanCanChotTruoc(
          gioBatDau: DateTime.fromMillisecondsSinceEpoch(mocMs),
          daCoDongGioCuaDoan: items.any((i) => i.gioTu == mocMs),
          luc: DateTime.now(),
        )) {
      final chot = await _banRepo.chotGio(widget.session.id);
      if (!mounted) return;
      if (chot['success'] != true) {
        _baoLoiChuyenBan('Chưa chốt được giờ để huỷ bàn: ${chot['message'] ?? 'lỗi mạng'}');
        return;
      }
      ref.invalidate(sessionItemsProvider(widget.session.id));
      try {
        items = await ref.read(sessionItemsProvider(widget.session.id).future);
      } catch (_) {}
      if (!mounted) return;
    }
    final activeItems = items.where((i) => i.kitchenStatus != 'huy').toList();
    final hasCookingOrDone = activeItems.any(
      (i) => i.kitchenStatus == 'dang_lam' || i.kitchenStatus == 'xong',
    );

    String? reason;
    Map<String, String>? approval;

    if (hasCookingOrDone) {
      // ── CHẾ ĐỘ 2 LỚP BẢO MẬT (Đã nấu hoặc đang nấu) ──────────────────────────
      // Lớp 1: Cảnh báo đỏ nổi bật & Yêu cầu PIN Quản lý khẩn cấp
      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: _kRed, size: 22),
              const SizedBox(width: 8),
              Text(
                'Huỷ bàn khẩn cấp?',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  color: _kRed,
                ),
              ),
            ],
          ),
          content: Text(
            'Cảnh báo cực kỳ quan trọng:\nBàn này đã có món đang chế biến hoặc đã nấu xong! Việc huỷ bàn sẽ gây thất thoát chi phí & hao phí nguyên liệu chế biến.\n\nBạn có thực sự muốn tiếp tục?',
            style: GoogleFonts.plusJakartaSans(height: 1.4, fontSize: 13.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Không', style: GoogleFonts.plusJakartaSans(color: _kNavy)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                'Tiếp tục',
                style: GoogleFonts.plusJakartaSans(
                  color: _kRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
      if (confirm != true) return;

      // Xác minh mã PIN Quản lý
      approval = await _verifyManagerApproval();
      if (approval == null) return;

      // Lớp 2: Cam kết trách nhiệm & Lý do hao phí bắt buộc
      reason = await _askWastageReasonAndResponsibilityCommitment(
        approval['name'] ?? 'Quản lý',
      );
      if (reason == null) return;
    } else {
      // ── CHẾ ĐỘ THÔNG THƯỜNG (Chưa nấu) ────────────────────────────────────
      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text(
            'Huỷ bàn?',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
          ),
          content: Text(
            'Tất cả món đã gọi sẽ bị xoá.',
            style: GoogleFonts.plusJakartaSans(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('Không', style: GoogleFonts.plusJakartaSans(color: _kNavy)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                'Huỷ bàn',
                style: GoogleFonts.plusJakartaSans(
                  color: _kRed,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
      if (confirm != true) return;

      // 1. Phê duyệt Quản lý
      approval = await _verifyManagerApproval();
      if (approval == null) return;

      // 2. Hỏi lý do huỷ bàn
      reason = await _askCancelTableReason();
      if (reason == null) return;
    }

    setState(() => _isCancelling = true);
    var cancelled = false;
    try {
      final session = ref.read(sessionProvider);
      final activeItemsForLog = items
          .where((i) => i.kitchenStatus != 'huy')
          .toList();
      final total = activeItemsForLog.fold<double>(0, (s, i) => s + i.subtotal);
      final details = activeItemsForLog
          .map(
            (i) => {
              'product_name': i.productName,
              'quantity': i.quantity,
              'subtotal': i.subtotal,
            },
          )
          .toList();
      final client = Supabase.instance.client;
      final storeInfo = await StoreAuthService.getStoreInfo();
      final storeId = storeInfo['store_id'] as String?;

      // Trigger guard_ban_item_financial_change_v5 CHẶN sửa món khi phiên không còn
      // 'open' -> mọi bước phụ phải xong TRƯỚC, đóng phiên là bước CUỐI CÙNG.
      // (Thứ tự cũ đóng phiên trước nên bước món bị chặn, lỗi bị nuốt, phiên mất mà
      // không có audit/bill và phiếu bếp mồ côi.)
      await runCancelSteps(
        sessionId: widget.session.id,
        tableLabel: widget.table.label,
        steps: [
          // Audit trước để còn đủ thông tin món/tiền (nếu các bước sau lỗi rồi thử lại).
          CancelStep('ghi audit hủy bàn', () async {
            final auditOk = await _banRepo.logVoidEvent(
              voidType: 'cancel_table',
              referenceId: widget.session.id,
              label: widget.table.label,
              requestedByUserId: session?.userId ?? '',
              requestedByName: session?.displayName ?? 'Nhân viên',
              approvedByUserId: approval!['id'] ?? '',
              approvedByName: approval['name'] ?? 'Quản lý',
              reason: reason!,
              amount: total,
              details: details,
            );
            if (!auditOk) throw Exception('không ghi được void_audit_logs');
          }),
          CancelStep('đánh dấu món đã hủy', () async {
            await client
                .from('ban_session_items')
                .update({'kitchen_status': 'huy'})
                .eq('session_id', widget.session.id)
                .neq('kitchen_status', 'huy');
          }),
          CancelStep('hủy phiếu bếp', () async {
            await client
                .from('kitchen_tickets')
                // done_at = giờ huỷ: màn bếp hiện thẻ "ĐÃ HUỶ" 15 phút tính từ đây.
                .update({
                  'status': 'huy',
                  'done_at': DateTime.now().toUtc().toIso8601String(),
                })
                .eq('session_id', widget.session.id)
                .inFilter('status', ['cho', 'dang_lam']);
          }),
          // Log để bếp thấy banner hủy bàn: phụ, lỗi thì ghi log chứ không chặn hủy.
          CancelStep('ghi void log cho bếp', () async {
            if (storeId == null) return;
            final voidLogs = <Map<String, dynamic>>[
              for (final item in activeItemsForLog)
                if (const [
                  'da_gui',
                  'dang_lam',
                  'xong',
                ].contains(item.kitchenStatus))
                  {
                    'store_id': storeId,
                    'session_id': widget.session.id,
                    'table_label': widget.table.label,
                    'product_name': item.productName,
                    'action': 'cancel',
                    'old_qty': item.quantity,
                    'new_qty': 0,
                    'reason': 'Huỷ bàn: $reason',
                    'staff_name': approval!['name'] ?? 'Quản lý',
                  },
            ];
            if (voidLogs.isNotEmpty) {
              await client.from('ban_session_void_logs').insert(voidLogs);
            }
          }, optional: true),
        ],
        closeSession: () async {
          await client
              .from('ban_sessions')
              .update({
                'status': 'cancelled',
                'closed_at': DateTime.now().toUtc().toIso8601String(),
              })
              .eq('id', widget.session.id);
        },
      );
      cancelled = true;
      AppLogger.action(
        'cancel_table',
        'Hủy bàn',
        table: widget.table.label,
        sessionId: widget.session.id,
        lines: activeItemsForLog.length,
        total: total,
        approver: approval!['name'],
        reason: reason,
        result: 'ok',
        critical: true,
        extra: {'requested_by': session?.displayName, 'items': details},
      );
      ref.invalidate(activeSessionsProvider);
    } catch (e, st) {
      AppLogger.action(
        'cancel_table',
        'Hủy bàn',
        table: widget.table.label,
        sessionId: widget.session.id,
        approver: approval?['name'],
        reason: reason,
        result: 'LỖI ${e is CancelStepFailure ? e.step : e}',
        critical: true,
        level: 'ERROR',
      );
      AppLogger.error(
        'ban_screen',
        'HỦY BÀN THẤT BẠI ${widget.table.label} (phiên ${widget.session.id}): $e',
        e,
        st,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Hủy bàn CHƯA hoàn tất (${e is CancelStepFailure ? e.step : 'lỗi hệ thống'}). '
              'Bàn vẫn mở — kiểm tra mạng rồi hủy lại, hoặc báo chủ quán.',
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCancelling = false);
        // Chỉ đóng bảng bàn khi hủy thành công; lỗi thì giữ để nhân viên thấy và thử lại.
        if (cancelled) Navigator.pop(context);
      }
    }
  }

  /// Chuyển bàn ([gop] = false) hoặc gộp bàn. Có tính giờ (phiên nguồn đang chạy giờ, hoặc bàn đích là
  /// bàn tính giờ) thì máy chủ làm trọn: chốt giờ bàn cũ theo giá bàn cũ rồi mới dời. Trả câu lỗi, null = xong.
  Future<String?> _chuyenHoacGop(String banDichId, {String? phienDichId, required bool gop}) async {
    Future<String?> quaMayChu() async {
      final r = await _banRepo.chuyenBanTinhGio(widget.session.id, banDichId);
      if (r['success'] != true) return r['message'] as String? ?? 'Chưa chuyển được bàn';
      // Gộp bàn có cọc: máy chủ mang cọc sang bàn đích; bàn đích đã có cọc của khách khác thì không mang (tránh trừ
      // nhầm ví) → báo thu ngân xử lý cọc trong Lịch đặt.
      final d = r['data'] as Map?;
      final cocTien = (d?['coc_tien'] as num?)?.toDouble() ?? 0;
      if (mounted && cocTien > 0) {
        final mang = d?['coc_mang'] == true;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            mang
                ? 'Đã mang cọc ${fmtVnd(cocTien)} sang bàn mới: thanh toán bàn đó sẽ tự trừ cọc.'
                : 'Bàn mới đã có cọc của khách khác nên cọc ${fmtVnd(cocTien)} chưa mang sang. '
                    'Vào Lịch đặt, chạm lượt đặt đó, chọn "Xử lý tiền cọc".',
            style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
          ),
          backgroundColor: mang ? const Color(0xFF0D9488) : const Color(0xFFF97316),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: mang ? 4 : 10),
        ));
      }
      return null;
    }

    final banDich = (ref.read(allBanTablesProvider).value ?? const <BanTableModel>[])
        .firstWhereOrNull((b) => b.id == banDichId);
    final phienNguon = ref.read(activeSessionsProvider).value?[widget.table.id] ?? widget.session;
    if (canChuyenBangMayChu(
      phienDangTinhGio: phienNguon.gioBatDau != null || widget.table.tinhGio,
      banDichTinhGio: banDich?.tinhGio ?? false,
    )) {
      return quaMayChu();
    }
    try {
      if (gop) {
        await _banRepo.mergeSession(
          sourceSessionId: widget.session.id,
          targetTableId: banDichId,
          targetSessionId: phienDichId,
        );
      } else {
        await _banRepo.transferSession(widget.session.id, banDichId);
      }
      return null;
    } catch (e) {
      // Máy này chưa biết bàn có tính giờ (danh sách bàn cũ) → máy chủ chặn → đi đường máy chủ.
      if ('$e'.contains('TINH_GIO_')) return quaMayChu();
      rethrow;
    }
  }

  void _baoLoiChuyenBan(String loi) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(loi, style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600)),
        backgroundColor: _kRed,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _transferTable() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TransferTableSheet(
        currentTableId: widget.table.id,
        currentTableLabel: widget.table.label,
        activeSessions: ref.read(activeSessionsProvider).value ?? {},
        onConfirm: (newTableId) async {
          final loi = await _chuyenHoacGop(newTableId, gop: false);
          if (loi != null) return _baoLoiChuyenBan(loi);
          ref.invalidate(activeSessionsProvider);
          if (mounted) {
            Navigator.pop(context); // đóng session sheet
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Chuyển bàn thành công!',
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                backgroundColor: _kGreen,
                behavior: SnackBarBehavior.floating,
                margin: const EdgeInsets.all(12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            );
          }
        },
      ),
    );
  }

  Future<void> _mergeTable() async {
    final activeSessions = ref.read(activeSessionsProvider).value ?? {};
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TransferTableSheet(
        currentTableId: widget.table.id,
        currentTableLabel: widget.table.label,
        activeSessions: activeSessions,
        isMergeMode: true,
        onConfirm: (targetTableId) async {
          if (!await _awaitPendingAdds()) return;
          final targetSession = activeSessions[targetTableId];
          final loi = await _chuyenHoacGop(targetTableId, phienDichId: targetSession?.id, gop: true);
          if (loi != null) return _baoLoiChuyenBan(loi);
          ref.invalidate(activeSessionsProvider);
          if (mounted) {
            Navigator.pop(context); // đóng session sheet
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Gộp bàn thành công!',
                      style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                backgroundColor: _kGreen,
                behavior: SnackBarBehavior.floating,
                margin: const EdgeInsets.all(12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            );
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settled = _settledItems;
    final itemsAsync = settled != null
        ? AsyncValue.data(settled)
        : ref.watch(sessionItemsProvider(widget.session.id));
    final zoneColor = Color(widget.zone.colorValue);

    return PopScope(
      canPop: !_isCancelling,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Stack(
          children: [
            Container(
              decoration: const BoxDecoration(
                color: _kCream,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _kNavy.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: zoneColor,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                widget.table.label,
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${widget.session.guestCount} khách',
                              style: GoogleFonts.plusJakartaSans(
                                color: _kNavy.withValues(alpha: 0.5),
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        // Các nút thao tác bàn: xuống dòng khi màn hẹp (tránh tràn chữ)
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Nút Chuyển bàn
                                GestureDetector(
                                  onTap: _transferTable,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _kAmber.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: _kAmber.withValues(alpha: 0.2),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.swap_horiz_rounded,
                                          size: 14,
                                          color: _kAmber,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Chuyển',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: _kAmber,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Nút Gộp bàn
                                GestureDetector(
                                  onTap: _mergeTable,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(
                                        0xFF2563EB,
                                      ).withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(
                                          0xFF2563EB,
                                        ).withValues(alpha: 0.2),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.merge_type_rounded,
                                          size: 14,
                                          color: Color(0xFF2563EB),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Gộp bàn',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: const Color(0xFF2563EB),
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: _cancelSession,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _kRed.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: _kRed.withValues(alpha: 0.2),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.cancel_rounded,
                                          size: 14,
                                          color: _kRed,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          'Huỷ bàn',
                                          style: GoogleFonts.plusJakartaSans(
                                            color: _kRed,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Divider(height: 1, color: _kNavy.withValues(alpha: 0.08)),
                  Expanded(
                    child: itemsAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (e, st) {
                        AppLogger.error(
                          'ban_screen',
                          'Tải món trong bàn thất bại: $e',
                          e,
                          st,
                        );
                        return const Center(
                          child: Text(
                            'Tải món thất bại. Hãy chụp lại báo chủ app.',
                          ),
                        );
                      },
                      data: (items) {
                        final pendingAdds = settled != null
                            ? const <PendingItemAdd>[]
                            : BanRepository.pendingFor(widget.session.id);
                        if (items.isEmpty && pendingAdds.isEmpty) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(32),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(24),
                                  boxShadow: [
                                    BoxShadow(
                                      color: _kNavy.withValues(alpha: 0.03),
                                      blurRadius: 16,
                                      offset: const Offset(0, 6),
                                    ),
                                  ],
                                  border: Border.all(
                                    color: _kNavy.withValues(alpha: 0.06),
                                  ),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      '🍽️',
                                      style: TextStyle(fontSize: 54),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      'Chưa có món nào được chọn',
                                      style: GoogleFonts.plusJakartaSans(
                                        color: _kNavy,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Bấm Gọi món bên dưới để thêm món ăn và thức uống thơm ngon cho khách nhé!',
                                      textAlign: TextAlign.center,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: _kNavy.withValues(alpha: 0.45),
                                        fontSize: 12.5,
                                        height: 1.45,
                                      ),
                                    ),
                                    const SizedBox(height: 22),
                                    ElevatedButton.icon(
                                      onPressed: _addItems,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: _kNavy,
                                        foregroundColor: Colors.white,
                                        elevation: 4,
                                        shadowColor: _kNavy.withValues(
                                          alpha: 0.25,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 28,
                                          vertical: 14,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.add_rounded,
                                        size: 20,
                                      ),
                                      label: Text(
                                        'Gọi món ngay',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    // Bàn tính giờ: khách chỉ chơi, không gọi đồ vẫn phải tính tiền giờ được.
                                    if (widget.table.tinhGio || widget.session.gioBatDau != null) ...[
                                      const SizedBox(height: 18),
                                      _daiDangTinhGio(const []),
                                      SizedBox(
                                        width: double.infinity,
                                        height: 52,
                                        child: OutlinedButton.icon(
                                          onPressed: () => _openCheckout(0, const []),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: _kNavy,
                                            side: const BorderSide(color: _kNavy, width: 1.5),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(16),
                                            ),
                                          ),
                                          icon: const Icon(Icons.payments_rounded, size: 20),
                                          label: Text(
                                            'Tính tiền giờ',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        }
                        print(
                          '[UI DEBUG] TableSessionSheet received items length: ${items.length}',
                        );
                        // ‼️ FIX #R3: Exclude món đã hủy khỏi tổng — tránh tính tiền món đã cancel
                        final rawActiveItems = items
                            .where((i) => i.kitchenStatus != 'huy')
                            .toList();
                        final Map<String, BanSessionItemModel>
                        groupedActiveMap = {};
                        // Gộp theo key = product_id + price + note + modifiers + kitchenStatus; món có topping ghi số
                        // tổng cả dòng không gộp — cộng số ly mà giữ topping dòng đầu thì bill in sai số topping.
                        String groupKey(BanSessionItemModel i) =>
                            '${i.productId}_${i.price.toStringAsFixed(2)}_${i.note?.trim() ?? ''}_${i.modifiersJson?.trim() ?? ''}_${i.kitchenStatus}'
                            '${hasLineTotalToppings(i.modifiersJson) ? '_${i.id}' : ''}';
                        for (final item in rawActiveItems) {
                          final key = groupKey(item);
                          if (groupedActiveMap.containsKey(key)) {
                            final prev = groupedActiveMap[key]!;
                            groupedActiveMap[key] = BanSessionItemModel(
                              id: prev.id,
                              sessionId: prev.sessionId,
                              productId: prev.productId,
                              productName: prev.productName,
                              price: prev.price,
                              quantity: prev.quantity + item.quantity,
                              note: prev.note,
                              modifiersJson: prev.modifiersJson,
                              addedAt: prev.addedAt,
                              kitchenStatus: prev.kitchenStatus,
                            );
                          } else {
                            groupedActiveMap[key] = item;
                          }
                        }
                        _noteGroupIds.clear();
                        _noteRepOf.clear();
                        _rowQty
                          ..clear()
                          ..addAll({for (final i in rawActiveItems) i.id: i.quantity});
                        for (final item in rawActiveItems) {
                          final rep = groupedActiveMap[groupKey(item)]!;
                          _noteRepOf[item.id] = rep.id;
                          (_noteGroupIds[rep.id] ??= []).add(item.id);
                        }
                        final activeItems = groupedActiveMap.values.toList()
                          ..sort((a, b) => a.addedAt.compareTo(b.addedAt));
                        print(
                          '[UI DEBUG] TableSessionSheet activeItems length: ${activeItems.length}',
                        );
                        final total = activeItems.fold<double>(
                          0,
                          (s, i) => s + i.subtotal,
                        );

                        return CustomScrollView(
                          slivers: [
                            // Giờ chơi đứng đầu, đồ uống bên dưới (như hoá đơn bàn bi da quen dùng).
                            SliverToBoxAdapter(
                              child: _daiDangTinhGio(
                                items,
                                margin: const EdgeInsets.fromLTRB(16, 8, 16, 30),
                              ),
                            ),
                            if (pendingAdds.isNotEmpty)
                              SliverToBoxAdapter(
                                child: _PendingAddsBox(
                                  batches: pendingAdds,
                                  onRetry: () => _banRepo.retryPendingAdds(
                                    widget.session.id,
                                  ),
                                ),
                              ),
                            SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (ctx, i) {
                                  final item = activeItems[i];

                                  // Sent items → không Dismissible (tránh gesture conflict với nút bên trong)
                                  // Unsent items → Dismissible swipe-to-delete bình thường
                                  // NUCLEAR FIX: Bỏ Dismissible hoàn toàn, dùng GestureDetector
                                  final _sentSts = [
                                    'da_gui',
                                    'dang_lam',
                                    'xong',
                                  ];
                                  final _isItemSent = _sentSts.contains(
                                    item.kitchenStatus,
                                  );
                                  return Container(
                                    key: ValueKey(item.id),
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 6,
                                    ),
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(20),
                                      boxShadow: [
                                        BoxShadow(
                                          color: _kNavy.withValues(alpha: 0.03),
                                          blurRadius: 12,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                      border: Border.all(
                                        color: _isItemSent
                                            ? _kNavy.withValues(alpha: 0.04)
                                            : _kNavy.withValues(alpha: 0.12),
                                        width: _isItemSent ? 1.0 : 1.5,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        // Tên món trải hết chiều ngang (trước đây bị ép thành cột hẹp bên trái, 4 dòng
                                        // trên Sunmi); hàng dưới: trạng thái bên trái, nút chỉnh + xoá bên phải.
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                item.productName,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontWeight: FontWeight.w700,
                                                  color: _kNavy,
                                                  fontSize: 14.5,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Text(
                                              fmtVnd(item.subtotal),
                                              style: GoogleFonts.plusJakartaSans(
                                                fontWeight: FontWeight.w800,
                                                color: _kNavy,
                                                fontSize: 14.5,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          item.addedBy != null && item.addedBy!.isNotEmpty
                                              ? '${fmtVnd(item.price)} · ${item.addedBy}'
                                              : fmtVnd(item.price),
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 12,
                                            color: _kNavy.withValues(alpha: 0.45),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            // dòng tiền giờ do máy chủ ghi ở trạng thái 'xong' → không gọi là "Bếp xong"
                                            _KitchenStatusDot(
                                              status: item.laTienGio && item.kitchenStatus != 'huy'
                                                  ? 'tien_gio'
                                                  : item.kitchenStatus,
                                            ),
                                            const Spacer(),
                                            if (!_isItemSent) ...[
                                              Container(
                                                decoration: BoxDecoration(
                                                  color: _kNavy.withValues(
                                                    alpha: 0.05,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 4,
                                                      vertical: 4,
                                                    ),
                                                child: Row(
                                                  children: [
                                                    GestureDetector(
                                                      onTap: () async {
                                                        HapticFeedback.selectionClick();
                                                        if (item.quantity > 1) {
                                                          await _updateItemQty(
                                                            item,
                                                            item.quantity
                                                                    .toInt() -
                                                                1,
                                                          );
                                                        } else {
                                                          await _removeItem(
                                                            item,
                                                          );
                                                        }
                                                      },
                                                      child: Container(
                                                        width: 28,
                                                        height: 28,
                                                        decoration: BoxDecoration(
                                                          color: Colors.white,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                8,
                                                              ),
                                                        ),
                                                        child: const Icon(
                                                          Icons.remove_rounded,
                                                          size: 14,
                                                          color: _kNavy,
                                                        ),
                                                      ),
                                                    ),
                                                    SizedBox(
                                                      width: 30,
                                                      child: Text(
                                                        item.quantity
                                                            .toStringAsFixed(0),
                                                        textAlign:
                                                            TextAlign.center,
                                                        style:
                                                            GoogleFonts.plusJakartaSans(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              color: _kNavy,
                                                              fontSize: 13,
                                                            ),
                                                      ),
                                                    ),
                                                    GestureDetector(
                                                      onTap: () async {
                                                        HapticFeedback.selectionClick();
                                                        await _updateItemQty(
                                                          item,
                                                          item.quantity
                                                                  .toInt() +
                                                              1,
                                                        );
                                                      },
                                                      child: Container(
                                                        width: 28,
                                                        height: 28,
                                                        decoration: BoxDecoration(
                                                          color: Colors.white,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                8,
                                                              ),
                                                        ),
                                                        child: const Icon(
                                                          Icons.add_rounded,
                                                          size: 14,
                                                          color: _kNavy,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ] else ...[
                                              // Món đã gửi bếp → chỉ hiện Text số lượng
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 5,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: _kNavy.withValues(
                                                    alpha: 0.05,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: Text(
                                                  'x${item.quantity.toStringAsFixed(0)}',
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontWeight: FontWeight.w800,
                                                    color: _kNavy,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const SizedBox(width: 8),
                                            GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () => _removeItem(item),
                                              child: Container(
                                                width: 30,
                                                height: 30,
                                                decoration: BoxDecoration(
                                                  color: _kRed.withValues(
                                                    alpha: 0.08,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                child: const Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 16,
                                                  color: _kRed,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        // ── Topping & modifiers chips từ modifiersJson ──────
                                        if (item.modifiersJson != null)
                                          Builder(
                                            builder: (_) {
                                              try {
                                                final extras =
                                                    jsonDecode(
                                                          item.modifiersJson!,
                                                        )
                                                        as List<dynamic>;
                                                if (extras.isEmpty)
                                                  return const SizedBox.shrink();
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 10,
                                                      ),
                                                  child: Wrap(
                                                    spacing: 6,
                                                    runSpacing: 6,
                                                    children: extras.map((e) {
                                                      final name =
                                                          e['name']
                                                              as String? ??
                                                          '';
                                                      final isTopping =
                                                          e['type'] ==
                                                          'topping';
                                                      final qty =
                                                          (e['qty'] as num?)
                                                              ?.toInt() ??
                                                          1;

                                                      return Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 10,
                                                              vertical: 4,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: isTopping
                                                              ? _kOrange
                                                                    .withValues(
                                                                      alpha:
                                                                          0.06,
                                                                    )
                                                              : _kNavy
                                                                    .withValues(
                                                                      alpha:
                                                                          0.05,
                                                                    ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                8,
                                                              ),
                                                          border: Border.all(
                                                            color: isTopping
                                                                ? _kOrange
                                                                      .withValues(
                                                                        alpha:
                                                                            0.2,
                                                                      )
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.1,
                                                                      ),
                                                            width: 1,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          isTopping
                                                              ? (qty > 1
                                                                    ? '🥗 $name ×$qty'
                                                                    : '🥗 $name')
                                                              : '✨ $name',
                                                          style: GoogleFonts.plusJakartaSans(
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: isTopping
                                                                ? _kOrange
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.75,
                                                                      ),
                                                          ),
                                                        ),
                                                      );
                                                    }).toList(),
                                                  ),
                                                );
                                              } catch (_) {
                                                return const SizedBox.shrink();
                                              }
                                            },
                                          ),
                                        if (item.quantity > 0)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 12,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Container(
                                                  decoration: BoxDecoration(
                                                    color: _kNavy.withValues(
                                                      alpha: 0.03,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                  child: _ItemNoteInput(
                                                    item: item,
                                                    onEdited: () =>
                                                        _dirtyNoteIds.add(
                                                          item.id,
                                                        ),
                                                    onCommit: (text) =>
                                                        _updateItemNote(
                                                          item,
                                                          text,
                                                        ),
                                                    focusNode: _noteFocusNodes
                                                        .putIfAbsent(
                                                          item.id,
                                                          () => FocusNode(),
                                                        ),
                                                    controller: _noteControllers
                                                        .putIfAbsent(
                                                          item.id,
                                                          () =>
                                                              TextEditingController(
                                                                text:
                                                                    item.note ??
                                                                    '',
                                                              ),
                                                        ),
                                                  ),
                                                ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 8,
                                                      ),
                                                  child: SizedBox(
                                                    height: 28,
                                                    child: ListView(
                                                      scrollDirection:
                                                          Axis.horizontal,
                                                      children:
                                                          notePresetsFor(
                                                            ref
                                                                .read(
                                                                  posProductsProvider,
                                                                )
                                                                .value
                                                                ?.where(
                                                                  (x) =>
                                                                      x.id ==
                                                                      item.productId,
                                                                )
                                                                .firstOrNull,
                                                            ref
                                                                .watch(
                                                                  productModifiersProvider(
                                                                    item.productId,
                                                                  ),
                                                                )
                                                                .value,
                                                          ).map((preset) {
                                                            final ctrl = _noteControllers
                                                                .putIfAbsent(
                                                                  item.id,
                                                                  () => TextEditingController(
                                                                    text:
                                                                        item.note ??
                                                                        '',
                                                                  ),
                                                                );
                                                            final currentText =
                                                                ctrl.text;
                                                            final isOn =
                                                                currentText
                                                                    .contains(
                                                                      preset,
                                                                    );
                                                            return Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    right: 6,
                                                                  ),
                                                              child: InkWell(
                                                                onTap: () {
                                                                  HapticFeedback.selectionClick();
                                                                  String
                                                                  newText;
                                                                  if (isOn) {
                                                                    newText = currentText
                                                                        .replaceAll(
                                                                          ', $preset',
                                                                          '',
                                                                        )
                                                                        .replaceAll(
                                                                          preset,
                                                                          '',
                                                                        )
                                                                        .trim()
                                                                        .replaceAll(
                                                                          RegExp(
                                                                            r'^,\s*|,\s*$',
                                                                          ),
                                                                          '',
                                                                        );
                                                                  } else {
                                                                    newText =
                                                                        currentText
                                                                            .isEmpty
                                                                        ? preset
                                                                        : '$currentText, $preset';
                                                                  }
                                                                  ctrl.text =
                                                                      newText;
                                                                  ctrl.selection = TextSelection.fromPosition(
                                                                    TextPosition(
                                                                      offset: newText
                                                                          .length,
                                                                    ),
                                                                  );

                                                                  _dirtyNoteIds
                                                                      .add(
                                                                        item.id,
                                                                      );
                                                                  _updateItemNote(
                                                                    item,
                                                                    newText,
                                                                  );
                                                                  setState(
                                                                    () {},
                                                                  );
                                                                },
                                                                child: Container(
                                                                  padding:
                                                                      const EdgeInsets.symmetric(
                                                                        horizontal:
                                                                            10,
                                                                      ),
                                                                  alignment:
                                                                      Alignment
                                                                          .center,
                                                                  decoration: BoxDecoration(
                                                                    color: isOn
                                                                        ? _kNavy
                                                                        : _kNavy.withValues(
                                                                            alpha:
                                                                                0.05,
                                                                          ),
                                                                    borderRadius:
                                                                        BorderRadius.circular(
                                                                          15,
                                                                        ),
                                                                    border: Border.all(
                                                                      color:
                                                                          isOn
                                                                          ? _kNavy
                                                                          : _kNavy.withValues(
                                                                              alpha: 0.1,
                                                                            ),
                                                                      width: 1,
                                                                    ),
                                                                  ),
                                                                  child: Text(
                                                                    preset,
                                                                    style: GoogleFonts.plusJakartaSans(
                                                                      fontSize:
                                                                          11,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                      color:
                                                                          isOn
                                                                          ? Colors.white
                                                                          : _kNavy.withValues(
                                                                              alpha: 0.6,
                                                                            ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            );
                                                          }).toList(),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                                childCount: activeItems
                                    .length, // ‼️ FIX: chỉ đếm món chưa huỷ
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    Divider(
                                      color: _kNavy.withValues(alpha: 0.1),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        // Bàn tính giờ: tổng gồm tiền giờ tạm tính, khớp số trên thẻ bàn.
                                        Consumer(
                                          builder: (context, ref, _) {
                                            final tg = _tamTinhGio(ref, items);
                                            return Text(
                                              tg == null ? 'TỔNG CỘNG' : 'TỔNG TẠM TÍNH\n(gồm tiền giờ)',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: _kNavy.withValues(
                                                  alpha: 0.6,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        Consumer(
                                          builder: (context, ref, _) => Text(
                                            // tong thay dòng giờ đã chốt bằng số tạm tính, không cộng trùng
                                            fmtVnd(_tamTinhGio(ref, items)?.t.tong ?? total),
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 28,
                                              fontWeight: FontWeight.w800,
                                              color: _kNavy,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    // Cảnh báo: món chưa gửi bếp quá 3 phút
                                    Builder(
                                      builder: (_) {
                                        final overdue = overdueUnsentItems(
                                          activeItems,
                                          DateTime.now(),
                                        );
                                        if (overdue.isEmpty) {
                                          return const SizedBox.shrink();
                                        }
                                        _logUnsentOverdueOnce(
                                          widget.table.label,
                                          widget.session.id,
                                          overdue,
                                        );
                                        return Container(
                                          width: double.infinity,
                                          margin: const EdgeInsets.only(
                                            bottom: 10,
                                          ),
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: _kRed.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            border: Border.all(
                                              color: _kRed.withValues(
                                                alpha: 0.4,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            '⚠ ${overdue.length} món CHƯA gửi bếp '
                                            'quá 3 phút — bấm "Gửi bếp" để bếp làm.',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w800,
                                              color: _kRed,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    // Action buttons — Thêm món + Gửi bếp
                                    Row(
                                      children: [
                                        Expanded(
                                          child: ElevatedButton.icon(
                                            onPressed: _addItems,
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: Colors.white,
                                              foregroundColor: _kNavy,
                                              elevation: 0,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 16,
                                                  ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                side: BorderSide(
                                                  color: _kNavy.withValues(
                                                    alpha: 0.15,
                                                  ),
                                                  width: 1.5,
                                                ),
                                              ),
                                            ),
                                            icon: const Icon(
                                              Icons.add_rounded,
                                              size: 18,
                                            ),
                                            label: Text(
                                              'Thêm món',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        _SendKitchenButton(
                                          unsentCount:
                                              items
                                                  .where(
                                                    (i) =>
                                                        i.kitchenStatus ==
                                                        'chua_gui',
                                                  )
                                                  .fold<int>(
                                                    0,
                                                    (sum, i) =>
                                                        sum + i.quantity.toInt(),
                                                  ) +
                                              pendingAdds.fold<int>(
                                                0,
                                                (sum, b) => sum + b.quantity.toInt(),
                                              ),
                                          onPressed: () async =>
                                              await _sendToKitchen(items),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),

                                    // Nút Thanh toán
                                    SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: total > 0
                                            ? () => _openCheckout(
                                                total,
                                                activeItems,
                                              )
                                            : null,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: zoneColor,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 16,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                          ),
                                          elevation: total > 0 ? 6 : 0,
                                          shadowColor: total > 0
                                              ? zoneColor.withValues(
                                                  alpha: 0.45,
                                                )
                                              : null,
                                          disabledBackgroundColor: _kNavy
                                              .withValues(alpha: 0.2),
                                        ),
                                        icon: const Icon(
                                          Icons.payments_rounded,
                                        ),
                                        label: Text(
                                          'Thanh toán',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 15,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (_isCancelling)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Đang huỷ bàn...',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// CHECKOUT SHEET — A2: 2-step confirm thanh toán
// ─────────────────────────────────────────────────────────────────────────────
class _CheckoutSheet extends ConsumerStatefulWidget {
  final double total;
  final List<BanSessionItemModel> items;
  final String tableName;
  final BanZoneModel zone;
  /// Cọc của lượt đặt (trong ví khách): khách hoá đơn khoá theo khách đã đặt, máy chủ tự trừ.
  final CocCuaPhien? coc;

  const _CheckoutSheet({
    required this.total,
    required this.items,
    required this.tableName,
    required this.zone,
    this.coc,
  });

  @override
  ConsumerState<_CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends ConsumerState<_CheckoutSheet> {
  String _payMethod = 'cash'; // cash | transfer | card
  // Customer loyalty
  String? _customerId;
  String? _customerName;
  int _customerPts = 0;
  int _stampCount = 0; // tem hiện tại trong vòng này
  int _stampThreshold = 10; // số tem cần để nhận thưởng
  int _redeemRate = 1000; // VNĐ mỗi điểm khi đổi (mặc định 1000đ/điểm)
  int _usePts = 0; // điểm muốn dùng giảm giá
  final _phoneCtrl = TextEditingController();
  final _cashReceivedCtrl = TextEditingController();
  final _surchargeCtrl = TextEditingController();
  double _shippingFee = 0;
  bool _searchingCustomer = false;
  bool _isSubmitting = false;
  /// Số dư ví tiền thật của khách đang chọn; [_traThemVi] = trả phần còn lại bằng ví.
  double _soDuVi = 0;
  bool _traThemVi = false;

  double get _cocTien => widget.coc?.tien ?? 0;
  /// Có cọc trong ví khách đã đặt → khách hoá đơn phải là khách đó (máy chủ chặn khách khác).
  bool get _khoaKhach => _cocTien > 0;
  double _viTru(double tong) =>
      _customerId == null ? 0 : tienTraBangVi(tong: tong, coc: _cocTien, traThem: _traThemVi ? tong : 0, soDu: _soDuVi);

  @override
  void initState() {
    super.initState();
    final c = widget.coc;
    if (c != null) {
      _customerId = c.customerId;
      _customerName = c.tenKhach;
      _soDuVi = c.soDuVi;
      _phoneCtrl.text = c.sdt ?? '';
      // nạp điểm / tem của khách như khi tìm bằng số điện thoại
      WidgetsBinding.instance.addPostFrameCallback((_) => _lookupCustomer());
    }
  }

  CouponModel? _appliedCoupon;
  double _couponDiscount = 0;

  void _recalculateCoupon() {
    if (_appliedCoupon == null) {
      _couponDiscount = 0;
      return;
    }
    final c = _appliedCoupon!;
    double d = 0;
    if (c.discountType == 'percent') {
      d = (widget.total * c.value / 100);
      if (c.maxDiscountAmount != null) {
        d = d.clamp(0.0, c.maxDiscountAmount!);
      }
    } else {
      d = c.value;
    }
    _couponDiscount = d.clamp(0.0, widget.total);
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _cashReceivedCtrl.dispose();
    _surchargeCtrl.dispose();
    super.dispose();
  }

  Future<void> _lookupCustomer() async {
    final phone = _phoneCtrl.text.trim();
    // khách của lượt đặt: đọc theo mã khi bàn có cọc hoặc số chưa bị sửa
    final coc = widget.coc != null && (_khoaKhach || phone == (widget.coc!.sdt ?? '')) ? widget.coc : null;
    if (phone.length < 9 && coc == null) return;
    setState(() {
      _searchingCustomer = true;
      // Bàn có cọc: giữ khách + số dư ví đã đọc cùng cọc; tra lại mà lỗi mạng thì màn vẫn trừ cọc đúng như máy chủ
      // (QC 28/11: xoá trước khi tra → mạng chập thì màn đòi đủ tổng, máy chủ vẫn trừ ví).
      if (coc == null) {
        _customerId = null;
        _customerName = null;
      }
      _usePts = 0;
    });
    try {
      final sb = Supabase.instance.client;
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) return;

      // ── Fetch customer ───────────────────────────────────────────────
      // Bàn có cọc: khách hoá đơn là khách đã đặt (máy chủ chặn khách khác) → đọc theo mã khách.
      final q = sb
          .from('customers')
          .select('id, name, loyalty_pts, stamp_count, real_balance')
          .eq('store_id', storeId)
          .eq('is_deleted', false);
      final res = await (coc != null ? q.eq('id', coc.customerId) : q.eq('phone', phone)).maybeSingle();

      // ── Fetch settings (redeem rate + stamp threshold) ───────────────
      if (storeId != null) {
        try {
          final settings = await sb
              .from('app_settings')
              .select('key, value')
              .eq('store_id', storeId)
              .inFilter('key', ['loyalty_redeem_rate', 'stamp_threshold']);
          for (final s in settings) {
            if (s['key'] == 'loyalty_redeem_rate') {
              _redeemRate =
                  int.tryParse(s['value'] as String? ?? '1000') ?? 1000;
            } else if (s['key'] == 'stamp_threshold') {
              _stampThreshold =
                  int.tryParse(s['value'] as String? ?? '10') ?? 10;
            }
          }
        } catch (_) {}
      }

      if (res != null && mounted) {
        setState(() {
          _customerId = res['id'] as String;
          _customerName = res['name'] as String? ?? phone;
          _customerPts = ((res['loyalty_pts'] as num?)?.toInt()) ?? 0;
          _stampCount = ((res['stamp_count'] as num?)?.toInt()) ?? 0;
          _soDuVi = ((res['real_balance'] as num?)?.toDouble()) ?? 0;
          _usePts = 0; // reset khi tìm khách mới
        });
      } else if (mounted && coc == null) {
        setState(() {
          _customerId = null;
          _customerName = null;
          _customerPts = 0;
          _stampCount = 0;
          _soDuVi = 0;
          _traThemVi = false;
          _usePts = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy khách hàng'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (_) {}
    if (mounted) setState(() => _searchingCustomer = false);
  }

  // Tạm tính
  final PrintClickGuard _interimGuard = PrintClickGuard();

  void _printInterimBill() async {
    // Chặn bấm liên tục: đang in hoặc vừa in xong chưa đủ vài giây thì bỏ qua.
    if (!_interimGuard.tryStart()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Đang in tạm tính, vui lòng chờ vài giây rồi mới bấm lại.',
          ),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    try {
      final info = await StoreAuthService.getStoreInfo();
      final storeId = info['store_id'];
      if (storeId == null) return;

      final settings = ref.read(printerSettingsProvider);
      // Luôn lấy món mới nhất từ máy chủ, không tin danh sách đang hiện trên màn hình.
      final sessionId = widget.items.isEmpty
          ? ''
          : widget.items.first.sessionId;
      final items = sessionId.isEmpty
          ? widget.items
          : await reconcileSessionItems(
              repo: ref.read(banRepositoryProvider),
              where: 'in tạm tính',
              sessionId: sessionId,
              shown: widget.items,
            );
      final itemsTotal = items.fold<double>(0, (s, i) => s + i.subtotal);
      final finalTotal =
          (itemsTotal -
                  _couponDiscount -
                  (_usePts * _redeemRate) +
                  _shippingFee)
              .clamp(0.0, double.infinity);
      AppLogger.action(
        'print_interim',
        'In tạm tính',
        table: widget.tableName,
        sessionId: sessionId.isEmpty ? null : sessionId,
        lines: items.length,
        total: finalTotal,
        extra: {
          'items_total': itemsTotal.round(),
          'item_names': items
              .map((i) => '${i.productName} x${i.quantity.toInt()}')
              .toList(),
        },
      );

      final session = ref.read(sessionProvider);
      final billData = BillData(
        shopName: info['store_name'] ?? 'Quán Nhỏ',
        shopAddress: info['address'],
        shopPhone: info['phone'],
        orderNumber: 'TẠM TÍNH',
        createdAt: DateTime.now(),
        tableName: widget.tableName,
        transferCode: VietQrService.transferCode(sessionId),
        items: [
          ...items.map(
            (i) => BillItem(
              name: i.productName,
              qty: i.quantity.toInt(),
              price: i.price,
              note: i.note,
              extras: billItemExtras(i.modifiersJson, lineQty: i.quantity),
            ),
          ),
          if (_shippingFee > 0)
            BillItem(name: 'Phí dịch vụ / Ship', qty: 1, price: _shippingFee),
        ],
        subtotal: itemsTotal + _shippingFee,
        discount: _couponDiscount + (_usePts * _redeemRate),
        total: finalTotal,
        daTruVi: _viTru(finalTotal),
        note: 'TẠM TÍNH - CHƯA THANH TOÁN',
        type: BillType.receipt,
        waiterName: _resolveWaiterName(items, session?.displayName),
      );

      await StationPrinterDispatcher.printBill(
        billData,
        settings,
        onlyReceipt: true,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã gửi lệnh in tạm tính (${finalTotal.toInt()}đ)'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('ban_screen', 'In tạm tính thất bại: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'In tạm tính thất bại. Hãy chụp lại báo chủ app.',
            ),
            backgroundColor: _kRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _interimGuard.finish();
    }
  }

  Widget _buildTotalDue(double finalTotal) {
    final viTru = _viTru(finalTotal);
    if (viTru <= 0) return _hopTongTien('TỔNG TIỀN CẦN THU', finalTotal);
    final cocTru = viTru < _cocTien ? viTru : _cocTien;
    Widget dong(String nhan, String so, {Color? mau}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(nhan, style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w700, color: mau ?? _kNavy)),
              ),
              Text(so, style: GoogleFonts.plusJakartaSans(fontSize: 14, fontWeight: FontWeight.w800, color: mau ?? _kNavy)),
            ],
          ),
        );
    const xanhVi = Color(0xFF0D9488);
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: xanhVi.withValues(alpha: 0.5), width: 1.5),
          ),
          child: Column(
            children: [
              dong('Tổng hoá đơn', fmtVnd(finalTotal)),
              if (cocTru > 0) dong('Đã cọc (ví ${_customerName ?? 'khách'})', '−${fmtVnd(cocTru)}', mau: xanhVi),
              if (viTru > cocTru) dong('Trả bằng ví khách', '−${fmtVnd(viTru - cocTru)}', mau: xanhVi),
            ],
          ),
        ),
        _hopTongTien('KHÁCH TRẢ THÊM', finalTotal - viTru),
      ],
    );
  }

  Widget _hopTongTien(String nhan, double finalTotal) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _kNavy,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: _kNavy.withOpacity(0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.08),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.payments_rounded,
              color: _kOrange,
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nhan,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Colors.white.withOpacity(0.65),
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  fmtVnd(finalTotal),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSurchargeField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Phí dịch vụ / Ship',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _kNavy.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: TextField(
            controller: _surchargeCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: _kNavy,
            ),
            decoration: InputDecoration(
              hintText: 'Nhập phí dịch vụ hoặc phí ship...',
              hintStyle: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                color: Colors.grey.shade400,
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              prefixIcon: Icon(
                Icons.delivery_dining_rounded,
                color: _kNavy.withOpacity(0.4),
                size: 20,
              ),
              suffixText: 'đ',
              suffixStyle: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: _kNavy.withOpacity(0.5),
              ),
              filled: true,
              fillColor: Colors.white,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: _kNavy.withOpacity(0.12)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kOrange, width: 1.5),
              ),
            ),
            onChanged: (val) {
              final fee = double.tryParse(val) ?? 0;
              setState(() {
                _shippingFee = fee;
              });
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLoyaltyField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.coc != null ? 'Khách hàng (khách đã đặt)' : 'Khách hàng (tích điểm)',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _kNavy.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: TextField(
                  controller: _phoneCtrl,
                  // bàn có cọc: khách là khách đã đặt, không đổi được (máy chủ cũng chặn)
                  enabled: !_khoaKhach,
                  keyboardType: TextInputType.phone,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _kNavy,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Nhập số điện thoại...',
                    hintStyle: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: Colors.grey.shade400,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                    prefixIcon: Icon(
                      Icons.phone_iphone_rounded,
                      color: _kNavy.withOpacity(0.4),
                      size: 20,
                    ),
                    filled: true,
                    fillColor: Colors.white,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: _kNavy.withOpacity(0.12)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: _kOrange, width: 1.5),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 44,
              width: 54,
              child: ElevatedButton(
                onPressed: _searchingCustomer || _khoaKhach ? null : _lookupCustomer,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kNavy,
                  foregroundColor: Colors.white,
                  elevation: 2,
                  shadowColor: _kNavy.withOpacity(0.3),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: EdgeInsets.zero,
                ),
                child: _searchingCustomer
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.search_rounded, size: 20),
              ),
            ),
          ],
        ),
        if (_customerId != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFE8F5E9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFA5D6A7), width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.account_circle_rounded,
                          color: Color(0xFF2E7D32),
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _customerName ?? '',
                          style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: const Color(0xFF2E7D32),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E7D32).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '$_customerPts điểm',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF2E7D32),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _usePts > 0
                            ? 'Đã áp dụng giảm: ${fmtVnd(_usePts * _redeemRate.toDouble())}'
                            : 'Chưa sử dụng điểm tích lũy',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Colors.black54,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        final maxUsable = (widget.total / _redeemRate).floor();
                        setState(() {
                          _usePts = _usePts > 0
                              ? 0
                              : _customerPts.clamp(0, maxUsable);
                        });
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: const BorderSide(color: Color(0xFF81C784)),
                        ),
                      ),
                      icon: Icon(
                        _usePts > 0
                            ? Icons.cancel_rounded
                            : Icons.check_circle_rounded,
                        size: 13,
                        color: const Color(0xFF2E7D32),
                      ),
                      label: Text(
                        _usePts > 0 ? 'Hủy' : 'Dùng điểm',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF2E7D32),
                        ),
                      ),
                    ),
                  ],
                ),
                // Ví tiền thật còn sau phần cọc: cho trả nốt bằng ví (bán ở quầy đã có, đợt 4 thêm cho bàn).
                if (_soDuVi > _cocTien)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _traThemVi,
                    activeThumbColor: Colors.white,
                    activeTrackColor: _kNavy,
                    onChanged: _isSubmitting ? null : (v) => setState(() => _traThemVi = v),
                    title: Text(
                      'Trả bằng ví khách (số dư ${fmtVnd(_soDuVi - _cocTien)})',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF2E7D32),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildVoucherField() {
    final hasCoupon = _appliedCoupon != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Khuyến mãi / Voucher',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _kNavy.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: hasCoupon ? const Color(0xFFFFF3E0) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: hasCoupon
                  ? const Color(0xFFFFB74D)
                  : _kNavy.withOpacity(0.12),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.local_offer_rounded,
                color: hasCoupon
                    ? const Color(0xFFE65100)
                    : _kNavy.withOpacity(0.4),
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hasCoupon
                      ? 'Mã: ${_appliedCoupon!.code} (Giảm ${fmtVnd(_couponDiscount)})'
                      : 'Chưa áp dụng voucher',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: hasCoupon
                        ? const Color(0xFFE65100)
                        : _kNavy.withOpacity(0.6),
                  ),
                ),
              ),
              if (hasCoupon)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _appliedCoupon = null;
                      _recalculateCoupon();
                    });
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Gỡ mã',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                )
              else
                ElevatedButton(
                  onPressed: () => _selectVoucher(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFFF3E0),
                    foregroundColor: const Color(0xFFE65100),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text(
                    'Chọn mã',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPayMethodPicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Hình thức thanh toán',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _kNavy.withOpacity(0.7),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _PayMethodTile(
              icon: Icons.payments_rounded,
              label: 'Tiền mặt',
              value: 'cash',
              selected: _payMethod,
              color: const Color(0xFF4CAF50),
              onTap: () => setState(() => _payMethod = 'cash'),
            ),
            const SizedBox(width: 10),
            _PayMethodTile(
              icon: Icons.qr_code_rounded,
              label: 'Chuyển khoản',
              value: 'transfer',
              selected: _payMethod,
              color: const Color(0xFF2196F3),
              onTap: () => setState(() => _payMethod = 'transfer'),
            ),
            const SizedBox(width: 10),
            _PayMethodTile(
              icon: Icons.credit_card_rounded,
              label: 'Thẻ',
              value: 'card',
              selected: _payMethod,
              color: const Color(0xFF9C27B0),
              onTap: () => setState(() => _payMethod = 'card'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPaymentDetailsPanel(double finalTotal) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_payMethod == 'cash') ...[
          const SizedBox(height: 16),
          CashReceivedPanel(controller: _cashReceivedCtrl, total: finalTotal),
        ],
        if (_payMethod == 'transfer') ...[
          const SizedBox(height: 16),
          (() {
            final template = ref.read(billTemplateProvider).asData?.value;
            if (template == null) {
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Đang tải thiết lập mẫu in hóa đơn...',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.blue.shade800,
                  ),
                ),
              );
            }
            final qrBlock = template.blocks.firstWhereOrNull(
              (b) =>
                  b.type.name == 'qrCode' ||
                  b.type.toString().contains('qrCode'),
            );
            if (qrBlock == null) {
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Chưa thiết lập thông tin ngân hàng ở mục In hóa đơn. Vui lòng thiết lập để hiện mã QR chuyển khoản.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.blue.shade800,
                  ),
                ),
              );
            }
            final bin = qrBlock.cfg<String>('bankBin', '970422');
            final accNo = qrBlock.cfg<String>('accountNo', '');
            final accName = qrBlock.cfg<String>('accountName', '');

            if (accNo.isEmpty) {
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Chưa nhập số tài khoản ngân hàng ở mục In hóa đơn. Vui lòng thiết lập để hiện mã QR chuyển khoản.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: Colors.blue.shade800,
                  ),
                ),
              );
            }

            final transferCode = VietQrService.transferCode(
              widget.items.isEmpty ? '' : widget.items.first.sessionId,
            );
            final qrUrl = VietQrService.generateUrl(
              bankBin: bin,
              accountNo: accNo,
              accountName: accName,
              amount: finalTotal,
              addInfo: VietQrService.transferContent(
                transferCode,
                widget.tableName,
              ),
            );

            final bank = VietQrService.findByBin(bin);
            final bankName = bank?.shortName ?? 'Ngân hàng';

            return Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF4F6F9),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kNavy.withOpacity(0.08)),
              ),
              child: Column(
                children: [
                  Text(
                    'QUÉT MÃ QR ĐỂ CHUYỂN KHOẢN',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w900,
                      color: _kNavy,
                      fontSize: 12,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.06),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.all(10),
                      child: Image.network(
                        qrUrl,
                        width: 160,
                        height: 160,
                        fit: BoxFit.contain,
                        errorBuilder: (ctx, err, st) => const Icon(
                          Icons.qr_code_2_rounded,
                          size: 80,
                          color: Colors.grey,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '$bankName • STK: $accNo',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w900,
                      color: _kNavy,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    accName.toUpperCase(),
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      color: Colors.black54,
                      fontSize: 11,
                    ),
                  ),
                  if (transferCode.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Nội dung CK: $transferCode',
                      style: GoogleFonts.plusJakartaSans(
                        fontWeight: FontWeight.w900,
                        color: _kNavy,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Nghe loa / xem app ngân hàng báo tiền về đúng số tiền rồi bấm "Đã nhận tiền".',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        color: Colors.black54,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            );
          })(),
        ],
      ],
    );
  }

  Widget _buildActionButtons(Color zoneColor) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _isSubmitting ? null : () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              side: BorderSide(color: _kNavy.withOpacity(0.2), width: 1.5),
            ),
            child: Text(
              'Hủy bỏ',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.bold,
                color: _kNavy.withOpacity(0.8),
                fontSize: 14,
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: ElevatedButton.icon(
            onPressed: _isSubmitting
                ? null
                : () {
                    setState(() => _isSubmitting = true);
                    Navigator.pop(context, {
                      'pay': _payMethod,
                      'customerId': _customerId,
                      'ptsUsed': _usePts,
                      'discount': (_usePts * _redeemRate) + _couponDiscount,
                      'couponCode': _appliedCoupon?.code,
                      'surcharge': _shippingFee,
                      'traVi': _traThemVi ? 1000000000 : 0, // máy chủ tự giới hạn theo tổng và số dư ví
                      'cashReceived': _payMethod == 'cash'
                          ? (double.tryParse(_cashReceivedCtrl.text.trim()) ?? 0.0)
                          : 0.0,
                    });
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: _kNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              elevation: 4,
              shadowColor: _kNavy.withOpacity(0.3),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: _isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: _kOrange,
                  ),
            label: Text(
              _payMethod == 'transfer' ? 'Đã nhận tiền' : 'Xác nhận',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final zoneColor = Color(widget.zone.colorValue);
    final finalTotal =
        (widget.total -
                _couponDiscount -
                (_usePts * _redeemRate) +
                _shippingFee)
            .clamp(0.0, double.infinity);
    final isWide = MediaQuery.of(context).size.width > 750;

    return PopScope(
      canPop: !_isSubmitting,
      child: Dialog(
        backgroundColor: _kCream,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Container(
          constraints: BoxConstraints(maxWidth: isWide ? 850 : 500),
          padding: const EdgeInsets.all(20),
          // Chỉ phần giữa cuộn, hai nút Hủy bỏ / Xác nhận luôn ở đáy: trước cả bảng cuộn, ô "Tiền thối
          // lại" hiện ra là đẩy hai nút khỏi màn hình (máy hẹp phải cuộn mới bấm được Xác nhận).
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      Row(
                        children: [
                          Icon(
                            Icons.receipt_long_rounded,
                            color: zoneColor,
                            size: 22,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Thu tiền',
                                  maxLines: 1,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: _kNavy,
                                  ),
                                ),
                                Text(
                                  widget.tableName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: _kNavy.withValues(alpha: 0.6),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: _isSubmitting ? null : _printInterimBill,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _kOrange,
                              side: const BorderSide(color: _kOrange, width: 1.5),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(Icons.print_rounded, size: 14),
                            label: Text(
                              'In tạm tính',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: _isSubmitting
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: Colors.grey,
                              size: 20,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      ),
                      const Divider(height: 20),

                      if (isWide) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildTotalDue(finalTotal),
                                  const SizedBox(height: 16),
                                  _buildSurchargeField(),
                                  const SizedBox(height: 16),
                                  _buildLoyaltyField(),
                                  const SizedBox(height: 16),
                                  _buildVoucherField(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildPayMethodPicker(),
                                  _buildPaymentDetailsPanel(finalTotal - _viTru(finalTotal)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        // Màn hẹp: hình thức + tiền khách đưa/tiền thối ngay dưới tổng tiền, khỏi cuộn
                        // mới thấy nút mệnh giá (Chủ Quán báo 01/12); phụ phí, điểm, mã giảm xuống dưới.
                        _buildTotalDue(finalTotal),
                        const SizedBox(height: 16),
                        _buildPayMethodPicker(),
                        _buildPaymentDetailsPanel(finalTotal - _viTru(finalTotal)),
                        const SizedBox(height: 16),
                        _buildSurchargeField(),
                        const SizedBox(height: 16),
                        _buildLoyaltyField(),
                        const SizedBox(height: 16),
                        _buildVoucherField(),
                      ],

                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _buildActionButtons(zoneColor),
            ],
          ),
        ),
      ),
    );
  }

  void _selectVoucher() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return FutureBuilder<List<CouponModel>>(
          future: ref.read(posRepositoryProvider).getCoupons(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(40.0),
                  child: CircularProgressIndicator(color: _kOrange),
                ),
              );
            }
            final list = snapshot.data ?? [];
            final activeList = list.where((c) {
              final isExpired =
                  c.endDate != null && c.endDate!.isBefore(DateTime.now());
              return c.isActive && !isExpired;
            }).toList();

            if (activeList.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(40.0),
                  child: Text('Không có voucher khả dụng lúc này'),
                ),
              );
            }

            return Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chọn Voucher giảm giá',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      color: _kNavy,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: ListView.builder(
                      itemCount: activeList.length,
                      itemBuilder: (ctx, idx) {
                        final c = activeList[idx];
                        final isApplicable = widget.total >= c.minOrderAmount;

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 4,
                          ),
                          leading: const Icon(
                            Icons.local_offer_rounded,
                            color: _kOrange,
                          ),
                          title: Text(
                            c.code,
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w700,
                              color: _kNavy,
                            ),
                          ),
                          subtitle: Text(
                            c.discountType == 'percent'
                                ? 'Giảm ${c.value.toInt()}% (Đơn tối thiểu ${fmtVnd(c.minOrderAmount)})'
                                : 'Giảm ${fmtVnd(c.value)} (Đơn tối thiểu ${fmtVnd(c.minOrderAmount)})',
                            style: GoogleFonts.plusJakartaSans(
                              color: isApplicable
                                  ? Colors.black54
                                  : Colors.redAccent,
                              fontSize: 12,
                            ),
                          ),
                          trailing: ElevatedButton(
                            onPressed: isApplicable
                                ? () {
                                    setState(() {
                                      _appliedCoupon = c;
                                      _recalculateCoupon();
                                    });
                                    Navigator.pop(ctx);
                                  }
                                : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _kOrange,
                              foregroundColor: Colors.white,
                              elevation: 0,
                            ),
                            child: const Text('Áp dụng'),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _PayMethodTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String selected;
  final Color color;
  final VoidCallback onTap;

  const _PayMethodTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isSel = selected == value;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: isSel ? color : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSel ? color : _kNavy.withValues(alpha: 0.12),
              width: isSel ? 2 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(icon, color: isSel ? Colors.white : color, size: 24),
              const SizedBox(height: 4),
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isSel ? Colors.white : _kNavy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ADD ITEMS SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _AddItemsSheet extends ConsumerStatefulWidget {
  final String sessionId;
  const _AddItemsSheet({required this.sessionId});

  @override
  ConsumerState<_AddItemsSheet> createState() => _AddItemsSheetState();
}

class _AddItemsSheetState extends ConsumerState<_AddItemsSheet> {
  final Map<String, int> _selected = {};
  final Map<String, String> _notes = {};
  final Map<String, Set<String>> _selectedModifiers = {};
  final Map<String, List<Map<String, dynamic>>> _modifierCache = {};
  // Topping quantities: productId → { toppingId → qty }
  final Map<String, Map<String, int>> _selectedToppings = {};
  // Topping info cache: toppingId → {name, sell_price, unit}
  final Map<String, Map<String, dynamic>> _toppingInfoCache = {};
  String _search = '';
  String _selectedCategory = 'Tất cả';
  bool _isConfirming = false;
  BanRepository get _banRepo => ref.read(banRepositoryProvider);

  late final TextEditingController _searchCtrl;
  final Set<String> _expandedProductIds = {};

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(text: _search);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  final GlobalKey _bottomBarKey = GlobalKey();
  int _bottomBarPopTrigger = 0;

  Offset _getBottomBarOffset() {
    try {
      final RenderBox? box =
          _bottomBarKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null) {
        final position = box.localToGlobal(Offset.zero);
        return Offset(
          position.dx + box.size.width / 2,
          position.dy + box.size.height / 2,
        );
      }
    } catch (_) {}
    return Offset(
      MediaQuery.of(context).size.width / 2,
      MediaQuery.of(context).size.height - 40,
    );
  }

  Future<void> _confirm(List<ProductModel> products) async {
    if (_selected.isEmpty) {
      Navigator.pop(context);
      return;
    }
    if (_isConfirming) return;
    setState(() {
      _isConfirming = true;
    });
    try {
      final List<Map<String, dynamic>> itemsList = [];
      for (final entry in _selected.entries) {
        final product = products.firstWhere((p) => p.id == entry.key);
        final qty = entry.value.toDouble();
        final note = _notes[product.id];
        // Modifiers (on/off)
        final selectedModIds = _selectedModifiers[product.id] ?? {};
        final modifiers = _modifierCache[product.id] ?? [];
        final selectedMods = modifiers
            .where((m) => selectedModIds.contains(m['id']))
            .toList();
        final modPrice = selectedMods.fold<double>(
          0,
          (s, m) => s + ((m['price_adjust'] as num?)?.toDouble() ?? 0),
        );
        // Toppings — đọc từ _toppingInfoCache (populated by picker)
        final toppingQtys = _selectedToppings[product.id] ?? {};
        final toppingEntries = toppingQtys.entries
            .where((e) => e.value > 0)
            .toList();
        // Option C: counter = tổng phần topping, không phải per-bowl
        double toppingTotalPrice = 0;
        final List<Map<String, dynamic>> toppingItems = [];
        for (final tEntry in toppingEntries) {
          final tc = _toppingInfoCache[tEntry.key];
          if (tc != null) {
            final price = (tc['sell_price'] as num?)?.toDouble() ?? 0;
            toppingTotalPrice += price * tEntry.value; // total across all bowls
            toppingItems.add({
              'type': 'topping',
              'id': tEntry.key,
              'name': tc['name'] as String? ?? '',
              'price': price,
              'qty': tEntry.value, // total qty
              'unit': tc['unit'] as String? ?? 'phần',
            });
          }
        }
        // Spread topping cost evenly per bowl: finalPrice = bowlPrice + toppingTotal/bowlQty
        final finalPrice =
            product.sellPrice +
            modPrice +
            (qty > 0 ? toppingTotalPrice / qty : 0);
        // Merge modifiers + toppings vào 1 JSON
        final allExtras = [...selectedMods, ...toppingItems];
        final modifiersJson = allExtras.isEmpty ? null : jsonEncode(allExtras);

        itemsList.add({
          'productId': product.id,
          'productName': product.name,
          'price': finalPrice,
          'quantity': qty,
          'note': note?.trim().isEmpty == true ? null : note?.trim(),
          'modifiersJson': modifiersJson,
        });
      }

      // Bò Đen 12/11: không bắt nhân viên chờ mạng (trước: đọc món + ghi + sửa người thêm =
      // 3 chuyến ra Singapore). Lưu nền 1 yêu cầu; màn bàn hiện ngay "Đang lưu".
      _banRepo.addSessionItemsInBackground(
        sessionId: widget.sessionId,
        items: itemsList,
        addedBy: ref.read(sessionProvider)?.displayName,
        storeId: ref.read(sessionProvider)?.storeId,
      );
      AppLogger.action(
        'add_items',
        'Thêm món',
        sessionId: widget.sessionId,
        lines: itemsList.length,
        total: itemsList.fold<double>(
          0,
          (sum, e) =>
              sum + (e['price'] as double) * (e['quantity'] as num).toDouble(),
        ),
        extra: {
          'item_names': itemsList
              .map((e) => '${e['productName']} x${e['quantity']}')
              .toList(),
        },
      );

      HapticFeedback.lightImpact();
      if (mounted) Navigator.pop(context);
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Thêm món thất bại: $e', e, st);
      if (mounted) {
        setState(() => _isConfirming = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Thêm món thất bại. Hãy chụp lại báo chủ app.',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  // Mở sheet chọn topping phẳng (flat list, không dùng nhóm)
  void _openToppingPicker(
    dynamic product,
    List<Map<String, dynamic>> toppings,
  ) {
    // Populate cache để _confirm() có thể build modifiersJson
    for (final t in toppings) {
      _toppingInfoCache[t['id'] as String] = t;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ToppingPickerSheet(
        product: product,
        toppings: toppings,
        selectedQtys: Map<String, int>.from(
          _selectedToppings[product.id] ?? {},
        ),
        onChanged: (updated) =>
            setState(() => _selectedToppings[product.id] = updated),
      ),
    );
  }

  // Hiển thị Bottom Sheet xem nhanh các món đã chọn trong giỏ nháp
  void _showDraftCartPreview(List<ProductModel> products) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) {
        return DraggableScrollableSheet(
          initialChildSize: 0.5,
          maxChildSize: 0.85,
          minChildSize: 0.3,
          builder: (_, scrollCtrl) {
            return Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.shopping_cart_rounded,
                          color: _kNavy,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Chi tiết món đã chọn',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_selected.values.fold(0, (s, v) => s + v)} món',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _kNavy.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1, thickness: 0.5),
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final selectedEntries = _selected.entries
                            .where((e) => e.value > 0)
                            .toList();
                        if (selectedEntries.isEmpty) {
                          return Center(
                            child: Text(
                              'Chưa có món nào được chọn',
                              style: GoogleFonts.plusJakartaSans(
                                color: Colors.grey,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          );
                        }
                        return ListView.separated(
                          controller: scrollCtrl,
                          padding: const EdgeInsets.all(16),
                          itemCount: selectedEntries.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 24, thickness: 0.5),
                          itemBuilder: (ctx, index) {
                            final entry = selectedEntries[index];
                            final prod = products.firstWhere(
                              (p) => p.id == entry.key,
                            );
                            final qty = entry.value;
                            final note = _notes[prod.id] ?? '';

                            // Modifiers list
                            final selectedModIds =
                                _selectedModifiers[prod.id] ?? {};
                            final modifiers = _modifierCache[prod.id] ?? [];
                            final selectedMods = modifiers
                                .where((m) => selectedModIds.contains(m['id']))
                                .toList();

                            // Toppings list
                            final toppingQtys =
                                _selectedToppings[prod.id] ?? {};
                            final toppingEntries = toppingQtys.entries
                                .where((e) => e.value > 0)
                                .toList();

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _kNavy.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '${qty}x',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: _kNavy,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        prod.name,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: _kNavy,
                                        ),
                                      ),
                                      if (selectedMods.isNotEmpty ||
                                          toppingEntries.isNotEmpty ||
                                          note.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: [
                                            ...selectedMods.map(
                                              (m) => Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: _kOrange.withValues(
                                                    alpha: 0.08,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  m['name'] as String,
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 10.5,
                                                    color: _kOrange,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            ...toppingEntries.map((te) {
                                              final tc =
                                                  _toppingInfoCache[te.key];
                                              final tName =
                                                  tc?['name'] as String? ??
                                                  'Topping';
                                              return Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.green
                                                      .withValues(alpha: 0.08),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  '+${te.value} $tName',
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 10.5,
                                                    color:
                                                        Colors.green.shade800,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              );
                                            }),
                                            if (note.isNotEmpty)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.grey.withValues(
                                                    alpha: 0.1,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  '📝 $note',
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 10.5,
                                                    color: Colors.grey.shade700,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: _kRed.withValues(alpha: 0.7),
                                    size: 20,
                                  ),
                                  onPressed: () {
                                    HapticFeedback.selectionClick();
                                    Navigator.pop(context);
                                    setState(() {
                                      _selected.remove(prod.id);
                                      _selectedModifiers.remove(prod.id);
                                      _selectedToppings.remove(prod.id);
                                      _notes.remove(prod.id);
                                      _expandedProductIds.remove(prod.id);
                                    });
                                    _showDraftCartPreview(products);
                                  },
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _addItemWithCheck(ProductModel p, Offset? flyStartOffset) async {
    // Món bán theo công thức chỉ "tạm hết" khi tắt bán: tồn của chính món không đổi khi bán (&& gắn trước ||).
    final byRecipe = (ref.read(recipeProductIdsProvider).value ?? const {}).contains(p.id);
    final isOutOfStock = !p.isAvailable || (p.minStock > 0 && p.stockQty <= 0) && !byRecipe;
    final currentQty = _selected[p.id] ?? 0;
    if (isOutOfStock && currentQty == 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.orange,
                size: 24,
              ),
              const SizedBox(width: 8),
              Text(
                'Món tạm hết',
                style: GoogleFonts.plusJakartaSans(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  color: _kNavy,
                ),
              ),
            ],
          ),
          content: Text(
            'Món "${p.name}" hiện đang tạm hết. Bạn có chắc chắn muốn thêm vào bàn?',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              color: _kNavy.withValues(alpha: 0.8),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(
                'Hủy',
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                'Vẫn thêm',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _selected[p.id] = currentQty + 1;
    });

    if (flyStartOffset != null) {
      CartAnimationHelper.runFlyAnimation(
        context: context,
        startOffset: flyStartOffset,
        endOffset: _getBottomBarOffset(),
        color: _kNavy,
        onComplete: () {
          if (mounted) {
            setState(() {
              _bottomBarPopTrigger++;
            });
            HapticFeedback.lightImpact();
          }
        },
      );
    } else {
      HapticFeedback.lightImpact();
    }
  }

  Widget build(BuildContext context) {
    final productsAsync = ref.watch(posProductsProvider);
    final recipeIds = ref.watch(recipeProductIdsProvider).value ?? const <String>{};
    final storeId = ref.read(sessionProvider)?.storeId ?? '';

    return PopScope(
      canPop: !_isConfirming,
      child: DraggableScrollableSheet(
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        minChildSize: 0.5,
        builder: (_, scrollCtrl) => Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC), // Ultra-clean premium slate background
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: _kNavy.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              // ── HỘP TÌM KIẾM CAO CẤP ──────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: _kNavy.withValues(alpha: 0.04),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _search = v),
                    style: GoogleFonts.plusJakartaSans(
                      color: _kNavy,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Tìm sản phẩm, thức uống...',
                      hintStyle: GoogleFonts.plusJakartaSans(
                        color: _kNavy.withValues(alpha: 0.35),
                        fontWeight: FontWeight.w500,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: _kNavy.withValues(alpha: 0.5),
                        size: 22,
                      ),
                      suffixIcon: _search.isNotEmpty
                          ? GestureDetector(
                              onTap: () {
                                _searchCtrl.clear();
                                setState(() => _search = '');
                              },
                              child: Icon(
                                Icons.cancel_rounded,
                                color: _kNavy.withValues(alpha: 0.45),
                                size: 20,
                              ),
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: _kNavy.withValues(alpha: 0.05),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: _kNavy.withValues(alpha: 0.05),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(color: _kNavy, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // ── THANH DANH MỤC DI ĐỘNG CAO CẤP ────────────────────────────────
              productsAsync.when(
                data: (products) {
                  final cats = <String>{
                    ...products.map((p) => p.category ?? 'Khác'),
                  }.toList()..sort();
                  if (cats.length <= 1) return const SizedBox.shrink();
                  final allCats = ['Tất cả', ...cats];
                  return SizedBox(
                    height: 42,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: allCats.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final cat = allCats[i];
                        final isActive = cat == _selectedCategory;
                        return GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedCategory = cat);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeInOut,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isActive ? _kNavy : Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isActive
                                    ? _kNavy
                                    : _kNavy.withValues(alpha: 0.08),
                                width: 1,
                              ),
                              boxShadow: isActive
                                  ? [
                                      BoxShadow(
                                        color: _kNavy.withValues(alpha: 0.18),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4),
                                      ),
                                    ]
                                  : [],
                            ),
                            child: Center(
                              child: Text(
                                cat,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isActive
                                      ? Colors.white
                                      : _kNavy.withValues(alpha: 0.6),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
                loading: () => const SizedBox.shrink(),
                error: (_, __) => const SizedBox.shrink(),
              ),
              const SizedBox(height: 12),
              // ── DANH SÁCH MÓN ĂN DẠNG THẺ (CARD LAYOUT) ───────────────────────
              Expanded(
                child: productsAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, st) {
                    AppLogger.error(
                      'ban_screen',
                      'Tải thực đơn thất bại: $e',
                      e,
                      st,
                    );
                    return const Center(
                      child: Text(
                        'Tải thực đơn thất bại. Hãy chụp lại báo chủ app.',
                      ),
                    );
                  },
                  data: (products) {
                    final prodList = (products as List).cast<ProductModel>();
                    final filtered =
                        _search.isEmpty && _selectedCategory == 'Tất cả'
                        ? prodList
                        : prodList.where((p) {
                            final matchCat = _search.isNotEmpty
                                ? true
                                : (_selectedCategory == 'Tất cả' ||
                                      (p.category ?? 'Khác') ==
                                          _selectedCategory);
                            final matchSearch = _search.isEmpty
                                ? true
                                : (p.name.containsSearch(_search) ||
                                      (p.sku?.containsSearch(_search) ??
                                          false));
                            return matchCat && matchSearch;
                          }).toList();

                    if (filtered.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('🔍', style: TextStyle(fontSize: 40)),
                            const SizedBox(height: 10),
                            Text(
                              'Không tìm thấy sản phẩm phù hợp',
                              style: GoogleFonts.plusJakartaSans(
                                color: _kNavy.withValues(alpha: 0.4),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      );
                    }

                    return ListView.builder(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) {
                        final p = filtered[i];
                        final qty = _selected[p.id] ?? 0;
                        final isOutOfStock =
                            !p.isAvailable ||
                            (p.minStock > 0 &&
                                p.stockQty <= 0 &&
                                !recipeIds.contains(p.id));
                        // Cảnh báo 86'd mềm theo tồn nguyên liệu công thức (không khoá bán hàng).
                        final recipeLowServings = !isOutOfStock
                            ? ref.watch(recipeLowStockMapProvider)[p.id]
                            : null;

                        final modifiersAsync = ref.watch(
                          productModifiersProvider(p.id),
                        );
                        final modifiers = modifiersAsync.value ?? [];
                        if (modifiers.isNotEmpty)
                          _modifierCache[p.id] = modifiers;

                        final selectedModIds = _selectedModifiers[p.id] ?? {};
                        final modPrice = modifiers
                            .where(
                              (m) => selectedModIds.contains(m['id'] as String),
                            )
                            .fold<double>(
                              0,
                              (s, m) =>
                                  s +
                                  ((m['price_adjust'] as num?)?.toDouble() ??
                                      0),
                            );
                        final finalPrice = (p.sellPrice ?? 0) + modPrice;

                        final modGroups =
                            <String, List<Map<String, dynamic>>>{};
                        for (final m in modifiers) {
                          if (m['group_name'] == kQuickNoteGroup) continue;
                          modGroups
                              .putIfAbsent(
                                m['group_name'] as String? ?? 'Mặc định',
                                () => [],
                              )
                              .add(m);
                        }

                        // Màn hẹp: cột nút bên phải giữ cố định 96px (vừa bộ − số +), "Tùy chọn"
                        // nằm cạnh giá -> thêm món không làm dòng giãn, dòng dưới không dời chỗ.
                        final narrow = MediaQuery.sizeOf(context).width < 520;
                        final hasImage =
                            p.imageUrl != null && p.imageUrl!.isNotEmpty;
                        final controls = <Widget>[
                            if (qty > 0) ...[
                              if (!narrow)
                              GestureDetector(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    if (_expandedProductIds.contains(p.id)) {
                                      _expandedProductIds.remove(p.id);
                                    } else {
                                      _expandedProductIds.add(p.id);
                                    }
                                  });
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(right: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _expandedProductIds.contains(p.id)
                                        ? _kNavy.withValues(alpha: 0.12)
                                        : _kNavy.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _expandedProductIds.contains(p.id)
                                            ? Icons.expand_less_rounded
                                            : Icons.tune_rounded,
                                        size: 14,
                                        color: _kNavy,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        _expandedProductIds.contains(p.id)
                                            ? 'Thu gọn'
                                            : 'Tùy chọn',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: _kNavy,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Container(
                                decoration: BoxDecoration(
                                  color: _kNavy.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        setState(() {
                                          if (qty <= 1) {
                                            _selected.remove(p.id);
                                            _selectedModifiers.remove(p.id);
                                            _expandedProductIds.remove(p.id);
                                          } else {
                                            _selected[p.id] = qty - 1;
                                          }
                                        });
                                      },
                                      child: Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.remove_rounded,
                                          size: 14,
                                          color: _kNavy,
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 32,
                                      child: Text(
                                        '$qty',
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontWeight: FontWeight.w800,
                                          color: _kNavy,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                    GestureDetector(
                                      onTapUp: (details) {
                                        _addItemWithCheck(
                                          p,
                                          details.globalPosition,
                                        );
                                      },
                                      child: Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: _kNavy,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.add_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ] else ...[
                              GestureDetector(
                                // onTapUp: lướt cuộn danh sách qua nút + không được tính là thêm món.
                                onTapUp: (details) {
                                  _addItemWithCheck(p, details.globalPosition);
                                },
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: isOutOfStock
                                        ? Colors.orange.shade700
                                        : _kNavy,
                                    borderRadius: BorderRadius.circular(12),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            (isOutOfStock
                                                    ? Colors.orange
                                                    : _kNavy)
                                                .withValues(alpha: 0.18),
                                        blurRadius: 8,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.add_rounded,
                                    size: 20,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ];
                        final Widget controlsW = Row(
                          mainAxisSize: MainAxisSize.min,
                          children: controls,
                        );

                        return Opacity(
                          opacity: isOutOfStock ? 0.75 : 1.0,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 220),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: qty > 0
                                  ? _kNavy.withValues(alpha: 0.03)
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: qty > 0
                                    ? _kNavy.withValues(alpha: 0.3)
                                    : Colors.black.withValues(alpha: 0.04),
                                width: 1.8, // viền dày làm thẻ cao thêm: giữ cố định để dòng dưới không dời
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: qty > 0
                                      ? _kNavy.withValues(alpha: 0.06)
                                      : Colors.black.withValues(alpha: 0.02),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    children: [
                                      Row(
                                        children: [
                                          // ── Ảnh món: chỉ chừa chỗ khi món có ảnh (trước đây ô trống
                                          // dao nĩa 58px đẩy tên món sang một bên) ──
                                          if (p.imageUrl != null &&
                                              p.imageUrl!.isNotEmpty) ...[
                                          Container(
                                            width: 58,
                                            height: 58,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.04),
                                                  blurRadius: 6,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              child: Image.network(
                                                      p.imageUrl!,
                                                      width: 58,
                                                      height: 58,
                                                      fit: BoxFit.cover,
                                                      errorBuilder:
                                                          (
                                                            _,
                                                            __,
                                                            ___,
                                                          ) => Container(
                                                            color: _kNavy
                                                                .withValues(
                                                                  alpha: 0.05,
                                                                ),
                                                            child: Icon(
                                                              Icons
                                                                  .restaurant_rounded,
                                                              color: _kNavy
                                                                  .withValues(
                                                                    alpha: 0.35,
                                                                  ),
                                                              size: 26,
                                                            ),
                                                          ),
                                                    ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          ],
                                          // ── Chi tiết sản phẩm ──
                                          Expanded(
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: () {
                                                if (qty > 0) {
                                                  HapticFeedback.selectionClick();
                                                  setState(() {
                                                    if (_expandedProductIds
                                                        .contains(p.id)) {
                                                      _expandedProductIds
                                                          .remove(p.id);
                                                    } else {
                                                      _expandedProductIds.add(
                                                        p.id,
                                                      );
                                                    }
                                                  });
                                                } else {
                                                  _addItemWithCheck(p, null);
                                                }
                                              },
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          p.name,
                                                          style:
                                                              GoogleFonts.plusJakartaSans(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: _kNavy,
                                                                fontSize: 14.5,
                                                              ),
                                                        ),
                                                      ),
                                                      if (isOutOfStock)
                                                        Container(
                                                          margin:
                                                              const EdgeInsets.only(
                                                                left: 6,
                                                              ),
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 8,
                                                                vertical: 3,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: const Color(
                                                              0xFFFFEBEE,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  8,
                                                                ),
                                                          ),
                                                          child: Text(
                                                            'TẠM HẾT',
                                                            style:
                                                                GoogleFonts.plusJakartaSans(
                                                                  fontSize: 9,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                  color: _kRed,
                                                                  letterSpacing:
                                                                      0.5,
                                                                ),
                                                          ),
                                                        )
                                                      else if (recipeLowServings != null)
                                                        Container(
                                                          margin:
                                                              const EdgeInsets.only(
                                                                left: 6,
                                                              ),
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 7,
                                                                vertical: 3,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: const Color(
                                                              0xFFFEF3C7,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  8,
                                                                ),
                                                          ),
                                                          child: Text(
                                                            recipeLowServings < 1
                                                                ? 'THIẾU NL'
                                                                : 'CÒN ~${recipeLowServings.floor()}',
                                                            style:
                                                                GoogleFonts.plusJakartaSans(
                                                                  fontSize: 9,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                  color: const Color(
                                                                    0xFFB45309,
                                                                  ),
                                                                  letterSpacing:
                                                                      0.4,
                                                                ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 3),
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                        // Màn hẹp đã chọn món: chỉ giá cuối (dòng có nút Tùy chọn, cột chữ hẹp).
                                                        modPrice > 0 && !(narrow && qty > 0)
                                                            ? '${fmtVnd(p.sellPrice ?? 0)} +${fmtVnd(modPrice)} = ${fmtVnd(finalPrice)}'
                                                            : modPrice > 0
                                                            ? fmtVnd(finalPrice)
                                                            : fmtVnd(
                                                                p.sellPrice ??
                                                                    0,
                                                              ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: GoogleFonts.plusJakartaSans(
                                                          fontSize: 13,
                                                          color: modPrice > 0
                                                              ? _kOrange
                                                              : _kNavy
                                                                    .withValues(
                                                                      alpha:
                                                                          0.55,
                                                                    ),
                                                          fontWeight:
                                                              modPrice > 0
                                                              ? FontWeight.w700
                                                              : FontWeight.w600,
                                                        ),
                                                      ),
                                                      ),
                                                      // Thấp hơn dòng giá: hiện ra không làm dòng cao thêm.
                                                      if (narrow && qty > 0) ...[
                                                        const SizedBox(width: 6),
                                                        Container(
                                                          padding: const EdgeInsets.symmetric(horizontal: 6),
                                                          decoration: BoxDecoration(
                                                            color: _kNavy.withValues(alpha: 0.08),
                                                            borderRadius: BorderRadius.circular(6),
                                                          ),
                                                          child: Row(
                                                            mainAxisSize: MainAxisSize.min,
                                                            children: [
                                                              Icon(
                                                                _expandedProductIds.contains(p.id)
                                                                    ? Icons.expand_less_rounded
                                                                    : Icons.tune_rounded,
                                                                size: 12,
                                                                color: _kNavy,
                                                              ),
                                                              // Món có ảnh: cột chữ chỉ ~118px, chữ "Tùy chọn" làm cụt giá.
                                                              if (!hasImage) ...[
                                                              const SizedBox(width: 3),
                                                              Text(
                                                                _expandedProductIds.contains(p.id)
                                                                    ? 'Thu gọn'
                                                                    : 'Tùy chọn',
                                                                style: GoogleFonts.plusJakartaSans(
                                                                  fontSize: 11,
                                                                  fontWeight: FontWeight.w700,
                                                                  color: _kNavy,
                                                                ),
                                                              ),
                                                              ],
                                                            ],
                                                          ),
                                                        ),
                                                      ],
                                                      if (p.sku != null &&
                                                          p
                                                              .sku!
                                                              .isNotEmpty &&
                                                          !(narrow && qty > 0)) ...[
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 1.5,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: _kNavy
                                                                .withValues(
                                                                  alpha: 0.05,
                                                                ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  6,
                                                                ),
                                                          ),
                                                          child: Text(
                                                            p.sku!,
                                                            style:
                                                                GoogleFonts.plusJakartaSans(
                                                                  fontSize: 10,
                                                                  color: _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.5,
                                                                      ),
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          if (narrow)
                                            SizedBox(
                                              width: 96,
                                              child: Align(
                                                alignment: Alignment.centerRight,
                                                child: controlsW,
                                              ),
                                            )
                                          else
                                            controlsW,
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                // ── PHÂN HỆ TOPPING CAO CẤP CHẠY INLINE ──────────
                                if (qty > 0 &&
                                    _expandedProductIds.contains(p.id))
                                  Builder(
                                    builder: (_) {
                                      final toppingsAsync = ref.watch(
                                        productToppingLinksProvider(p.id),
                                      );
                                      final toppings =
                                          toppingsAsync.value ?? [];
                                      if (toppings.isEmpty)
                                        return const SizedBox.shrink();
                                      return Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          0,
                                          14,
                                          12,
                                        ),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF8FAFC),
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            border: Border.all(
                                              color: _kNavy.withValues(
                                                alpha: 0.05,
                                              ),
                                            ),
                                          ),
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(
                                                    '🥗 Topping tùy chọn',
                                                    style: GoogleFonts.plusJakartaSans(
                                                      fontSize: 11.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: _kNavy.withValues(
                                                        alpha: 0.45,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
                                              ...toppings.map((t) {
                                                final toppingId =
                                                    t['id'] as String;
                                                final toppingName =
                                                    t['name'] as String? ?? '';
                                                final toppingPrice =
                                                    (t['sell_price'] as num? ??
                                                            0)
                                                        .toDouble();
                                                final toppingUnit =
                                                    t['unit'] as String? ??
                                                    'phần';
                                                final tQty =
                                                    _selectedToppings[p
                                                        .id]?[toppingId] ??
                                                    0;
                                                final isActive = tQty > 0;
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: 8,
                                                      ),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Column(
                                                          crossAxisAlignment:
                                                              CrossAxisAlignment
                                                                  .start,
                                                          children: [
                                                            Text(
                                                              toppingName,
                                                              style: GoogleFonts.plusJakartaSans(
                                                                fontSize: 13,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                                color: isActive
                                                                    ? _kOrange
                                                                    : _kNavy,
                                                              ),
                                                            ),
                                                            Text(
                                                              '+${fmtVnd(toppingPrice)}/$toppingUnit',
                                                              style: GoogleFonts.plusJakartaSans(
                                                                fontSize: 11,
                                                                color: _kOrange
                                                                    .withValues(
                                                                      alpha:
                                                                          0.85,
                                                                    ),
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                      if (isActive) ...[
                                                        GestureDetector(
                                                          onTap: () {
                                                            HapticFeedback.selectionClick();
                                                            setState(() {
                                                              final qtys =
                                                                  Map<
                                                                    String,
                                                                    int
                                                                  >.from(
                                                                    _selectedToppings[p
                                                                            .id] ??
                                                                        {},
                                                                  );
                                                              if (tQty <= 1)
                                                                qtys.remove(
                                                                  toppingId,
                                                                );
                                                              else
                                                                qtys[toppingId] =
                                                                    tQty - 1;
                                                              _selectedToppings[p
                                                                      .id] =
                                                                  qtys;
                                                              _toppingInfoCache[toppingId] =
                                                                  t;
                                                            });
                                                          },
                                                          child: Container(
                                                            width: 28,
                                                            height: 28,
                                                            decoration: BoxDecoration(
                                                              color: _kNavy
                                                                  .withValues(
                                                                    alpha: 0.08,
                                                                  ),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    8,
                                                                  ),
                                                            ),
                                                            child: const Icon(
                                                              Icons
                                                                  .remove_rounded,
                                                              size: 14,
                                                              color: _kNavy,
                                                            ),
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        Text(
                                                          '$tQty',
                                                          style:
                                                              GoogleFonts.plusJakartaSans(
                                                                fontSize: 14,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                                color: _kOrange,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                      ],
                                                      GestureDetector(
                                                        onTap: () {
                                                          HapticFeedback.selectionClick();
                                                          setState(() {
                                                            final qtys =
                                                                Map<
                                                                  String,
                                                                  int
                                                                >.from(
                                                                  _selectedToppings[p
                                                                          .id] ??
                                                                      {},
                                                                );
                                                            qtys[toppingId] =
                                                                tQty + 1;
                                                            _selectedToppings[p
                                                                    .id] =
                                                                qtys;
                                                            _toppingInfoCache[toppingId] =
                                                                t;
                                                          });
                                                        },
                                                        child: Container(
                                                          width: 28,
                                                          height: 28,
                                                          decoration: BoxDecoration(
                                                            color: isActive
                                                                ? _kOrange
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.1,
                                                                      ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  8,
                                                                ),
                                                          ),
                                                          child: Icon(
                                                            Icons.add_rounded,
                                                            size: 14,
                                                            color: isActive
                                                                ? Colors.white
                                                                : _kNavy,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                              }).toList(),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),

                                // ── HƯƠNG VỊ / MODIFIER CHIPS CAO CẤP ───────────
                                if (qty > 0 &&
                                    _expandedProductIds.contains(p.id) &&
                                    modGroups.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      0,
                                      14,
                                      12,
                                    ),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: const Color(
                                          0xFFFAF9F6,
                                        ), // Warm light background for flavors
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: _kNavy.withValues(alpha: 0.05),
                                        ),
                                      ),
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '✨ Tùy chọn hương vị',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: _kNavy.withValues(
                                                alpha: 0.45,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          ...modGroups.entries.map((entry) {
                                            final groupName = entry.key;
                                            final groupMods = entry.value;
                                            return Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                if (modGroups.length > 1)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          bottom: 4,
                                                          top: 4,
                                                        ),
                                                    child: Text(
                                                      groupName,
                                                      style: GoogleFonts.plusJakartaSans(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: _kNavy
                                                            .withValues(
                                                              alpha: 0.4,
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 6,
                                                  children: groupMods.map((
                                                    mod,
                                                  ) {
                                                    final modId =
                                                        mod['id'] as String;
                                                    final isSelected =
                                                        selectedModIds.contains(
                                                          modId,
                                                        );
                                                    return GestureDetector(
                                                      onTap: () {
                                                        HapticFeedback.selectionClick();
                                                        setState(() {
                                                          final mods =
                                                              _selectedModifiers
                                                                  .putIfAbsent(
                                                                    p.id,
                                                                    () => {},
                                                                  );
                                                          if (isSelected) {
                                                            mods.remove(modId);
                                                          } else {
                                                            mods.add(modId);
                                                          }
                                                        });
                                                      },
                                                      child: AnimatedContainer(
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 180,
                                                            ),
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 11,
                                                              vertical: 6,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: isSelected
                                                              ? _kOrange
                                                              : Colors.white,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                16,
                                                              ),
                                                          border: Border.all(
                                                            color: isSelected
                                                                ? _kOrange
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.15,
                                                                      ),
                                                            width: 1,
                                                          ),
                                                          boxShadow: isSelected
                                                              ? [
                                                                  BoxShadow(
                                                                    color: _kOrange
                                                                        .withValues(
                                                                          alpha:
                                                                              0.2,
                                                                        ),
                                                                    blurRadius:
                                                                        6,
                                                                    offset:
                                                                        const Offset(
                                                                          0,
                                                                          2,
                                                                        ),
                                                                  ),
                                                                ]
                                                              : [],
                                                        ),
                                                        child: Text(
                                                          (mod['price_adjust']
                                                                          as num? ??
                                                                      0) >
                                                                  0
                                                              ? '${mod['name']} +${fmtVnd((mod['price_adjust'] as num).toDouble())}'
                                                              : mod['name']
                                                                    as String,
                                                          style: GoogleFonts.plusJakartaSans(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: isSelected
                                                                ? Colors.white
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.75,
                                                                      ),
                                                          ),
                                                        ),
                                                      ),
                                                    );
                                                  }).toList(),
                                                ),
                                              ],
                                            );
                                          }).toList(),
                                        ],
                                      ),
                                    ),
                                  ),

                                // ── GHI CHÚ NHANH (QUICK NOTE PRESETS) ───────────
                                if (qty > 0 &&
                                    _expandedProductIds.contains(p.id))
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      0,
                                      14,
                                      12,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SizedBox(
                                          height: 32,
                                          child: ListView(
                                            scrollDirection: Axis.horizontal,
                                            children: [
                                              ...notePresetsFor(
                                                p,
                                                modifiers,
                                              ).map((preset) {
                                                final note = _notes[p.id] ?? '';
                                                final isOn = note.contains(
                                                  preset,
                                                );
                                                return Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        right: 6,
                                                      ),
                                                  child: GestureDetector(
                                                    onTap: () {
                                                      HapticFeedback.selectionClick();
                                                      setState(() {
                                                        var current =
                                                            _notes[p.id] ?? '';
                                                        if (isOn) {
                                                          current = current
                                                              .replaceAll(
                                                                ', $preset',
                                                                '',
                                                              )
                                                              .replaceAll(
                                                                preset,
                                                                '',
                                                              )
                                                              .trim()
                                                              .replaceAll(
                                                                RegExp(
                                                                  r'^,\s*|,\s*$',
                                                                ),
                                                                '',
                                                              );
                                                        } else {
                                                          current =
                                                              current.isEmpty
                                                              ? preset
                                                              : '$current, $preset';
                                                        }
                                                        _notes[p.id] = current;
                                                      });
                                                    },
                                                    child: AnimatedContainer(
                                                      duration: const Duration(
                                                        milliseconds: 140,
                                                      ),
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 12,
                                                            vertical: 5,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: isOn
                                                            ? _kOrange
                                                            : Colors.white,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              16,
                                                            ),
                                                        border: Border.all(
                                                          color: isOn
                                                              ? _kOrange
                                                              : _kNavy
                                                                    .withValues(
                                                                      alpha:
                                                                          0.15,
                                                                    ),
                                                        ),
                                                      ),
                                                      child: Center(
                                                        child: Text(
                                                          preset,
                                                          style: GoogleFonts.plusJakartaSans(
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            color: isOn
                                                                ? Colors.white
                                                                : _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.65,
                                                                      ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                );
                                              }),
                                              // ✏️ Ghi chú tự do
                                              GestureDetector(
                                                onTap: () async {
                                                  final ctrl =
                                                      TextEditingController(
                                                        text: _notes[p.id],
                                                      );
                                                  await showDialog(
                                                    context: context,
                                                    builder: (_) => AlertDialog(
                                                      title: Text(
                                                        'Ghi chú cho ${p.name}',
                                                        style:
                                                            GoogleFonts.plusJakartaSans(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                              fontSize: 16,
                                                            ),
                                                      ),
                                                      content: TextField(
                                                        controller: ctrl,
                                                        autofocus: true,
                                                        style:
                                                            GoogleFonts.plusJakartaSans(
                                                              fontSize: 13,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                        decoration: InputDecoration(
                                                          hintText:
                                                              'vd: ít rau, không cay...',
                                                          hintStyle:
                                                              GoogleFonts.plusJakartaSans(
                                                                color: _kNavy
                                                                    .withValues(
                                                                      alpha:
                                                                          0.35,
                                                                    ),
                                                              ),
                                                          border: OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  12,
                                                                ),
                                                          ),
                                                          focusedBorder:
                                                              OutlineInputBorder(
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      12,
                                                                    ),
                                                                borderSide:
                                                                    const BorderSide(
                                                                      color:
                                                                          _kNavy,
                                                                      width:
                                                                          1.5,
                                                                    ),
                                                              ),
                                                        ),
                                                      ),
                                                      actions: [
                                                        TextButton(
                                                          onPressed: () =>
                                                              Navigator.pop(
                                                                context,
                                                              ),
                                                          child: Text(
                                                            'Huỷ',
                                                            style:
                                                                GoogleFonts.plusJakartaSans(
                                                                  color: _kNavy
                                                                      .withValues(
                                                                        alpha:
                                                                            0.5,
                                                                      ),
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w700,
                                                                ),
                                                          ),
                                                        ),
                                                        TextButton(
                                                          onPressed: () {
                                                            setState(
                                                              () =>
                                                                  _notes[p
                                                                      .id] = ctrl
                                                                      .text
                                                                      .trim(),
                                                            );
                                                            Navigator.pop(
                                                              context,
                                                            );
                                                          },
                                                          child: Text(
                                                            'Lưu',
                                                            style:
                                                                GoogleFonts.plusJakartaSans(
                                                                  color: _kNavy,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  );
                                                },
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 12,
                                                        vertical: 5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.white,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          16,
                                                        ),
                                                    border: Border.all(
                                                      color: _kNavy.withValues(
                                                        alpha: 0.15,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.edit_rounded,
                                                        size: 12,
                                                        color: _kNavy
                                                            .withValues(
                                                              alpha: 0.5,
                                                            ),
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        'Ghi chú',
                                                        style:
                                                            GoogleFonts.plusJakartaSans(
                                                              fontSize: 11,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color: _kNavy
                                                                  .withValues(
                                                                    alpha: 0.6,
                                                                  ),
                                                            ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if ((_notes[p.id] ?? '').isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 6,
                                            ),
                                            child: Text(
                                              '📝 ${_notes[p.id]}',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontSize: 11.5,
                                                color: _kOrange,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              // ── THANH TỔNG HỢP & NÚT THÊM MÓN CAO CẤP Ở DƯỚI CÙNG ────────────────
              productsAsync.when(
                data: (products) {
                  final count = _selected.values.fold(0, (s, v) => s + v);
                  double total = 0;
                  for (final entry in _selected.entries) {
                    final prod = products.firstWhere(
                      (p) => p.id == entry.key,
                      orElse: () => products.first,
                    );
                    final selectedMods = _selectedModifiers[entry.key] ?? {};
                    final mods = _modifierCache[entry.key] ?? [];
                    final modPrice = mods
                        .where((m) => selectedMods.contains(m['id']))
                        .fold<double>(
                          0,
                          (s, m) =>
                              s +
                              ((m['price_adjust'] as num?)?.toDouble() ?? 0),
                        );

                    double toppingTotalPrice = 0;
                    final toppingQtys = _selectedToppings[entry.key] ?? {};
                    for (final tEntry in toppingQtys.entries) {
                      final tc = _toppingInfoCache[tEntry.key];
                      if (tc != null) {
                        toppingTotalPrice +=
                            ((tc['sell_price'] as num?)?.toDouble() ?? 0) *
                            tEntry.value;
                      }
                    }
                    total +=
                        (prod.sellPrice + modPrice) * entry.value +
                        toppingTotalPrice;
                  }

                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      boxShadow: [
                        BoxShadow(
                          color: _kNavy.withValues(alpha: 0.08),
                          blurRadius: 16,
                          offset: const Offset(0, -4),
                        ),
                      ],
                    ),
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (count > 0) ...[
                              Row(
                                children: [
                                  Icon(
                                    Icons.receipt_long_rounded,
                                    size: 18,
                                    color: _kNavy.withValues(alpha: 0.6),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _kNavy,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '$count món',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () =>
                                        _showDraftCartPreview(products),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _kOrange.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: _kOrange.withValues(
                                            alpha: 0.25,
                                          ),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.shopping_cart_rounded,
                                            size: 12,
                                            color: _kOrange,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Xem chi tiết',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w800,
                                              color: _kOrange,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Màn hẹp (Sunmi 360dp) từng cắt mất chữ "đ": nhãn ngắn + tự thu nhỏ khi số lớn.
                                  Expanded(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Tổng: ',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: _kNavy.withValues(
                                                alpha: 0.5,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            fmtVnd(total),
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                              color: _kNavy,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                            ],
                            SizedBox(
                                  key: _bottomBarKey,
                                  width: double.infinity,
                                  height: 52,
                                  child: ElevatedButton(
                                    onPressed: _isConfirming
                                        ? null
                                        : () => _confirm(products),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: count > 0
                                          ? _kNavy
                                          : const Color(0xFFE2E8F0),
                                      foregroundColor: count > 0
                                          ? Colors.white
                                          : _kNavy.withValues(alpha: 0.4),
                                      disabledBackgroundColor:
                                          (count > 0
                                                  ? _kNavy
                                                  : const Color(0xFFE2E8F0))
                                              .withValues(alpha: 0.6),
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      shadowColor: _kNavy.withValues(
                                        alpha: 0.25,
                                      ),
                                    ),
                                    child: _isConfirming
                                        ? const SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5,
                                              valueColor:
                                                  AlwaysStoppedAnimation<Color>(
                                                    Colors.white,
                                                  ),
                                            ),
                                          )
                                        : Text(
                                            count > 0
                                                ? 'Xác nhận • Thêm $count món'
                                                : 'Quay lại Bàn',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 15,
                                            ),
                                          ),
                                  ),
                                )
                                .animate(
                                  target: _bottomBarPopTrigger.toDouble(),
                                )
                                .scaleXY(
                                  begin: 1.0,
                                  end: 1.05,
                                  duration: 150.ms,
                                  curve: Curves.easeOut,
                                )
                                .then()
                                .scaleXY(
                                  begin: 1.05,
                                  end: 1.0,
                                  duration: 100.ms,
                                ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
                loading: () => const SizedBox(),
                error: (_, __) => const SizedBox(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TOPPING PICKER SHEET — Flat list (bảng đơn giản, không nhóm)
// ─────────────────────────────────────────────────────────────────────────────
class _ToppingPickerSheet extends StatefulWidget {
  final dynamic product;
  final List<Map<String, dynamic>> toppings;
  final Map<String, int> selectedQtys;
  final void Function(Map<String, int>) onChanged;

  const _ToppingPickerSheet({
    required this.product,
    required this.toppings,
    required this.selectedQtys,
    required this.onChanged,
  });

  @override
  State<_ToppingPickerSheet> createState() => _ToppingPickerSheetState();
}

class _ToppingPickerSheetState extends State<_ToppingPickerSheet> {
  late Map<String, int> _qtys;

  static const _kNavy = Color(0xFF1E1C5E);
  static const _kOrange = Color(0xFFE85D20);
  static const _kCream = Color(0xFFFAF7F2);
  static const _kBorder = Color(0xFFE0D8CC);
  static const _kMuted = Color(0xFF9E9085);

  @override
  void initState() {
    super.initState();
    _qtys = Map<String, int>.from(widget.selectedQtys);
  }

  double get _totalPrice {
    double total = 0;
    for (final t in widget.toppings) {
      final q = _qtys[t['id'] as String] ?? 0;
      total += (t['sell_price'] as num? ?? 0).toDouble() * q;
    }
    return total;
  }

  int get _totalQty => _qtys.values.fold(0, (s, q) => s + q);

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      maxChildSize: 0.85,
      minChildSize: 0.35,
      builder: (_, ctrl) => Container(
        decoration: const BoxDecoration(
          color: _kCream,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            // Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Icon(
                    Icons.add_circle_outline_rounded,
                    size: 20,
                    color: _kOrange,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Topping cho ${widget.product.name ?? ''}',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _kNavy,
                      ),
                    ),
                  ),
                  if (_totalQty > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _kOrange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '+${fmtVnd(_totalPrice)}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kOrange,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            // Topping list
            Expanded(
              child: widget.toppings.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_shopping_cart_outlined,
                            size: 40,
                            color: _kNavy.withValues(alpha: 0.15),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Chưa có topping nào\nVào Kho → sửa món để gắn topping',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              color: _kMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: ctrl,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      itemCount: widget.toppings.length,
                      itemBuilder: (_, i) {
                        final t = widget.toppings[i];
                        final tid = t['id'] as String;
                        final qty = _qtys[tid] ?? 0;
                        final price = (t['sell_price'] as num? ?? 0).toDouble();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: qty > 0
                                ? _kOrange.withValues(alpha: 0.06)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: qty > 0 ? _kOrange : _kBorder,
                              width: qty > 0 ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      t['name'] as String? ?? '',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: _kNavy,
                                      ),
                                    ),
                                    if (price > 0)
                                      Text(
                                        '+${fmtVnd(price)}/${t['unit'] ?? 'phần'}',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: _kOrange,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              // Increment/Decrement
                              Row(
                                children: [
                                  if (qty > 0) ...[
                                    GestureDetector(
                                      onTap: () => setState(() {
                                        _qtys[tid] = qty - 1;
                                        if (_qtys[tid] == 0) _qtys.remove(tid);
                                        widget.onChanged(
                                          Map<String, int>.from(_qtys),
                                        );
                                      }),
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: _kNavy.withValues(alpha: 0.08),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.remove_rounded,
                                          size: 16,
                                          color: _kNavy.withValues(alpha: 0.6),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '$qty',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  GestureDetector(
                                    onTap: () => setState(() {
                                      _qtys[tid] = qty + 1;
                                      widget.onChanged(
                                        Map<String, int>.from(_qtys),
                                      );
                                    }),
                                    child: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: qty > 0 ? _kOrange : _kNavy,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Icon(
                                        Icons.add_rounded,
                                        size: 16,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            // Footer confirm
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: _kNavy,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: Text(
                      _totalQty > 0
                          ? 'Xong · +${fmtVnd(_totalPrice)}'
                          : 'Không thêm topping',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// _ToppingGroupPickerSheet — DEPRECATED. Thay bằng _ToppingPickerSheet (flat list).

// ─────────────────────────────────────────────────────────────────────────────
// MODIFIER MANAGER SHEET — Quản lý tùy chọn cho từng sản phẩm
// ─────────────────────────────────────────────────────────────────────────────
class ModifierManagerSheet extends StatefulWidget {
  final ProductModel product;
  const ModifierManagerSheet({required this.product});
  @override
  State<ModifierManagerSheet> createState() => _ModifierManagerSheetState();
}

class _ModifierManagerSheetState extends State<ModifierManagerSheet> {
  // Tùy chọn
  final _nameCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  String _group = 'Mặc định';
  bool _saving = false;
  List<Map<String, dynamic>> _modifiers = [];
  String? _storeId;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await _loadModifiers();
  }

  Future<void> _loadModifiers() async {
    final resp = await Supabase.instance.client
        .from('product_modifiers')
        .select()
        .eq('product_id', widget.product.id)
        .order('group_name')
        .order('sort_order');
    if (mounted)
      setState(
        () => _modifiers = List<Map<String, dynamic>>.from(resp as List),
      );
  }

  Future<void> _addModifier() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final price =
        double.tryParse(
          _priceCtrl.text.replaceAll(',', '').replaceAll('.', ''),
        ) ??
        0;
    setState(() => _saving = true);
    await Supabase.instance.client.from('product_modifiers').insert({
      'id': const Uuid().v4(),
      'product_id': widget.product.id,
      'store_id': widget.product.storeId,
      'group_name': _group.trim().isEmpty ? 'Mặc định' : _group.trim(),
      'name': name,
      'price_adjust': price,
      'sort_order': 0,
      'is_active': true,
    });
    _nameCtrl.clear();
    _priceCtrl.clear();
    setState(() => _saving = false);
    await _loadModifiers();
    HapticFeedback.lightImpact();
  }

  Future<void> _deleteModifier(Map<String, dynamic> mod) async {
    await Supabase.instance.client
        .from('product_modifiers')
        .delete()
        .eq('id', mod['id'] as String);
    await _loadModifiers();
    HapticFeedback.mediumImpact();
  }

  Future<void> _toggleModifier(Map<String, dynamic> mod) async {
    await Supabase.instance.client
        .from('product_modifiers')
        .update({'is_active': !(mod['is_active'] as bool? ?? true)})
        .eq('id', mod['id'] as String);
    await _loadModifiers();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: _kCream,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cài đặt tùy chọn món',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _kNavy,
                    ),
                  ),
                  Text(
                    widget.product.name,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: _kOrange,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: _modifiers.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.tune_rounded,
                                    size: 44,
                                    color: _kNavy.withValues(alpha: 0.15),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    'Chưa có tùy chọn nhanh',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: _kNavy,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Thêm các ghi chú nhanh bên dưới để nhân viên click chọn nhanh khi order (Không cần gõ tay).',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: _kNavy.withValues(alpha: 0.55),
                                      height: 1.4,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: _kOrange.withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: _kOrange.withValues(alpha: 0.15),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '💡 Ví dụ cách thiết lập:',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: _kOrange,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          '• Nhóm: "Mức cay"  -> Tên: "Cấp độ 2"  -> Giá: 0\n'
                                          '• Nhóm: "Ghi chú" -> Tên: "Không hành" -> Giá: 0\n'
                                          '• Nhóm: "Thêm món" -> Tên: "Thêm Mực" -> Giá: 15000',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 11,
                                            color: _kNavy.withValues(
                                              alpha: 0.7,
                                            ),
                                            height: 1.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView(
                            controller: scrollCtrl,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            children: (() {
                              final groups =
                                  <String, List<Map<String, dynamic>>>{};
                              for (final m in _modifiers)
                                groups
                                    .putIfAbsent(
                                      m['group_name'] as String? ?? 'Mặc định',
                                      () => [],
                                    )
                                    .add(m);
                              return groups.entries
                                  .map(
                                    (e) => Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                            bottom: 6,
                                          ),
                                          child: Text(
                                            e.key,
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: _kNavy.withValues(
                                                alpha: 0.45,
                                              ),
                                            ),
                                          ),
                                        ),
                                        ...e.value.map((mod) {
                                          final isActive =
                                              mod['is_active'] as bool? ?? true;
                                          final priceAdj =
                                              (mod['price_adjust'] as num?)
                                                  ?.toDouble() ??
                                              0;
                                          return Container(
                                            margin: const EdgeInsets.only(
                                              bottom: 6,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 10,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isActive
                                                  ? Colors.white
                                                  : Colors.white.withValues(
                                                      alpha: 0.5,
                                                    ),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color: _kNavy.withValues(
                                                  alpha: isActive ? 0.1 : 0.05,
                                                ),
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                GestureDetector(
                                                  onTap: () =>
                                                      _toggleModifier(mod),
                                                  child: Container(
                                                    width: 22,
                                                    height: 22,
                                                    decoration: BoxDecoration(
                                                      color: isActive
                                                          ? _kNavy
                                                          : _kNavy.withValues(
                                                              alpha: 0.1,
                                                            ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            6,
                                                          ),
                                                    ),
                                                    child: isActive
                                                        ? const Icon(
                                                            Icons.check_rounded,
                                                            color: Colors.white,
                                                            size: 14,
                                                          )
                                                        : null,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        priceAdj > 0
                                                            ? '${mod['name']}  +${fmtVnd(priceAdj)}'
                                                            : mod['name'] as String,
                                                        style: GoogleFonts.plusJakartaSans(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: isActive
                                                              ? _kNavy
                                                              : _kNavy.withValues(
                                                                  alpha: 0.35,
                                                                ),
                                                          decoration: isActive
                                                              ? null
                                                              : TextDecoration
                                                                    .lineThrough,
                                                        ),
                                                      ),
                                                      if (((mod['recipe_multiplier']
                                                                      as num?)
                                                                  ?.toDouble() ??
                                                              1.0) !=
                                                              1.0 ||
                                                          mod['extra_ingredient_id'] !=
                                                              null)
                                                        Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                top: 2,
                                                              ),
                                                          child: Text(
                                                            [
                                                              if (((mod['recipe_multiplier']
                                                                          as num?)
                                                                      ?.toDouble() ??
                                                                  1.0) !=
                                                                  1.0)
                                                                'Định lượng ×${(mod['recipe_multiplier'] as num).toDouble()}',
                                                              if (mod['extra_ingredient_id'] !=
                                                                  null)
                                                                '+NL phụ (${mod['extra_ingredient_qty'] ?? ''} ${mod['extra_ingredient_unit'] ?? ''})',
                                                            ].join(' · '),
                                                            style: GoogleFonts.plusJakartaSans(
                                                              fontSize: 10.5,
                                                              fontWeight:
                                                                  FontWeight.w700,
                                                              color: const Color(
                                                                0xFF7C3AED,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                                GestureDetector(
                                                  onTap: () =>
                                                      _deleteModifier(mod),
                                                  child: Icon(
                                                    Icons
                                                        .delete_outline_rounded,
                                                    size: 18,
                                                    color: _kRed.withValues(
                                                      alpha: 0.5,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        }),
                                      ],
                                    ),
                                  )
                                  .toList();
                            })(),
                          ),
                  ),
                  // Form thêm modifier
                  Container(
                    padding: EdgeInsets.only(
                      left: 16,
                      right: 16,
                      top: 12,
                      bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        top: BorderSide(color: _kNavy.withValues(alpha: 0.08)),
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 80,
                          child: TextField(
                            onChanged: (v) => setState(() => _group = v),
                            style: GoogleFonts.plusJakartaSans(fontSize: 12),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Nhóm',
                              hintStyle: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: _kNavy.withValues(alpha: 0.35),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _kNavy.withValues(alpha: 0.2),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: _kNavy),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _nameCtrl,
                            style: GoogleFonts.plusJakartaSans(fontSize: 13),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Tên tùy chọn',
                              hintStyle: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: _kNavy.withValues(alpha: 0.35),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _kNavy.withValues(alpha: 0.2),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: _kNavy),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 70,
                          child: TextField(
                            controller: _priceCtrl,
                            keyboardType: TextInputType.number,
                            style: GoogleFonts.plusJakartaSans(fontSize: 12),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '+Giá',
                              hintStyle: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: _kNavy.withValues(alpha: 0.35),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                  color: _kNavy.withValues(alpha: 0.2),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: _kNavy),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: _saving ? null : _addModifier,
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: _kNavy,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: _saving
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(
                                    Icons.add_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  ),
                          ),
                        ),
                      ],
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

class _ZoneFormSheet extends StatefulWidget {
  final BanZoneModel? existing;
  /// Khác null khi thêm khu ở chế độ tính giờ: chọn sẵn biểu tượng ngành và chỉ cho chọn biểu tượng ngành
  /// (khu mang biểu tượng thường sẽ không hiện ở màn đó).
  final int? nganhMacDinh;
  const _ZoneFormSheet({this.existing, this.nganhMacDinh});

  @override
  State<_ZoneFormSheet> createState() => _ZoneFormSheetState();
}

class _ZoneFormSheetState extends State<_ZoneFormSheet> {
  late TextEditingController _nameCtrl;
  late Color _selectedColor;
  late int _selectedIconCode;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _selectedColor = widget.existing != null
        ? Color(widget.existing!.colorValue)
        : _kNavy;
    _selectedIconCode = widget.existing?.iconCode ?? widget.nganhMacDinh ?? 0xe318;
  }

  String _colorToHex(Color c) =>
      '#${c.value.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        decoration: BoxDecoration(
          color: _kCream,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isEdit ? 'Sửa khu vực' : 'Thêm khu vực',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _kNavy,
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _nameCtrl,
                style: GoogleFonts.plusJakartaSans(color: _kNavy),
                decoration: InputDecoration(
                  labelText: 'Tên khu vực',
                  labelStyle: GoogleFonts.plusJakartaSans(
                    color: _kNavy.withValues(alpha: 0.6),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.2),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.2),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _kNavy),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Icon picker
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Biểu tượng',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: _kNavy.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: (widget.nganhMacDinh == null
                            ? _kZoneIconCodes
                            : [for (final l in kLoaiHinh) l.maKhuVuc])
                        .map((iconCp) {
                      final isSel = _selectedIconCode == iconCp;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedIconCode = iconCp),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: isSel
                                ? _selectedColor.withValues(alpha: 0.15)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isSel
                                  ? _selectedColor
                                  : _kNavy.withValues(alpha: 0.1),
                              width: isSel ? 2 : 1,
                            ),
                          ),
                          child: Center(
                            child: _zoneIconWidget(
iconCp,
                              size: 22,
                              color: isSel ? _selectedColor : _kNavy,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // Color picker
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Màu sắc',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: _kNavy.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: _kZoneColors.map((color) {
                      final isSel = _selectedColor.value == color.value;
                      return Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _selectedColor = color),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            height: 36,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(8),
                              border: isSel
                                  ? Border.all(color: Colors.white, width: 3)
                                  : null,
                              boxShadow: isSel
                                  ? [
                                      BoxShadow(
                                        color: color.withValues(alpha: 0.5),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: isSel
                                ? const Icon(
                                    Icons.check_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  )
                                : null,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (isEdit)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            Navigator.pop(context, {'delete': true}),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: _kRed),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Xoá khu',
                          style: GoogleFonts.plusJakartaSans(
                            color: _kRed,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  if (isEdit) const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: () {
                        if (_nameCtrl.text.trim().isEmpty) return;
                        Navigator.pop(context, {
                          'name': _nameCtrl.text.trim(),
                          'color': _colorToHex(_selectedColor),
                          'iconCode': _selectedIconCode,
                        });
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _selectedColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: Text(
                        isEdit ? 'Lưu' : 'Thêm khu vực',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// B4: TABLE FORM SHEET — Thêm / Sửa bàn
// ─────────────────────────────────────────────────────────────────────────────
class _TableFormSheet extends StatefulWidget {
  final List<BanZoneModel> zones;
  final String? defaultZoneId;
  final BanTableModel? existing;

  const _TableFormSheet({
    required this.zones,
    this.defaultZoneId,
    this.existing,
  });

  @override
  State<_TableFormSheet> createState() => _TableFormSheetState();
}

class _TableFormSheetState extends State<_TableFormSheet> {
  late TextEditingController _nameCtrl;
  late String _selectedZoneId;
  late int _capacity;
  int _batchCount = 1; // Số lượng bàn thêm cùng lúc (chỉ dùng khi thêm mới)

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.label ?? '');
    _selectedZoneId =
        widget.existing?.zoneId ??
        widget.defaultZoneId ??
        (widget.zones.isNotEmpty ? widget.zones.first.id : '');
    _capacity = widget.existing?.seats ?? 4;
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
        decoration: BoxDecoration(
          color: _kCream,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              isEdit ? 'Sửa bàn' : 'Thêm bàn',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _kNavy,
              ),
            ),
            const SizedBox(height: 16),
            // Tên bàn
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _nameCtrl,
                style: GoogleFonts.plusJakartaSans(color: _kNavy),
                decoration: InputDecoration(
                  labelText: 'Tên bàn (vd: Bàn 1, Bàn VIP)',
                  labelStyle: GoogleFonts.plusJakartaSans(
                    color: _kNavy.withValues(alpha: 0.6),
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.2),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: _kNavy.withValues(alpha: 0.2),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _kNavy),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            // Chọn khu vực
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Khu vực',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: _kNavy.withValues(alpha: 0.6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.zones.map((zone) {
                      final isSel = _selectedZoneId == zone.id;
                      Color zoneColor;
                      try {
                        zoneColor = Color(zone.colorValue);
                      } catch (_) {
                        zoneColor = _kNavy;
                      }
                      return GestureDetector(
                        onTap: () => setState(() => _selectedZoneId = zone.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isSel
                                ? zoneColor
                                : zoneColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _zoneIconWidget(
zone.iconCode,
                                size: 14,
                                color: isSel ? Colors.white : zoneColor,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                zone.name,
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w600,
                                  color: isSel ? Colors.white : zoneColor,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // Số lượng bàn (chỉ hiện khi thêm mới)
            if (!isEdit)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Số lượng bàn',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _kNavy.withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _kOrange.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Tiết kiệm thời gian!',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: _kOrange,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _batchCount == 1
                          ? 'Tên bàn sẽ được dùng nguyên, vd: "Bàn 5"'
                                  : 'Sẽ tạo: ${List.generate(_batchCount, (i) => '"${_nameCtrl.text.trim().isEmpty ? "Bàn" : _nameCtrl.text.trim()} ${i + 1}"').join(", ")}',
                              style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: _kNavy.withValues(alpha: 0.4),
                        fontStyle: _batchCount > 1
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _CounterButton(
                          icon: Icons.remove_rounded,
                          onTap: () {
                            if (_batchCount > 1) setState(() => _batchCount--);
                          },
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              Text(
                                '$_batchCount',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy,
                                ),
                              ),
                              Text(
                                'bàn',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  color: _kNavy.withValues(alpha: 0.4),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _CounterButton(
                          icon: Icons.add_rounded,
                          onTap: () {
                            setState(() => _batchCount++);
                          },
                        ),
                      ],
                    ),
                    // Quick select chips
                    const SizedBox(height: 10),
                    Row(
                      children: [1, 2, 3, 5, 10, 15, 20, 30].map((n) {
                        final isSel = _batchCount == n;
                        return Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _batchCount = n),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              decoration: BoxDecoration(
                                color: isSel ? _kNavy : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: isSel
                                      ? _kNavy
                                      : _kNavy.withValues(alpha: 0.15),
                                ),
                              ),
                              child: Text(
                                '$n',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isSel ? Colors.white : _kNavy,
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            // Số chỗ ngồi
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Số chỗ ngồi',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      color: _kNavy.withValues(alpha: 0.6),
                    ),
                  ),
                  Row(
                    children: [
                      _CounterButton(
                        icon: Icons.remove_rounded,
                        onTap: () {
                          if (_capacity > 1) setState(() => _capacity--);
                        },
                      ),
                      SizedBox(
                        width: 50,
                        child: Text(
                          '$_capacity',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: _kNavy,
                          ),
                        ),
                      ),
                      _CounterButton(
                        icon: Icons.add_rounded,
                        onTap: () => setState(() => _capacity++),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (isEdit)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () =>
                            Navigator.pop(context, {'delete': true}),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: _kRed),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Xoá bàn',
                          style: GoogleFonts.plusJakartaSans(
                            color: _kRed,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  if (isEdit) const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: () {
                        if (_selectedZoneId.isEmpty) return;
                        // Cho phép tên trống, dùng "Bàn" làm mặc định
                        final name = _nameCtrl.text.trim().isEmpty
                            ? 'Bàn'
                            : _nameCtrl.text.trim();
                        Navigator.pop(context, {
                          'name': name,
                          'zoneId': _selectedZoneId,
                          'capacity': _capacity,
                          'shape': 'rect',
                          'batchCount': _batchCount,
                        });
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kNavy,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                      child: Text(
                        isEdit ? 'Lưu' : 'Thêm bàn',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// KITCHEN STATUS DOT — Chấm màu trạng thái bếp cho từng món
// ─────────────────────────────────────────────────────────────────────────────
class _KitchenStatusDot extends StatelessWidget {
  final String status;
  const _KitchenStatusDot({required this.status});

  @override
  Widget build(BuildContext context) {
    Color color;
    Color bg;
    String label;
    IconData icon;
    switch (status) {
      case 'da_gui':
        color = const Color(0xFF3B82F6);
        bg = const Color(0xFF3B82F6).withValues(alpha: 0.08);
        label = 'Đã gửi';
        icon = Icons.send_rounded;
        break;
      case 'dang_lam':
        color = const Color(0xFFF59E0B);
        bg = const Color(0xFFF59E0B).withValues(alpha: 0.08);
        label = 'Đang làm';
        icon = Icons.local_fire_department_rounded;
        break;
      case 'xong':
        color = const Color(0xFF22C55E);
        bg = const Color(0xFF22C55E).withValues(alpha: 0.08);
        label = 'Bếp xong';
        icon = Icons.check_circle_rounded;
        break;
      case 'huy':
        color = const Color(0xFFEF4444);
        bg = const Color(0xFFEF4444).withValues(alpha: 0.08);
        label = 'Đã huỷ';
        icon = Icons.cancel_rounded;
        break;
      case 'tien_gio':
        color = _kNavy;
        bg = _kNavy.withValues(alpha: 0.08);
        label = 'Tiền giờ';
        icon = Icons.timer_rounded;
        break;
      default:
        color = const Color(0xFF64748B);
        bg = const Color(0xFF64748B).withValues(alpha: 0.08);
        label = 'Chưa gửi';
        icon = Icons.schedule_rounded;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SEND KITCHEN BUTTON — Mờ + Tooltip khi module Bếp chưa active
// ─────────────────────────────────────────────────────────────────────────────
class _SendKitchenButton extends ConsumerStatefulWidget {
  final int unsentCount;
  final Future<void> Function() onPressed; // ‼️ async callback
  const _SendKitchenButton({
    required this.unsentCount,
    required this.onPressed,
  });

  @override
  ConsumerState<_SendKitchenButton> createState() => _SendKitchenButtonState();
}

class _SendKitchenButtonState extends ConsumerState<_SendKitchenButton> {
  bool _isSending = false;

  Future<void> _handlePress() async {
    if (_isSending) return;
    setState(() => _isSending = true);
    try {
      // Giới hạn thời gian: nếu callback treo thì nút tự mở lại, không kẹt "Đang gửi...".
      await widget.onPressed().timeout(const Duration(seconds: 50));
    } catch (e) {
      debugPrint('[SendKitchenButton] unhandled: $e');
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isKitchenActive = ref.watch(kitchenModuleActiveProvider);
    final hasUnsent = widget.unsentCount > 0;
    final isActive = hasUnsent && isKitchenActive && !_isSending;

    final buttonChild = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: !isKitchenActive
            ? _kNavy.withValues(alpha: 0.06)
            : _isSending
            ? _kOrange.withValues(alpha: 0.6)
            : hasUnsent
            ? _kOrange
            : _kNavy.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: !isKitchenActive
            ? Border.all(color: _kNavy.withValues(alpha: 0.15), width: 1)
            : null,
      ),
      child: Opacity(
        opacity: isKitchenActive ? 1.0 : 0.38,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isSending)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            else
              Icon(
                Icons.local_fire_department_rounded,
                color: hasUnsent && isKitchenActive
                    ? Colors.white
                    : _kNavy.withValues(alpha: 0.35),
                size: 20,
              ),
            const SizedBox(width: 6),
            Text(
              _isSending
                  ? 'Đang gửi...'
                  : hasUnsent
                  ? 'Gửi bếp (${widget.unsentCount})'
                  : 'Đã gửi hết',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: hasUnsent && isKitchenActive
                    ? Colors.white
                    : _kNavy.withValues(alpha: 0.35),
              ),
            ),
          ],
        ),
      ),
    );

    // Khi module Bếp chưa bật: nút KHÔNG gửi được. Phải báo rõ (trước đây chỉ mờ đi + tooltip
    // dễ bỏ sót nên nhân viên tưởng "không order được") và ghi log để chủ quán biết.
    if (!isKitchenActive) {
      return GestureDetector(
        onTap: () async {
          // Danh sách module trên máy có thể đã cũ: đọc lại máy chủ một lần trước khi chặn.
          try {
            final all = await ref.refresh(allModulesProvider.future);
            if (!mounted) return;
            if (all.any((m) => m.id == 'kitchen' && m.isActive)) {
              AppLogger.action(
                'send_kitchen_modules_reloaded',
                'Gửi bếp: danh sách module trên máy cũ, đã đọc lại thấy Bếp bật',
                level: 'WARNING',
              );
              if (hasUnsent && !_isSending) _handlePress();
              return;
            }
          } catch (_) {}
          if (!mounted) return;
          AppLogger.action(
            'send_kitchen_blocked',
            'Gửi bếp bị chặn: module Bếp đang tắt',
            result: 'module kitchen không bật',
            level: 'WARNING',
            critical: true,
          );
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'KHÔNG gửi bếp được: module Bếp đang tắt trên quán này. '
                'Báo chủ quán bật lại (Trang chủ → Sửa → + → Bếp).',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w700),
              ),
              backgroundColor: _kRed,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 8),
            ),
          );
        },
        child: buttonChild,
      );
    }

    return GestureDetector(
      onTap: isActive ? _handlePress : null,
      child: buttonChild,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHAPE TILE — selector bàn dài / vuông / tròn
// ─────────────────────────────────────────────────────────────────────────────
class _ShapeTile extends StatelessWidget {
  final String shape;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _ShapeTile({
    required this.shape,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected ? _kNavy : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? _kNavy : _kNavy.withValues(alpha: 0.15),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: const Size(36, 24),
                painter: _TableShapePainter(
                  shape: shape,
                  color: isSelected ? Colors.white : _kNavy,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? Colors.white : _kNavy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TableShapePainter extends CustomPainter {
  final String shape;
  final Color color;
  const _TableShapePainter({required this.shape, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color.withValues(alpha: 0.18)
      ..style = PaintingStyle.fill;
    final cx = size.width / 2;
    final cy = size.height / 2;
    if (shape == 'round') {
      final r = size.height / 2 - 1;
      canvas.drawCircle(Offset(cx, cy), r, fill);
      canvas.drawCircle(Offset(cx, cy), r, paint);
    } else if (shape == 'square') {
      final s = size.height - 2;
      final rect = Rect.fromCenter(center: Offset(cx, cy), width: s, height: s);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        fill,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        paint,
      );
    } else {
      // rect (dài)
      final rect = Rect.fromCenter(
        center: Offset(cx, cy),
        width: size.width - 2,
        height: size.height - 4,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        fill,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TableShapePainter old) =>
      old.shape != shape || old.color != color;
}

// ─────────────────────────────────────────────────────────────────────────────
// TABLE OPTIONS SHEET — Long press vào bàn
// ─────────────────────────────────────────────────────────────────────────────
class _TableOptionsSheet extends StatelessWidget {
  final BanTableModel table;
  final BanSessionModel? session;
  final VoidCallback onEdit;
  final VoidCallback? onTransfer;
  /// Khác null khi quán bật module Tính giờ: mở hộp đặt giá giờ cho bàn.
  final VoidCallback? onGiaGio;
  /// Giá một giờ bàn đang dùng (null khi bàn chưa có giá hoặc chưa đọc được món).
  final double? giaGio;

  const _TableOptionsSheet({
    required this.table,
    required this.session,
    required this.onEdit,
    this.onTransfer,
    this.onGiaGio,
    this.giaGio,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      decoration: BoxDecoration(
        color: _kCream,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _kNavy.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            table.label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
          const SizedBox(height: 16),
          // Quán tính giờ: việc chính khi giữ lâu là đặt giá, nên đứng trước và ghi luôn giá đang dùng.
          // "Tính tiền giờ" để dành cho nút thu tiền trong bàn, không dùng lại ở đây.
          if (session == null && onGiaGio != null)
            ListTile(
              leading: const Icon(Icons.timer_rounded, color: _kNavy),
              title: Text(
                'Đặt giá giờ',
                style: GoogleFonts.plusJakartaSans(color: _kNavy, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                !table.tinhGio
                    ? 'Chưa tính giờ'
                    : giaGio == null
                        ? 'Đang tính giờ'
                        : '${fmtVnd(giaGio!)} / giờ',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _kNavy.withValues(alpha: 0.6),
                ),
              ),
              trailing: Icon(Icons.chevron_right_rounded, color: _kNavy.withValues(alpha: 0.5)),
              onTap: onGiaGio,
            ),
          if (session == null)
            ListTile(
              leading: const Icon(Icons.edit_rounded, color: _kNavy),
              title: Text(
                // sân, phòng hát cũng dùng hộp này: không ghi chữ "bàn" khi quán bật tính giờ
                onGiaGio != null ? 'Sửa tên, số chỗ' : 'Sửa thông tin bàn',
                style: GoogleFonts.plusJakartaSans(color: _kNavy),
              ),
              onTap: onEdit,
            ),
          if (session != null)
            ListTile(
              leading: const Icon(Icons.swap_horiz_rounded, color: _kNavy),
              title: Text(
                'Chuyển bàn',
                style: GoogleFonts.plusJakartaSans(color: _kNavy),
              ),
              onTap: () {
                Navigator.pop(context);
                onTransfer?.call();
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

// ───────────────────────────────────────────────────────────────────────────────
// _TRANSFER TABLE SHEET — Chọn bàn đích để chuyển
// ───────────────────────────────────────────────────────────────────────────────
class _TransferTableSheet extends ConsumerStatefulWidget {
  final String currentTableId;
  final String currentTableLabel;
  final Map<String, BanSessionModel> activeSessions;
  final bool isMergeMode;
  final Future<void> Function(String newTableId) onConfirm;

  const _TransferTableSheet({
    required this.currentTableId,
    required this.currentTableLabel,
    required this.activeSessions,
    this.isMergeMode = false,
    required this.onConfirm,
  });

  @override
  ConsumerState<_TransferTableSheet> createState() =>
      _TransferTableSheetState();
}

class _TransferTableSheetState extends ConsumerState<_TransferTableSheet> {
  String? _selectedTableId;
  String? _selectedTableLabel;
  String _selectedZoneId = 'Tất cả';
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_loading,
      child: FutureBuilder<List<dynamic>>(
        future: Future.wait([
          ref.read(banRepositoryProvider).getAllTables(),
          ref.read(banRepositoryProvider).getZones(),
        ]),
        builder: (ctx, snap) {
          final allTables = (snap.data?[0] as List<BanTableModel>?) ?? [];
          final allZones = (snap.data?[1] as List<BanZoneModel>?) ?? [];

          // Lọc ra các bàn có thể chuyển theo phân khu đã chọn
          final tables =
              allTables
                  .where((t) => t.id != widget.currentTableId)
                  .where(
                    (t) =>
                        _selectedZoneId == 'Tất cả' ||
                        t.zoneId == _selectedZoneId,
                  )
                  .toList()
                ..sort((a, b) => compareNatural(a.label, b.label));

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom,
            ),
            child: Stack(
              children: [
                Container(
                  height: MediaQuery.of(context).size.height * 0.75,
                  decoration: const BoxDecoration(
                    color: _kCream,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: _kNavy.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Header
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            Icon(
                              widget.isMergeMode
                                  ? Icons.merge_type_rounded
                                  : Icons.swap_horiz_rounded,
                              color: widget.isMergeMode
                                  ? const Color(0xFF2563EB)
                                  : _kAmber,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.isMergeMode
                                        ? 'Gộp bàn'
                                        : 'Chuyển bàn',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      color: _kNavy,
                                    ),
                                  ),
                                  Text(
                                    'Từ: ${widget.currentTableLabel}',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13,
                                      color: _kNavy.withValues(alpha: 0.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.close_rounded,
                                color: _kNavy,
                              ),
                              onPressed: () => Navigator.pop(context),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 12, color: Color(0xFFE8E0D4)),

                      // Chọn Phân khu (Horizontal Zone Selector)
                      if (snap.connectionState != ConnectionState.waiting &&
                          allZones.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: SizedBox(
                            height: 38,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              itemCount: allZones.length + 1,
                              itemBuilder: (ctx, idx) {
                                final isAll = idx == 0;
                                final zoneId = isAll
                                    ? 'Tất cả'
                                    : allZones[idx - 1].id;
                                final zoneName = isAll
                                    ? 'Tất cả'
                                    : allZones[idx - 1].name;
                                final isSelected = _selectedZoneId == zoneId;

                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(
                                      zoneName,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 13,
                                        fontWeight: isSelected
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                        color: isSelected
                                            ? Colors.white
                                            : _kNavy,
                                      ),
                                    ),
                                    selected: isSelected,
                                    selectedColor: _kNavy,
                                    backgroundColor: Colors.white,
                                    checkmarkColor: Colors.white,
                                    onSelected: (val) {
                                      if (val) {
                                        setState(
                                          () => _selectedZoneId = zoneId,
                                        );
                                      }
                                    },
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(
                                        color: isSelected
                                            ? _kNavy
                                            : const Color(0xFFDDD5C8),
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),

                      if (snap.connectionState == ConnectionState.waiting)
                        const Expanded(
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (tables.isEmpty)
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.table_restaurant_rounded,
                                  size: 48,
                                  color: _kNavy,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'Không có bàn nào khác ở phân khu này',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 14,
                                    color: _kNavy.withValues(alpha: 0.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        // Grid chọn bàn cuộn được (Scrollable Grid)
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: tables.map((t) {
                                  final isOccupied = widget.activeSessions
                                      .containsKey(t.id);
                                  final isSelected = _selectedTableId == t.id;

                                  final themeColor = widget.isMergeMode
                                      ? const Color(0xFF2563EB)
                                      : _kAmber;

                                  return GestureDetector(
                                    onTap: () {
                                      if (!widget.isMergeMode && isOccupied) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              '⚠️ Bàn ${t.label} đang có khách, không thể chuyển sang.',
                                              style: GoogleFonts.plusJakartaSans(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            backgroundColor: _kAmber,
                                            behavior: SnackBarBehavior.floating,
                                            margin: const EdgeInsets.all(12),
                                            duration: const Duration(
                                              seconds: 2,
                                            ),
                                          ),
                                        );
                                        return;
                                      }
                                      setState(() {
                                        _selectedTableId = t.id;
                                        _selectedTableLabel = t.label;
                                      });
                                    },
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      width: 80,
                                      height: 56,
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? themeColor
                                            : (isOccupied
                                                  ? (widget.isMergeMode
                                                        ? const Color(
                                                            0xFFEFF6FF,
                                                          )
                                                        : const Color(
                                                            0xFFF0EAE1,
                                                          ))
                                                  : Colors.white),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: isSelected
                                              ? themeColor
                                              : (isOccupied
                                                    ? (widget.isMergeMode
                                                          ? const Color(
                                                              0xFF93C5FD,
                                                            )
                                                          : const Color(
                                                              0xFFDDD5C8,
                                                            ))
                                                    : const Color(0xFFDDD5C8)),
                                          width: isSelected ? 2 : 1,
                                        ),
                                        boxShadow: isSelected
                                            ? [
                                                BoxShadow(
                                                  color: themeColor.withValues(
                                                    alpha: 0.3,
                                                  ),
                                                  blurRadius: 8,
                                                  offset: const Offset(0, 3),
                                                ),
                                              ]
                                            : [],
                                      ),
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text(
                                                t.label,
                                                style: GoogleFonts.plusJakartaSans(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w800,
                                                  color: isSelected
                                                      ? Colors.white
                                                      : (isOccupied
                                                            ? (widget.isMergeMode
                                                                  ? const Color(
                                                                      0xFF1E40AF,
                                                                    )
                                                                  : _kNavy.withValues(
                                                                      alpha:
                                                                          0.4,
                                                                    ))
                                                            : _kNavy),
                                                ),
                                              ),
                                              if (isOccupied)
                                                Text(
                                                  widget.isMergeMode
                                                      ? '🔗 Gộp món'
                                                      : 'Có khách',
                                                  style: GoogleFonts.plusJakartaSans(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w700,
                                                    color: isSelected
                                                        ? Colors.white
                                                        : (widget.isMergeMode
                                                              ? const Color(
                                                                  0xFF2563EB,
                                                                )
                                                              : _kRed
                                                                    .withValues(
                                                                      alpha:
                                                                          0.7,
                                                                    )),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          if (isOccupied)
                                            Positioned(
                                              top: 4,
                                              right: 4,
                                              child: Icon(
                                                widget.isMergeMode
                                                    ? Icons.merge_type_rounded
                                                    : Icons.people_alt_rounded,
                                                size: 10,
                                                color: isSelected
                                                    ? Colors.white
                                                    : (widget.isMergeMode
                                                          ? const Color(
                                                              0xFF2563EB,
                                                            )
                                                          : _kNavy.withValues(
                                                              alpha: 0.35,
                                                            )),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ),
                        ),

                      // Xác nhận
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          20,
                          12,
                          20,
                          MediaQuery.of(context).padding.bottom + 20,
                        ),
                        child: SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton.icon(
                            onPressed: _selectedTableId != null && !_loading
                                ? _confirm
                                : null,
                            icon: _loading
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded),
                            label: Text(
                              _selectedTableId != null
                                  ? (widget.isMergeMode
                                        ? 'Gộp ${widget.currentTableLabel} vào $_selectedTableLabel'
                                        : 'Chuyển sang $_selectedTableLabel')
                                  : 'Chọn bàn đích',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _selectedTableId != null
                                  ? (widget.isMergeMode
                                        ? const Color(0xFF2563EB)
                                        : _kAmber)
                                  : const Color(0xFFCCC4B8),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const CircularProgressIndicator(
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Colors.white,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Đang chuyển bàn...',
                              style: GoogleFonts.plusJakartaSans(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirm() async {
    if (_selectedTableId == null) return;
    HapticFeedback.mediumImpact();
    setState(() => _loading = true);
    try {
      await widget.onConfirm(_selectedTableId!);
      if (mounted) Navigator.pop(context);
    } catch (e, st) {
      AppLogger.error('ban_screen', 'Chuyển bàn thất bại: $e', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chuyển bàn thất bại. Hãy chụp lại báo chủ app.'),
            backgroundColor: _kRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STAMP ROW — Hiển thị hàng tem tích lũy dạng ●●●○○○○○○○
// ─────────────────────────────────────────────────────────────────────────────
class _StampRow extends StatelessWidget {
  final int current;
  final int threshold;
  const _StampRow({required this.current, required this.threshold});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: List.generate(threshold, (i) {
        final filled = i < current;
        final nextFill = i == current; // tem sẽ được cộng đơn này
        return Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: filled
                ? const Color(0xFF2E7D32)
                : nextFill
                ? const Color(0xFF81C784)
                : const Color(0xFF4CAF50).withAlpha(30),
            shape: BoxShape.circle,
            border: Border.all(
              color: filled || nextFill
                  ? const Color(0xFF2E7D32)
                  : const Color(0xFF4CAF50).withAlpha(80),
              width: 1.5,
            ),
          ),
          child: filled
              ? const Icon(Icons.check_rounded, color: Colors.white, size: 14)
              : nextFill
              ? const Icon(Icons.add_rounded, color: Colors.white, size: 12)
              : null,
        );
      }),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// MANAGER PIN INPUT DIALOG — Duyệt nhanh huỷ món, huỷ bàn tại chỗ
// ─────────────────────────────────────────────────────────────────────────────
class ManagerPinInputDialog extends StatefulWidget {
  final String storeId;
  const ManagerPinInputDialog({required this.storeId});

  @override
  State<ManagerPinInputDialog> createState() => _ManagerPinInputDialogState();
}

class _ManagerPinInputDialogState extends State<ManagerPinInputDialog>
    with SingleTickerProviderStateMixin {
  String _pin = '';
  String? _error;
  bool _loading = false;

  late AnimationController _shakeCtrl;
  late Animation<double> _shakeAnim;

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _shakeAnim = Tween<double>(
      begin: 0,
      end: 1,
    ).animate(CurvedAnimation(parent: _shakeCtrl, curve: Curves.elasticIn));
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    super.dispose();
  }

  void _onDigit(String d) {
    if (_pin.length >= 6 || _loading) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin += d;
      _error = null;
    });
    if (_pin.length == 6) {
      Future.delayed(const Duration(milliseconds: 150), _verify);
    }
  }

  void _onDelete() {
    if (_pin.isEmpty || _loading) return;
    HapticFeedback.lightImpact();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _verify() async {
    setState(() => _loading = true);
    try {
      final manager = await UserAuthService.verifyManagerQuickPin(
        widget.storeId,
        _pin,
      );
      if (manager != null) {
        HapticFeedback.heavyImpact();
        if (mounted) Navigator.pop(context, manager);
      } else {
        HapticFeedback.vibrate();
        _shakeCtrl.forward(from: 0);
        setState(() {
          _pin = '';
          _error = 'Mã PIN Quản lý không đúng';
          _loading = false;
        });
      }
    } catch (e, st) {
      AppLogger.error(
        'ban_screen',
        'Xác thực mã PIN quản lý thất bại: $e',
        e,
        st,
      );
      setState(() {
        _error = 'Lỗi kết nối. Hãy chụp lại báo chủ app.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const _kNavy = Color(0xFF1C2151);
    const _kOrange = Color(0xFFFF6B35);
    const _kDot = Color(0xFFE0D8CC);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.shield_rounded, color: _kOrange, size: 22),
                const SizedBox(width: 8),
                Text(
                  'Quản lý phê duyệt',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: _kNavy,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Vui lòng gọi Quản lý nhập mã PIN 6 số duyệt thao tác nhạy cảm này.',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5,
                color: _kNavy.withValues(alpha: 0.55),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),

            // PIN Dots with shake animation
            AnimatedBuilder(
              animation: _shakeAnim,
              builder: (_, child) => Transform.translate(
                offset: Offset(
                  _shakeAnim.value *
                      12 *
                      (1 - 2 * (_shakeAnim.value.floor() % 2)),
                  0,
                ),
                child: child,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(6, (i) {
                  final filled = i < _pin.length;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    width: filled ? 16 : 12,
                    height: filled ? 16 : 12,
                    decoration: BoxDecoration(
                      color: filled ? _kOrange : _kDot,
                      shape: BoxShape.circle,
                      boxShadow: filled
                          ? [
                              BoxShadow(
                                color: _kOrange.withValues(alpha: 0.4),
                                blurRadius: 8,
                              ),
                            ]
                          : [],
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 12),

            if (_error != null)
              Text(
                _error!,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  color: Colors.red,
                  fontWeight: FontWeight.w700,
                ),
              ),
            const SizedBox(height: 20),

            // Visual Numpad
            Column(
              children: [
                for (final row in [
                  ['1', '2', '3'],
                  ['4', '5', '6'],
                  ['7', '8', '9'],
                  ['', '0', '⌫'],
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: row.map((key) {
                        if (key.isEmpty) return const SizedBox(width: 58);
                        return GestureDetector(
                          onTap: key == '⌫' ? _onDelete : () => _onDigit(key),
                          child: Container(
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              color: key == '⌫'
                                  ? Colors.transparent
                                  : const Color(0xFFF3F4F6),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: key == '⌫'
                                  ? const Icon(
                                      Icons.backspace_rounded,
                                      color: _kNavy,
                                      size: 18,
                                    )
                                  : Text(
                                      key,
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        color: _kNavy,
                                      ),
                                    ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            // Cancel button
            TextButton(
              onPressed: _loading ? null : () => Navigator.pop(context, null),
              child: Text(
                'Huỷ bỏ',
                style: GoogleFonts.plusJakartaSans(
                  color: _kNavy.withValues(alpha: 0.5),
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemNoteInput extends StatefulWidget {
  final BanSessionItemModel item;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onEdited;
  final void Function(String text) onCommit;

  const _ItemNoteInput({
    required this.item,
    required this.controller,
    required this.focusNode,
    required this.onEdited,
    required this.onCommit,
  });

  @override
  State<_ItemNoteInput> createState() => _ItemNoteInputState();
}

class _ItemNoteInputState extends State<_ItemNoteInput> {
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(covariant _ItemNoteInput old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocusChange);
      widget.focusNode.addListener(_onFocusChange);
    }
    // Máy khác (hoặc server) đã đổi ghi chú → cập nhật ô nhập nếu mình không đang sửa.
    final remote = widget.item.note ?? '';
    if ((old.item.note ?? '') != remote &&
        !_edited &&
        !widget.focusNode.hasFocus &&
        widget.controller.text != remote) {
      widget.controller.text = remote;
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    super.dispose();
  }

  void _onFocusChange() {
    // Chỉ lưu khi người dùng thực sự gõ — không ghi đè bằng text cũ/rỗng.
    if (!widget.focusNode.hasFocus && _edited) {
      _edited = false;
      widget.onCommit(widget.controller.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      focusNode: widget.focusNode,
      controller: widget.controller,
      onChanged: (_) {
        _edited = true;
        widget.onEdited();
      },
      style: GoogleFonts.plusJakartaSans(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: _kNavy,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Ghi chú cho nhà bếp (vd: ít rau, không hành...)',
        hintStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12,
          color: _kNavy.withValues(alpha: 0.35),
        ),
        prefixIcon: Icon(
          Icons.edit_note_rounded,
          size: 18,
          color: _kNavy.withValues(alpha: 0.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
        border: InputBorder.none,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _kNavy, width: 1.2),
        ),
      ),
    );
  }
}

/// Một bước phụ khi hủy bàn. `optional` = lỗi chỉ ghi log, không chặn việc hủy.
class CancelStep {
  CancelStep(this.name, this.run, {this.optional = false});
  final String name;
  final Future<void> Function() run;
  final bool optional;
}

class CancelStepFailure implements Exception {
  CancelStepFailure(this.step, this.cause);
  final String step;
  final Object cause;
  @override
  String toString() => 'Bước "$step" lỗi: $cause';
}

/// Hủy bàn an toàn: chạy các bước phụ theo thứ tự rồi mới đóng phiên (bước cuối).
/// Bước bắt buộc lỗi -> ném [CancelStepFailure] và KHÔNG đóng phiên (bàn vẫn mở để thử lại).
/// Bước `optional` lỗi -> chỉ ghi cảnh báo.
Future<void> runCancelSteps({
  required String sessionId,
  required String tableLabel,
  required List<CancelStep> steps,
  required Future<void> Function() closeSession,
}) async {
  for (final step in steps) {
    try {
      await step.run();
    } catch (e) {
      if (step.optional) {
        AppLogger.warning(
          'ban_screen',
          'Hủy bàn $tableLabel (phiên $sessionId): bước phụ "${step.name}" lỗi, bỏ qua: $e',
        );
        continue;
      }
      throw CancelStepFailure(step.name, e);
    }
  }
  try {
    await closeSession();
  } catch (e) {
    throw CancelStepFailure('đóng phiên', e);
  }
  AppLogger.info('ban_screen', 'Đã hủy bàn $tableLabel (phiên $sessionId)');
}

final Set<String> _unsentOverdueLogged = <String>{};

/// Ghi log một lần cho mỗi đợt món chưa gửi bếp quá 3 phút (khóa = phiên + số món quá hạn).
void _logUnsentOverdueOnce(
  String tableLabel,
  String sessionId,
  List<BanSessionItemModel> overdue,
) {
  if (!_unsentOverdueLogged.add('$sessionId:${overdue.length}')) return;
  AppLogger.action(
    'unsent_overdue',
    'Món chưa gửi bếp quá 3 phút',
    table: tableLabel,
    sessionId: sessionId,
    lines: overdue.length,
    result: 'chưa gửi bếp',
    level: 'WARNING',
    extra: {'item_names': overdue.map((i) => i.productName).toList()},
  );
}

/// Đối chiếu danh sách món đang hiện trên màn hình với máy chủ trước khi in tạm tính
/// hoặc mở thanh toán. Màn hình từng đứng yên ở 4 món trong khi bàn đã có 7 món
/// (tạm tính 113k, thanh toán 219k). Lệch -> dùng bản máy chủ và ghi cảnh báo lên log.
/// Không tải được -> dùng bản đang hiện (có ghi log), không chặn nghiệp vụ.
Future<List<BanSessionItemModel>> reconcileSessionItems({
  required BanRepository repo,
  required String where,
  required String sessionId,
  required List<BanSessionItemModel> shown,
}) async {
  final fresh = await repo.fetchActiveSessionItems(sessionId);
  if (fresh == null) return shown;
  double money(List<BanSessionItemModel> l) =>
      l.fold<double>(0, (s, i) => s + i.subtotal);
  double qty(List<BanSessionItemModel> l) =>
      l.fold<double>(0, (s, i) => s + i.quantity);
  final stale =
      (money(fresh) - money(shown)).abs() > 0.5 ||
      (qty(fresh) - qty(shown)).abs() > 0.001;
  if (!stale) return shown;
  AppLogger.warning(
    'ban_items',
    'LỆCH danh sách món ($where) phiên $sessionId: màn hình ${qty(shown).toInt()} phần '
        '${money(shown).toInt()}đ, máy chủ ${qty(fresh).toInt()} phần ${money(fresh).toInt()}đ '
        '-> dùng bản máy chủ',
  );
  return fresh;
}

String _resolveWaiterName(List<BanSessionItemModel> items, String? fallback) {
  final waiters = items
      .map((i) => i.addedBy)
      .where((name) => name != null && name.isNotEmpty)
      .toSet();
  if (waiters.isEmpty) {
    return fallback ?? 'Không rõ';
  }
  return waiters.join(', ');
}

class _PulsingTableBorder extends StatefulWidget {
  final Widget child;
  final bool isPulsing;
  final BorderRadius borderRadius;

  const _PulsingTableBorder({
    required this.child,
    required this.isPulsing,
    required this.borderRadius,
  });

  @override
  State<_PulsingTableBorder> createState() => _PulsingTableBorderState();
}

class _PulsingTableBorderState extends State<_PulsingTableBorder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    _anim = Tween<double>(
      begin: 0.3,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    if (widget.isPulsing) _ctrl.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_PulsingTableBorder old) {
    super.didUpdateWidget(old);
    if (widget.isPulsing && !_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.isPulsing && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.value = 0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isPulsing) return widget.child;

    return AnimatedBuilder(
      animation: _anim,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            borderRadius: widget.borderRadius,
            border: Border.all(
              color: Colors.amber.withValues(alpha: _anim.value),
              width: 3.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.amber.withValues(alpha: _anim.value * 0.7),
                blurRadius: 14 * _anim.value,
                spreadRadius: 2 * _anim.value,
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Dòng trạng thái bill trong hộp thoại thanh toán thành công: đang in / đã gửi / chưa in (lỗi
/// ngay hoặc quá 30 giây, kèm nút In lại bill).
class _BillPrintStatusBar extends StatelessWidget {
  const _BillPrintStatusBar({required this.watch, required this.onReprint});

  final BillPrintWatchdog watch;
  final VoidCallback onReprint;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BillPrintStatus>(
      valueListenable: watch.status,
      builder: (context, status, _) {
        switch (status) {
          case BillPrintStatus.printed:
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: _kGreen,
                ),
                const SizedBox(width: 6),
                Text(
                  'Bill đã gửi máy in',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _kGreen,
                  ),
                ),
              ],
            );
          case BillPrintStatus.overdue:
            // Máy chưa cài máy in hoá đơn (vd quán bán bằng điện thoại, không in bill): chỉ một dòng
            // xám — khung đỏ mỗi lần thu tiền là báo động giả.
            if (watch.notConfigured) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: _kNavy.withValues(alpha: 0.45),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Máy này chưa cài máy in hoá đơn nên không in bill.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _kNavy.withValues(alpha: 0.55),
                      ),
                    ),
                  ),
                ],
              );
            }
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _kRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _kRed.withValues(alpha: 0.4)),
              ),
              child: Column(
                children: [
                  Text(
                    'Bill CHƯA in. Kiểm tra máy in bill.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _kRed,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onReprint,
                      icon: const Icon(Icons.print_rounded, size: 18),
                      label: Text(
                        'IN LẠI BILL',
                        style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            );
          case BillPrintStatus.pending:
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  'Đang in bill…',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _kNavy.withValues(alpha: 0.7),
                  ),
                ),
              ],
            );
        }
      },
    );
  }
}
