// lib/core/services/staff_service.dart
// ─────────────────────────────────────────────────────────────────────────────
// Staff Service — Quản lý nhân viên qua Supabase
// ─────────────────────────────────────────────────────────────────────────────
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart' show Color;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'staff_sync_service.dart';
import '../utils/app_logger.dart';

// ── Module IDs (khớp với module system) ───────────────────────────────────────
const kAllModules = [
  'pos',
  'kho',
  'kho_pro',
  'ban',
  'kitchen',
  'finance',
  'report',
  'loyalty',
  'staff',
  'chamcong',
  'tinhluong',
  'kay_ops',
  'log_viewer',
];

// Quyền mặc định mỗi role (module-level)
const kDefaultPerms = {
  'owner': [
    'pos',
    'kho',
    'kho_pro',
    'ban',
    'kitchen',
    'finance',
    'report',
    'loyalty',
    'staff',
    'chamcong',
    'tinhluong',
    'kay_ops',
    'log_viewer',
  ],
  'manager': [
    'pos',
    'kho',
    'kho_pro',
    'ban',
    'kitchen',
    'finance',
    'report',
    'tinhluong',
    'kay_ops',
    'log_viewer',
  ],
  'cashier': [
    'pos',
    'ban',
    'kay_ops',
    'chamcong',
    'report',
    'kho',
    'kitchen',
    'bill_printer',
  ],
  'waiter': ['pos', 'ban', 'kitchen', 'kay_ops', 'chamcong', 'tinhluong'],
  'kitchen': ['kitchen', 'kay_ops', 'chamcong'],
  'stock': ['kho', 'kho_pro', 'kay_ops', 'chamcong'],
};

// ── Action-level permissions ──────────────────────────────────────────────────
// Key pattern: '{module}.{action}'
const kAllActions = [
  'pos.cancel_bill', // Huỷ đơn hàng đã tạo
  'pos.apply_discount', // Áp dụng giảm giá thủ công
  'pos.edit_price', // Sửa giá bán tại quầy
  'pos.view_history', // Xem lịch sử đơn toàn quán
  'pos.checkout', // Thanh toán hoá đơn
  'ban.manage_structure', // Thêm/Sửa/Xoá bàn & khu vực
  'kho.edit_quantity', // Sửa số lượng tồn kho
  'kho.delete_item', // Xoá sản phẩm khỏi kho
  'kho_pro.view_cost', // Xem giá vốn món, lãi gộp & báo cáo Food Cost
  'kho_pro.manage_recipe', // Tạo, sửa, nhân bản và xoá công thức
  'kho_pro.production_waste', // Chạy lệnh SX, ghi hao hụt & đếm kiểm kê
  'kho_pro.approve_count', // Duyệt lệch kiểm kê, tắt kiểm mù & hoàn tác SX
  'finance.view_all', // Xem toàn bộ thu chi
  'report.view', // Xem báo cáo doanh thu
  'tinhluong.view_all',
  'tinhluong.manage_config',
  'tinhluong.approve_payroll',
  'tinhluong.srm_settings',
  'tinhluong.srm_review',
  'printer.manage_server',
];

// Label hiển thị trên UI — key → (tiêu đề, mô tả, module group)
const kActionMeta = <String, (String, String, String)>{
  'pos.cancel_bill': ('Huỷ đơn hàng', 'Cho phép huỷ bill đã tạo', 'POS'),
  'pos.apply_discount': (
    'Áp dụng giảm giá',
    'Giảm giá thủ công trên bill',
    'POS',
  ),
  'pos.edit_price': ('Sửa giá bán', 'Đổi giá sản phẩm lúc tính tiền', 'POS'),
  'pos.view_history': ('Xem lịch sử đơn', 'Xem toàn bộ đơn hàng cũ', 'POS'),
  'pos.checkout': (
    'Thanh toán hoá đơn',
    'Bấm nút thanh toán & in hoá đơn',
    'POS',
  ),
  'ban.manage_structure': (
    'Thêm/Sửa bàn & khu vực',
    'Quản lý danh sách bàn và khu vực',
    'Quản lý bàn',
  ),
  'kho.edit_quantity': ('Sửa số lượng tồn', 'Chỉnh tồn kho thủ công', 'Kho'),
  'kho.delete_item': ('Xoá sản phẩm kho', 'Xoá vĩnh viễn khỏi kho', 'Kho'),
  'kho_pro.view_cost': (
    'Xem giá vốn & Food Cost',
    'Xem giá vốn từng món, lãi gộp và báo cáo Food Cost/BCG',
    'Kho CN',
  ),
  'kho_pro.manage_recipe': (
    'Tạo / sửa công thức',
    'Tạo, sửa, nhân bản, gắn modifier và xoá công thức',
    'Kho CN',
  ),
  'kho_pro.production_waste': (
    'Sản xuất & ghi hao hụt',
    'Chạy lệnh sản xuất, ghi hao hụt và đếm kiểm kê kho',
    'Kho CN',
  ),
  'kho_pro.approve_count': (
    'Duyệt kiểm kê & hoàn tác SX',
    'Xác nhận chênh lệch kiểm kê, tắt kiểm mù và hoàn tác lệnh SX',
    'Kho CN',
  ),
  'finance.view_all': (
    'Xem toàn bộ thu chi',
    'Xem doanh thu & chi phí',
    'Thu Chi',
  ),
  'report.view': ('Xem báo cáo doanh thu', 'Xem KPI, thống kê', 'Báo Cáo'),
  'tinhluong.view_all': (
    'Xem toàn bộ lương',
    'Xem bảng lương của tất cả',
    'Lương',
  ),
  'tinhluong.manage_config': (
    'Quản lý thiết lập lương',
    'Cấu hình lương cơ bản/chấm công',
    'Lương',
  ),
  'tinhluong.approve_payroll': (
    'Chốt bảng lương',
    'Tính toán và chốt lương cuối kỳ',
    'Lương',
  ),
  'tinhluong.srm_settings': (
    'Thiết lập ghi nhận',
    'Cấu hình danh mục ghi nhận đóng góp',
    'Lương',
  ),
  'tinhluong.srm_review': (
    'Duyệt ghi nhận',
    'Duyệt/từ chối đề xuất ghi nhận',
    'Lương',
  ),
  'printer.manage_server': (
    'Quản lý Máy chủ in',
    'Đăng ký, chuyển đổi & cấu hình Print Server',
    'Máy in',
  ),
};

/// Ghi chú hiện dưới công tắc ở "Hành động nhạy cảm" cho những quyền app chưa kiểm tra
/// đầy đủ — để Chủ quán không tưởng đã chặn được. Xoá dòng khi đã gắn kiểm tra thật.
const kActionLimitNotes = <String, String>{
  'pos.edit_price': 'Chưa có tác dụng: app chưa kiểm tra quyền này.',
  'pos.apply_discount': 'Chưa có tác dụng: app chưa kiểm tra quyền này.',
  'finance.view_all': 'Chưa có tác dụng: vào được Thu Chi là xem được toàn bộ.',
  'pos.cancel_bill': 'Hiện chỉ chặn nút "Xóa hết" giỏ hàng chưa gửi bếp.',
  'pos.checkout':
      'Chỉ chặn thu tiền ở Quản lý Bàn (Thu ngân vẫn thu được) và đơn QR mang đi; màn Bán hàng chưa kiểm quyền này.'
};

// Quyền action mặc định mỗi role (restrictive by default — owner luôn có tất cả)
const kDefaultActionPerms = <String, List<String>>{
  'owner': [
    'pos.cancel_bill',
    'pos.apply_discount',
    'pos.edit_price',
    'pos.view_history',
    'pos.checkout',
    'ban.manage_structure',
    'kho.edit_quantity',
    'kho.delete_item',
    'kho_pro.view_cost',
    'kho_pro.manage_recipe',
    'kho_pro.production_waste',
    'kho_pro.approve_count',
    'finance.view_all',
    'report.view',
    'tinhluong.view_all',
    'tinhluong.manage_config',
    'tinhluong.approve_payroll',
    'tinhluong.srm_settings',
    'tinhluong.srm_review',
    'printer.manage_server',
  ],
  'manager': [
    'pos.cancel_bill',
    'pos.apply_discount',
    'pos.edit_price',
    'pos.view_history',
    'pos.checkout',
    'ban.manage_structure',
    'kho.edit_quantity',
    'kho.delete_item',
    'kho_pro.view_cost',
    'kho_pro.manage_recipe',
    'kho_pro.production_waste',
    'kho_pro.approve_count',
    'finance.view_all',
    'report.view',
    'tinhluong.view_all',
    'tinhluong.manage_config',
    'tinhluong.approve_payroll',
    'tinhluong.srm_settings',
    'tinhluong.srm_review',
    'printer.manage_server',
  ],
  'cashier': ['pos.apply_discount', 'pos.view_history', 'pos.checkout'],
  'waiter': <String>[],
  'kitchen': <String>[],
  'stock': [
    'kho.edit_quantity',
    'kho_pro.production_waste',
    'kho_pro.manage_recipe',
  ],
};

class StaffService {
  static SupabaseClient? get _db {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ══════════════════════════════════════════════════════════════════════════
  // QUYỀN ACTIONS — TỰ ĐỘNG SUY TỪ LEGO MODULES (Nguồn sự thật duy nhất)
  // ══════════════════════════════════════════════════════════════════════════

  /// Suy ra danh sách action permissions từ danh sách Lego Modules mà vai trò sở hữu.
  static Set<String> deriveActionPermsFromModules(
    List<String> modules, {
    String? roleName,
  }) {
    final perms = <String>{};
    final mods = modules.map((m) => m.toLowerCase().trim()).toSet();

    // Module pos (Bán hàng): có toàn bộ quyền pos.* bao gồm thanh toán.
    // Riêng Phục vụ: mặc định KHÔNG huỷ đơn / sửa giá — Chủ quán bật thêm ở "Hành động nhạy cảm".
    if (mods.contains('pos')) {
      final isWaiter = roleName != null && canonicalRole(roleName) == 'waiter';
      perms.addAll([
        if (!isWaiter) 'pos.cancel_bill',
        'pos.apply_discount',
        if (!isWaiter)
        'pos.edit_price',
        'pos.view_history',
        'pos.checkout',
      ]);
    }

    // Module ban (Quản lý bàn): có quyền quản lý bàn + checkout bàn
    if (mods.contains('ban')) {
      perms.add('ban.manage_structure');
      perms.add('pos.checkout');
    }

    // Module kho & kho_pro
    if (mods.contains('kho') || mods.contains('kho_pro')) {
      perms.add('kho.edit_quantity');
      perms.add('kho.delete_item');
    }
    // Quyền chi tiết Kho Chuyên Nghiệp: mặc định ẩn giá vốn & duyệt lệch với nhân viên thường
    if (mods.contains('kho_pro')) {
      perms.add('kho_pro.production_waste');
      final canon = roleName != null ? canonicalRole(roleName) : '';
      if (canon == 'stock') {
        perms.add('kho_pro.manage_recipe');
      }
    }

    // Module finance (Thu chi)
    if (mods.contains('finance')) {
      perms.add('finance.view_all');
    }

    // Module report (Báo cáo)
    if (mods.contains('report')) {
      perms.add('report.view');
    }

    // Module tinhluong (Lương & SRM)
    if (mods.contains('tinhluong')) {
      perms.addAll([
        'tinhluong.view_all',
        'tinhluong.manage_config',
        'tinhluong.approve_payroll',
        'tinhluong.srm_settings',
        'tinhluong.srm_review',
      ]);
    }

    // Module bill_printer (Máy in)
    if (mods.contains('bill_printer')) {
      perms.add('printer.manage_server');
    }

    // Bổ trợ theo tên vai trò chuẩn (owner / manager / cashier)
    if (roleName != null && roleName.isNotEmpty) {
      final canon = canonicalRole(roleName);
      if (canon == 'owner' || canon == 'manager') {
        perms.addAll(kAllActions);
      } else if (canon == 'cashier' ||
          roleName.toLowerCase().contains('thu ngân') ||
          roleName.toLowerCase().contains('quầy')) {
        perms.addAll([
          'pos.apply_discount',
          'pos.view_history',
          'pos.checkout',
        ]);
      }
    }

    return perms;
  }

  static Future<List<String>> getEffectiveActionPermissions({
    required String storeId,
    required String userId,
    required bool isOwner,
  }) async {
    if (isOwner) return List.from(kAllActions);

    final db = _db;
    if (db == null) return []; // Fail-closed

    try {
      try {
        db.rest.headers['x-store-id'] = storeId;
      } catch (_) {}

      // Không tin role từ SharedPreferences: khi cài đè/nâng cấp ứng dụng,
      // phiên Windows có thể vẫn giữ role cũ dù chủ quán đã đổi role trên DB.
      // Đồng thời đây là chốt fail-closed khi membership đã bị thu hồi.
      final membership = await db
          .from('store_members')
          .select('role')
          .eq('store_id', storeId)
          .eq('user_id', userId)
          .maybeSingle();
      final effectiveRole = (membership?['role'] as String?)?.trim() ?? '';
      if (effectiveRole.isEmpty) return [];

      final canonical = canonicalRole(effectiveRole);
      if (canonical == 'owner' || canonical == 'manager') {
        return List.from(kAllActions);
      }

      // Màn Phân quyền lưu theo TÊN vai trò của quán ("Phục vụ", "Thu ngân") còn tài khoản
      // giữ MÃ vai trò ("waiter", "cashier") → tìm cài đặt theo cả hai.
      final storeRoleRows = await db
          .from('store_roles')
          .select('name')
          .eq('store_id', storeId)
          .order('name'); // thứ tự cố định khi 2 tên vai trò cùng loại chuẩn
      final settingKeys = roleSettingKeys(effectiveRole, [
        for (final r in storeRoleRows) (r['name'] as String?)?.trim() ?? ''
      ]);

      // Quyền Chủ quán đã TẮT ở "Hành động nhạy cảm" — thắng cả quyền suy từ module.
      final denied = await _loadDeniedActions(db, storeId, settingKeys);

      // 1. NGUỒN SỰ THẬT CHÍNH: Lấy danh sách Lego Modules mà vai trò/nhân viên sở hữu
      final modules = await getModulePermissions(
        storeId,
        effectiveRole,
        userId: userId,
      );
      final derivedPerms = deriveActionPermsFromModules(
        modules,
        roleName: effectiveRole,
      );

      // 2. Tùy biến override từ app_settings nếu chủ quán có cấu hình chi tiết
      for (final key in settingKeys) {
        final row = await db
          .from('app_settings')
          .select('value')
          .eq('store_id', storeId)
          .eq('key', 'action_perms_$key')
            .maybeSingle();
        if (row == null || row['value'] == null) continue;
        // Có cài đặt (kể cả rỗng — Chủ quán tắt hết) thì dùng đúng cài đặt này, không rơi
        // xuống cài đặt cũ theo mã vai trò.
        final parsed = parseActionPermissions(row['value']);
          final merged = Set<String>.from(parsed);
          // Theo chuẩn Lego Modules (Single Source of Truth), luôn kế thừa quyền từ module:
          merged.addAll(derivedPerms);
          // Đảm bảo nếu vai trò có module pos/ban thì không bị mất pos.checkout
          if (modules.contains('pos') ||
              modules.contains('ban') ||
              canonical == 'cashier' ||
              effectiveRole.toLowerCase().contains('thu ngân')) {
            merged.add('pos.checkout');
          }
          if (modules.contains('bill_printer') ||
              canonical == 'cashier' ||
              effectiveRole.toLowerCase().contains('thu ngân')) {
            merged.add('printer.manage_server');
          }
          return applyActionDeny(merged, denied).toList();
      }

      // 3. Nếu chưa từng cấu hình app_settings: dùng derivedPerms từ Lego Modules
      if (derivedPerms.isNotEmpty) {
        return applyActionDeny(derivedPerms, denied).toList();
      }

      // 4. Fallback mặc định theo vai trò chuẩn
      final defaultPerms = kDefaultActionPerms[canonical] ?? [];
      return applyActionDeny(
              parseActionPermissions(defaultPerms).toSet(), denied)
          .toList();
    } catch (e) {
      // Lỗi truy vấn -> fail-closed: trả về mảng rỗng (deny all).
      return [];
    }
  }

  /// Khoá app_settings lưu các hành động Chủ quán đã TẮT cho vai trò (mảng JSON).
  /// Tách khỏi `action_perms_<vai trò>` để máy chủ (đọc mảng đó tìm pos.checkout) không bị ảnh hưởng.
  static String deniedActionsKey(String role) => 'action_perms_deny_$role';

  /// Quyền cuối cùng = quyền có được − quyền bị tắt.
  static Set<String> applyActionDeny(Set<String> perms, Set<String> denied) =>
      denied.isEmpty ? perms : perms.difference(denied);

  /// Khi lưu: hành động có nhờ module mà công tắc đang tắt → ghi vào danh sách tắt.
  static Set<String> computeDeniedActions(
          {required Set<String> derived, required Set<String> enabled}) =>
      derived.difference(enabled).intersection(kAllActions.toSet());

  /// Thứ tự khoá cài đặt quyền cho một tài khoản. Màn Phân quyền lưu theo TÊN vai trò của
  /// quán nên tên quán đứng trước: tên trùng (không phân biệt hoa thường), tên cùng loại
  /// chuẩn, rồi mới tới mã vai trò của tài khoản và loại chuẩn (cài đặt kiểu cũ).
  static List<String> roleSettingKeys(
      String role, List<String> storeRoleNames) {
    final canonical = canonicalRole(role);
    final keys = <String>[];
    void add(String k) {
      if (k.isNotEmpty && !keys.contains(k)) keys.add(k);
    }

    for (final n in storeRoleNames) {
      if (n.toLowerCase() == role.toLowerCase()) add(n);
    }
    for (final n in storeRoleNames) {
      if (canonicalRole(n) == canonical) add(n);
    }
    add(role);
    add(canonical);
    return keys;
  }

  static Future<Set<String>> _loadDeniedActions(
      SupabaseClient db, String storeId, List<String> keys) async {
    for (final r in keys) {
      final row = await db
            .from('app_settings')
            .select('value')
            .eq('store_id', storeId)
            .eq('key', deniedActionsKey(r))
          .maybeSingle();
      if (row != null && row['value'] != null) {
        return parseActionPermissions(row['value']).toSet();
      }
    }
    return <String>{};
  }

  static List<String> parseActionPermissions(dynamic rawActions) {
    if (rawActions == null) return [];

    List<dynamic> list;
    if (rawActions is String) {
      try {
        final decoded = jsonDecode(rawActions);
        if (decoded is List) {
          list = decoded;
        } else {
          return []; // Fail-closed nếu JSON không phải là mảng
        }
      } catch (_) {
        return []; // Fail-closed nếu JSON lỗi
      }
    } else if (rawActions is List) {
      list = rawActions;
    } else {
      return []; // Fail-closed
    }

    return list
        .whereType<String>()
        .where((a) => kAllActions.contains(a))
        .toSet()
        .toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // DANH SÁCH NHÂN VIÊN
  // ══════════════════════════════════════════════════════════════════════════
  static bool isUnassignedRole(String role) {
    final r = role.toLowerCase().trim();
    return r.isEmpty ||
        r == 'none' ||
        r == 'unassigned' ||
        r.contains('chưa phân') ||
        r.contains('chưa gán') ||
        r.contains('chưa có') ||
        r.contains('chưa cấp');
  }

  static List<StaffMember> _parseStaffDirectoryRows(dynamic raw) {
    final list = <StaffMember>[];
    final rows = raw is List
        ? raw
        : (raw is Map && raw['data'] is List)
            ? (raw['data'] as List)
            : const [];
    for (final item in rows) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final userId = (m['user_id'] as String?)?.trim();
      if (userId == null || userId.isEmpty) continue;
      final role = (m['role'] as String?)?.trim() ?? 'unassigned';
      final isOwnerFlag = (m['is_owner'] as bool?) ?? false;
      final isOwnerRole = isOwnerFlag ||
          role.toLowerCase() == 'owner' ||
          role.toLowerCase() == 'chủ quán' ||
          canonicalRole(role) == 'owner';
      final rawName = (m['name'] as String?)?.trim();
      final phone = (m['phone'] as String?)?.trim() ?? '';
      final cleanDigits = phone.replaceAll(RegExp(r'\D'), '');
      final name = (rawName != null &&
              rawName.isNotEmpty &&
              rawName != 'Nhân viên' &&
              rawName != 'Nhân viên mới')
          ? rawName
          : (cleanDigits.isNotEmpty
              ? 'NV $cleanDigits'
              : (isUnassignedRole(role) ? 'Nhân viên mới' : 'Nhân viên'));
      final hourlyRate = (m['hourly_rate'] as num?)?.toDouble() ?? 0;
      final isClockedIn = (m['is_clocked_in'] as bool?) ?? false;
      final shiftConfigId = m['shift_config_id']?.toString();

      list.add(
        StaffMember(
          userId: userId,
          name: name,
          phone: phone,
          role: role,
          isOwner: isOwnerRole,
          hourlyRate: hourlyRate,
          baseSalary: 0,
          jobDesc: '',
          startDate: null,
          isClockedIn: isClockedIn,
          shiftConfigId: shiftConfigId,
        ),
      );
    }
    return list;
  }

  static Future<List<StaffMember>> getStaffList(String storeId) async {
    final db = _db;
    if (db == null && rpcTransportOverride == null) return [];
    try {
      try {
        db?.rest.headers['x-store-id'] = storeId;
      } catch (_) {}

      // 0. Thử gọi RPC bảo mật get_store_staff_directory_v4 (Security Definer, chống chặn RLS)
      if (rpcTransportOverride != null) {
        try {
          final rpcRes = await rpcTransportOverride!(
            'get_store_staff_directory_v4',
            {'p_store_id': storeId},
          );
          if (rpcRes is List) {
            final parsed = _parseStaffDirectoryRows(rpcRes);
            if (parsed.isNotEmpty) return parsed;
          }
        } catch (_) {}
      } else if (db != null) {
        try {
          final rpcRes = await db.rpc(
            'get_store_staff_directory_v4',
            params: {'p_store_id': storeId},
          );
          if (rpcRes is List) {
            final parsed = _parseStaffDirectoryRows(rpcRes);
            if (parsed.isNotEmpty) return parsed;
          }
        } catch (_) {}
      }

      if (db == null) return [];

      // 1. NGUỒN SỰ THẬT DUY NHẤT (Single Source of Truth) cho danh sách thành viên & vai trò: store_members
      // Resilient: Thử truy vấn kèm user_accounts; nếu bị lỗi quan hệ/RLS thì fallback query store_members độc lập.
      List<dynamic> memberRows = [];
      bool joinedAccounts = false;
      try {
        memberRows = await db
            .from('store_members')
            .select(
              'id, role, is_owner, user_id, shift_config_id, user_accounts(id, phone, display_name)',
            )
            .eq('store_id', storeId);
        joinedAccounts = true;
      } catch (e) {
        debugPrint(
          '[StaffService.getStaffList] Embedded user_accounts failed: $e, falling back to standalone query',
        );
        try {
          memberRows = await db
              .from('store_members')
              .select('id, role, is_owner, user_id, shift_config_id')
              .eq('store_id', storeId);
        } catch (e2) {
          debugPrint('[StaffService.getStaffList] store_members standalone failed: $e2');
          return [];
        }
      }

      // 2. Lấy hồ sơ chi tiết (lương, mô tả...) từ staff_members (nếu có)
      final staffProfileMap = <String, Map<String, dynamic>>{};
      try {
        final staffRows = await db
            .from('staff_members')
            .select('id, name, phone, role, hourly_rate, is_active')
            .eq('store_id', storeId)
            .neq('is_active', false);
        for (final s in staffRows) {
          final id = s['id'] as String;
          staffProfileMap[id] = s;
        }
      } catch (_) {}

      // 3. Fallback nạp danh tính trực tiếp từ user_accounts cho các thành viên chưa có profile
      final directUserMap = <String, Map<String, dynamic>>{};
      final missingUserIds = <String>{};
      for (final m in memberRows) {
        final userObj = m['user_accounts'];
        final userMap = (userObj is Map<String, dynamic>)
            ? userObj
            : (userObj is List && userObj.isNotEmpty && userObj[0] is Map)
                ? Map<String, dynamic>.from(userObj[0] as Map)
                : null;
        final uid = (m['user_id'] as String?) ?? (userMap?['id'] as String?);
        if (uid == null) continue;
        final hasProfile = staffProfileMap.containsKey(uid) ||
            (m['id'] != null && staffProfileMap.containsKey(m['id']));
        final hasJoinedUser = joinedAccounts &&
            userMap != null &&
            (userMap['display_name'] as String? ?? '').isNotEmpty;
        if (!hasProfile && !hasJoinedUser) {
          missingUserIds.add(uid);
        }
      }

      if (missingUserIds.isNotEmpty) {
        final idList = missingUserIds.toList();
        const chunkSize = 80;
        for (var i = 0; i < idList.length; i += chunkSize) {
          final chunk = idList.sublist(
            i,
            (i + chunkSize > idList.length) ? idList.length : i + chunkSize,
          );
          try {
            final userAccRows = await db
                .from('user_accounts')
                .select('id, phone, display_name')
                .inFilter('id', chunk);
            for (final u in userAccRows) {
              final uid = u['id'] as String?;
              if (uid != null) directUserMap[uid] = u;
            }
          } catch (_) {}
        }
      }

      // 4. Lấy ca làm việc đang mở (chấm công)
      Set<String> activeIds = {};
      try {
        final activeShifts = await db
            .from('staff_shifts')
            .select('user_id')
            .eq('store_id', storeId)
            .isFilter('clock_out', null);
        activeIds = {for (var s in activeShifts) s['user_id'] as String};
      } catch (_) {}

      final resultList = <StaffMember>[];

      for (final m in memberRows) {
        final userObj = m['user_accounts'];
        final user = (userObj is Map<String, dynamic>)
            ? userObj
            : (userObj is List && userObj.isNotEmpty && userObj[0] is Map)
                ? Map<String, dynamic>.from(userObj[0] as Map)
                : null;
        final userId = (m['user_id'] as String?) ?? (user?['id'] as String?);
        if (userId == null) continue;

        final directUser = directUserMap[userId];
        final isOwnerFlag = (m['is_owner'] as bool?) ?? false;
        final role = (m['role'] as String?) ?? 'unassigned';
        final isOwnerRole =
            isOwnerFlag ||
            role.toLowerCase() == 'owner' ||
            role.toLowerCase() == 'chủ quán' ||
            canonicalRole(role) == 'owner';

        // Lấy tên/sđt/lương từ staff_members profile (nếu có) hoặc user_accounts
        final memberId = m['id'] as String?;
        final profile =
            staffProfileMap[userId] ??
            (memberId != null ? staffProfileMap[memberId] : null);

        // Ưu tiên tên thực tế: nếu profile name là placeholder ('Nhân viên', 'Nhân viên mới'),
        // ưu tiên lấy display_name từ user_accounts (user hoặc directUser)
        final pName = (profile?['name'] as String?)?.trim();
        final uName = (user?['display_name'] as String?)?.trim();
        final dName = (directUser?['display_name'] as String?)?.trim();

        String? rawName;
        if (pName != null && pName.isNotEmpty && pName != 'Nhân viên' && pName != 'Nhân viên mới') {
          rawName = pName;
        } else if (uName != null && uName.isNotEmpty && uName != 'Nhân viên' && uName != 'Nhân viên mới') {
          rawName = uName;
        } else if (dName != null && dName.isNotEmpty && dName != 'Nhân viên' && dName != 'Nhân viên mới') {
          rawName = dName;
        } else if (pName != null && pName.isNotEmpty) {
          rawName = pName;
        } else if (uName != null && uName.isNotEmpty) {
          rawName = uName;
        } else if (dName != null && dName.isNotEmpty) {
          rawName = dName;
        }

        // Ưu tiên SĐT hợp lệ
        final pPhone = (profile?['phone'] as String?)?.trim() ?? '';
        final uPhone = (user?['phone'] as String?)?.trim() ?? '';
        final dPhone = (directUser?['phone'] as String?)?.trim() ?? '';
        final rawPhone = pPhone.isNotEmpty
            ? pPhone
            : (uPhone.isNotEmpty ? uPhone : dPhone);

        final cleanDigits = rawPhone.replaceAll(RegExp(r'\D'), '');
        final name = (rawName != null &&
                rawName.trim().isNotEmpty &&
                rawName != 'Nhân viên' &&
                rawName != 'Nhân viên mới')
            ? rawName.trim()
            : (cleanDigits.isNotEmpty
                ? 'NV $cleanDigits'
                : (isUnassignedRole(role) ? 'Nhân viên mới' : 'Nhân viên'));

        final hourlyRate = (profile?['hourly_rate'] as num?)?.toDouble() ?? 0;

        resultList.add(
          StaffMember(
            userId: userId,
            name: name,
            phone: rawPhone,
            role: role, // ⭐ NGUỒN SỰ THẬT DUY NHẤT: role từ store_members
            isOwner: isOwnerRole,
            hourlyRate: hourlyRate,
            baseSalary: 0,
            jobDesc: '',
            startDate: null,
            isClockedIn: activeIds.contains(userId),
            shiftConfigId: m['shift_config_id'] as String?,
          ),
        );
      }

      return resultList;
    } catch (e) {
      debugPrint('[StaffService.getStaffList] error: $e');
      return [];
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // THÊM NHÂN VIÊN bằng SĐT
  // ══════════════════════════════════════════════════════════════════════════
  static Future<AddStaffResult> addStaffByPhone({
    required String storeId,
    required String phone,
    String? name,
    required String role,
    required String addedByUserId,
  }) async {
    final rLower = role.toLowerCase().trim();
    if (rLower == 'owner' || rLower == 'chủ quán' || rLower == 'chu quan') {
      return AddStaffResult.error(
        'Không thể gán vai trò Chủ quán cho nhân viên mới.',
      );
    }

    final db = _db;
    if (db == null && rpcTransportOverride == null) {
      return AddStaffResult.error('Không kết nối được server.');
    }

    final rawPhone = phone.trim().replaceAll(RegExp(r'\s|-|\(|\)'), '');
    final cleanDigits = rawPhone.replaceAll(RegExp(r'\D'), '');
    var p = rawPhone;
    if (p.startsWith('0')) {
      p = '+84${p.substring(1)}';
    } else if (p.startsWith('84') && !p.startsWith('+84')) {
      p = '+$p';
    }

    try {
      // 1. Thêm nhân viên qua Server-Side Security Definer RPC
      final rpcParams = {
        'p_store_id': storeId,
        'p_name': (name != null && name.trim().isNotEmpty)
            ? name.trim()
            : 'NV ${cleanDigits.isNotEmpty ? cleanDigits : phone}',
        'p_phone': p,
        'p_role': role,
      };

      final dynamic rpcRes;
      if (rpcTransportOverride != null) {
        rpcRes = await rpcTransportOverride!(
          'admin_create_staff_member_v4',
          rpcParams,
        );
      } else {
        rpcRes = await db!.rpc(
          'admin_create_staff_member_v4',
          params: rpcParams,
        );
      }

      String userId;
      String userName;

      if (rpcRes is Map) {
        final map = Map<String, dynamic>.from(rpcRes);
        if (map['success'] != true) {
          return AddStaffResult.error(
            map['message'] as String? ?? 'Không thể thêm nhân viên.',
          );
        }
        userId = map['staff_id'] as String;
        userName =
            (map['name'] as String?) ??
            ((name != null && name.trim().isNotEmpty)
                ? name.trim()
                : 'NV $cleanDigits');
      } else {
        return AddStaffResult.error(
          'Dịch vụ quản trị nhân viên chưa sẵn sàng.',
        );
      }

      // 2. Tạo profile mặc định (best effort)
      if (db != null) {
        try {
          await db.from('staff_profiles').upsert({
            'user_id': userId,
            'store_id': storeId,
            'job_desc': _defaultJobDesc(role),
            'start_date': DateTime.now().toIso8601String().split('T').first,
          }, onConflict: 'user_id,store_id');
        } catch (_) {}

        // Ghi log
        await _logPermChange(
          storeId: storeId,
          byUser: addedByUserId,
          targetUser: userId,
          action: 'add_staff',
          detail: {'role': role, 'name': userName},
        );
      }

      return AddStaffResult.success(userId: userId, userName: userName);
    } on PostgrestException catch (e) {
      debugPrint('[StaffService] addStaff PostgrestException: ${e.message}');
      return AddStaffResult.error('Lỗi: ${e.message}');
    } catch (e) {
      debugPrint('[StaffService] addStaff error: $e');
      return AddStaffResult.error('Lỗi: $e');
    }
  }

  static Future<dynamic> Function(
    String rpcName,
    Map<String, dynamic> params,
  )?
  rpcTransportOverride;

  static Future<void> Function({
    required String storeId,
    required String targetUserId,
  })?
  broadcastHandlerOverride;

  static Future<void> assignShiftConfig({
    required String storeId,
    required String userId,
    String? shiftConfigId,
  }) async {
    await ShiftConfigService.assignShiftToStaff(
      storeId: storeId,
      userId: userId,
      shiftConfigId: shiftConfigId,
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // XOÁ NHÂN VIÊN (Atomic RPC Revocation — 0 Client Fallback)
  // ══════════════════════════════════════════════════════════════════════════
  static Future<void> removeStaff({
    required String storeId,
    required String userId,
    required String removedByUserId,
    String staffName = '',
  }) async {
    final db = _db;
    if (db == null && rpcTransportOverride == null) {
      throw Exception('Không thể kết nối cơ sở dữ liệu server.');
    }

    final rpcParams = {'p_store_id': storeId, 'p_staff_id': userId};

    dynamic rpcRes;
    try {
      if (rpcTransportOverride != null) {
        rpcRes = await rpcTransportOverride!(
          'admin_revoke_staff_membership_v4',
          rpcParams,
        );
      } else {
        rpcRes = await db!.rpc(
          'admin_revoke_staff_membership_v4',
          params: rpcParams,
        );
      }
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('PGRST202') ||
          errStr.contains('Could not find the function')) {
        throw Exception('Server chưa cài migration thu hồi nhân viên.');
      }
      rethrow;
    }

    if (rpcRes != null && rpcRes is Map) {
      final success = (rpcRes['success'] as bool?) ?? false;
      final msg =
          (rpcRes['message'] as String?) ?? 'Thu hồi quyền nhân viên thất bại.';

      if (!success) {
        throw Exception(msg);
      }

      if (broadcastHandlerOverride != null) {
        await broadcastHandlerOverride!(storeId: storeId, targetUserId: userId);
      } else {
        unawaited(
          StaffSyncService.broadcastStaffRemoved(
            storeId: storeId,
            targetUserId: userId,
          ),
        );
      }
      return;
    }

    throw Exception(
      'Thu hồi quyền nhân viên từ server trả về kết quả không hợp lệ.',
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ĐỔI ROLE
  // ══════════════════════════════════════════════════════════════════════════
  static Future<void> updateRole({
    required String storeId,
    required String userId,
    required String newRole,
    required String changedByUserId,
    String oldRole = '',
    List<String>? directModules,
  }) async {
    final rLower = newRole.toLowerCase().trim();
    if (rLower == 'owner' || rLower == 'chủ quán' || rLower == 'chu quan') {
      debugPrint('[StaffService] updateRole blocked: cannot assign owner role');
      return;
    }

    final db = _db;
    if (db == null && rpcTransportOverride == null) {
      throw StateError('Không thể kết nối cơ sở dữ liệu server.');
    }

    try {
      final rpcParams = {
        'p_store_id': storeId,
        'p_staff_id': userId,
        'p_new_role': newRole,
      };

      final dynamic rpcRes;
      if (rpcTransportOverride != null) {
        rpcRes = await rpcTransportOverride!(
          'admin_update_staff_role_v4',
          rpcParams,
        );
      } else {
        rpcRes = await db!.rpc(
          'admin_update_staff_role_v4',
          params: rpcParams,
        );
      }
      if (rpcRes is Map) {
        final map = Map<String, dynamic>.from(rpcRes);
        if (map['success'] != true) {
          throw StateError(
            map['message'] as String? ??
                'Không thể cập nhật vai trò nhân viên.',
          );
        }
      } else {
        throw StateError(
          'Dịch vụ quản trị nhân viên trả về kết quả không hợp lệ.',
        );
      }
    } catch (e) {
      debugPrint('[StaffService] updateRole RPC error: $e');
      rethrow;
    }

    if (db != null) {
      await _logPermChange(
        storeId: storeId,
        byUser: changedByUserId,
        targetUser: userId,
        action: 'role_change',
        detail: {'old': oldRole, 'new': newRole},
      );
    }
    // Real-time: notify nhân viên bị đổi role
    if (broadcastHandlerOverride != null) {
      await broadcastHandlerOverride!(storeId: storeId, targetUserId: userId);
    } else {
      unawaited(
        StaffSyncService.broadcastRoleChanged(
          storeId: storeId,
          targetUserId: userId,
          newRole: newRole,
        ),
      );
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CẬP NHẬT HỒ SƠ
  // ══════════════════════════════════════════════════════════════════════════
  static Future<void> updateProfile({
    required String storeId,
    required String userId,
    double? hourlyRate,
    double? baseSalary,
    String? jobDesc,
    // ‼️ FIX: thêm startDate — trước đây UI đã có date picker nhưng service không nhận field này
    String? startDate,
  }) async {
    final db = _db;
    if (db == null) return;
    final data = <String, dynamic>{'user_id': userId, 'store_id': storeId};
    if (hourlyRate != null) data['hourly_rate'] = hourlyRate;
    if (baseSalary != null) data['base_salary'] = baseSalary;
    if (jobDesc != null) data['job_desc'] = jobDesc;
    if (startDate != null) data['start_date'] = startDate;
    await db
        .from('staff_profiles')
        .upsert(data, onConflict: 'user_id,store_id');
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CHẤM CÔNG
  // ══════════════════════════════════════════════════════════════════════════
  /// Gọi RPC máy chủ tự động cắt các ca đang mở vượt ngưỡng (khung ca + 2h hoặc trần 14h).
  /// Trả về danh sách các ca vừa bị tự cắt (rỗng nếu không có hoặc mất mạng).
  static Future<List<Map<String, dynamic>>> autoCloseStaleShifts({
    required String storeId,
    String? userId,
    int maxHours = 14,
  }) async {
    final db = _db;
    if (db == null || storeId.isEmpty) return const [];
    try {
      final params = <String, dynamic>{
        'p_store_id': storeId,
        'p_max_hours': maxHours,
      };
      if (userId != null && userId.isNotEmpty) {
        params['p_user_id'] = userId;
      }
      final res = await db.rpc('auto_close_stale_shifts_v1', params: params);
      if (res is List) {
        return res
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      return const [];
    } catch (e) {
      debugPrint('[StaffService.autoCloseStaleShifts] $e');
      return const [];
    }
  }

  static Future<String?> clockIn(
    String userId,
    String storeId, {
    String? userName,
    String? photoUrl,
    double? latitude,
    double? longitude,
    String? address,
    String? driveFileId,
  }) async {
    final db = _db;
    if (db == null) return null;

    // 1. Tự động cắt ca cũ quá hạn phía máy chủ (theo khung ca + 2h hoặc trần 14h)
    await autoCloseStaleShifts(storeId: storeId, userId: userId);

    // 2. Kiểm tra đã có ca mở chưa
    final open = await db
        .from('staff_shifts')
        .select('id, clock_in, note')
        .eq('user_id', userId)
        .eq('store_id', storeId)
        .isFilter('clock_out', null)
        .maybeSingle();
    if (open != null) {
      final openId = open['id'] as String;
      final openClockInStr = open['clock_in'] as String;
      final openClockIn = DateTime.parse(openClockInStr).toLocal();
      final nowLocal = DateTime.now();

      final isTooOld = nowLocal.difference(openClockIn).inHours >= 14;
      final isOpenFromPastDay =
          openClockIn.year != nowLocal.year ||
          openClockIn.month != nowLocal.month ||
          openClockIn.day != nowLocal.day;

      if (isTooOld || isOpenFromPastDay) {
        // Fallback nếu RPC chưa chạy: tự đóng ca cũ tối đa +8h
        final autoClockOutTime = openClockIn.add(const Duration(hours: 8));
        final finalClockOut = autoClockOutTime.isAfter(nowLocal)
            ? nowLocal
            : autoClockOutTime;

        final existingNote = open['note'] as String? ?? '';
        final newNote = existingNote.isEmpty
            ? '[Hệ thống tự cắt công +8h do quên đóng ca]'
            : '$existingNote\n[Hệ thống tự cắt công +8h do quên đóng ca]';

        await db
            .from('staff_shifts')
            .update({
              'clock_out': finalClockOut.toUtc().toIso8601String(),
              'note': newNote,
              'is_forgot_clockout': true,
              'auto_closed_at': nowLocal.toUtc().toIso8601String(),
            })
            .eq('id', openId);
      } else {
        return openId;
      }
    }

    // ‼️ PREVENT ORPHAN SHIFTS: Đảm bảo userId có thông tin hồ sơ nhân viên chuẩn
    try {
      final staffExists = await db
          .from('staff_members')
          .select('id, name')
          .eq('id', userId)
          .maybeSingle();
      final currentName = staffExists?['name'] as String?;
      if (staffExists == null ||
          currentName == null ||
          currentName.trim().isEmpty ||
          currentName == 'Nhân viên') {
        final userAcc = await db
            .from('user_accounts')
            .select('id, display_name, phone')
            .eq('id', userId)
            .maybeSingle();
        final realName =
            (userAcc?['display_name'] as String?) ??
            (userName?.isNotEmpty == true ? userName : null);
        if (realName != null && realName.trim().isNotEmpty) {
          await db.from('staff_members').upsert({
            'id': userId,
            'store_id': storeId,
            'name': realName.trim(),
            'phone': userAcc?['phone'],
            'role': 'cashier',
            'is_active': true,
          });
        }
      }
    } catch (_) {}

    final data = <String, dynamic>{
      'user_id': userId,
      'store_id': storeId,
      'source': 'manual',
    };
    if (photoUrl != null) data['photo_url'] = photoUrl;
    if (latitude != null) data['latitude'] = latitude;
    if (longitude != null) data['longitude'] = longitude;
    if (address != null) data['address'] = address;
    if (driveFileId != null) data['drive_file_id'] = driveFileId;
    final res = await db
        .from('staff_shifts')
        .insert(data)
        .select('id')
        .single();
    AppLogger.info('auth', 'Nhan vien bat dau vao ca (Clock-In) thanh cong.');
    return res['id'] as String;
  }

  /// Trả về bản ghi sau khi máy chủ cập nhật (bao gồm giờ `clock_out` nếu trigger tự cắt do quá hạn).
  static Future<Map<String, dynamic>?> clockOut(
    String shiftId, {
    String? photoUrl,
    double? latitude,
    double? longitude,
    String? address,
    String? driveFileId,
  }) async {
    final db = _db;
    if (db == null) return null;
    final data = <String, dynamic>{
      'clock_out': DateTime.now().toUtc().toIso8601String(),
    };
    if (photoUrl != null) data['photo_url_out'] = photoUrl;
    if (latitude != null) data['latitude_out'] = latitude;
    if (longitude != null) data['longitude_out'] = longitude;
    if (address != null) data['address_out'] = address;
    if (driveFileId != null) data['drive_file_id_out'] = driveFileId;
    final updated = await db
        .from('staff_shifts')
        .update(data)
        .eq('id', shiftId)
        .select('id, clock_in, clock_out, is_forgot_clockout, auto_closed_at, note')
        .maybeSingle();
    AppLogger.info('auth', 'Nhan vien ket thuc ca lam (Clock-Out) thanh cong.');
    return updated;
  }

  // ── Manager: Sửa giờ vào/ra ca ──────────────────────────────────────────
  static Future<void> updateShift(
    String shiftId, {
    DateTime? clockIn,
    DateTime? clockOut,
  }) async {
    final db = _db;
    if (db == null) return;
    final data = <String, dynamic>{};
    if (clockIn != null) data['clock_in'] = clockIn.toUtc().toIso8601String();
    if (clockOut != null) {
      data['clock_out'] = clockOut.toUtc().toIso8601String();
    }
    if (data.isEmpty) return;
    await db.from('staff_shifts').update(data).eq('id', shiftId);
    AppLogger.info('auth', 'Cap nhat ca lam viec $shiftId thanh cong.');
  }

  /// Gán lại ca làm việc cho nhân viên khác
  static Future<bool> reassignShift(String shiftId, String newUserId) async {
    final db = _db;
    if (db == null) return false;
    try {
      await db
          .from('staff_shifts')
          .update({'user_id': newUserId})
          .eq('id', shiftId);
      return true;
    } catch (e) {
      debugPrint('[StaffService] reassignShift error: $e');
      return false;
    }
  }

  /// Xoá ca làm việc (ca rác / ca thử nghiệm)
  static Future<bool> deleteShift(String shiftId) async {
    final db = _db;
    if (db == null) return false;
    try {
      await db.from('staff_shifts').delete().eq('id', shiftId);
      return true;
    } catch (e) {
      debugPrint('[StaffService] deleteShift error: $e');
      return false;
    }
  }

  static Future<String?> getOpenShiftId(String userId, String storeId) async {
    final db = _db;
    if (db == null) return null;
    final res = await db
        .from('staff_shifts')
        .select('id')
        .eq('user_id', userId)
        .eq('store_id', storeId)
        .isFilter('clock_out', null)
        .maybeSingle();
    return res?['id'] as String?;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LỊCH SỬ CHẤM CÔNG
  // ══════════════════════════════════════════════════════════════════════════
  static Future<List<ShiftRecord>> getShifts({
    required String storeId,
    String? userId,
    int limit = 50,
  }) async {
    final db = _db;
    if (db == null) return [];
    try {
      const sel = '*';
      final List<dynamic> rows;
      if (userId != null) {
        rows = await db
            .from('staff_shifts')
            .select(sel)
            .eq('store_id', storeId)
            .eq('user_id', userId)
            .order('clock_in', ascending: false)
            .limit(limit);
      } else {
        rows = await db
            .from('staff_shifts')
            .select(sel)
            .eq('store_id', storeId)
            .order('clock_in', ascending: false)
            .limit(limit);
      }
      if (rows.isEmpty) return [];

      final userIds = rows.map((r) => r['user_id'] as String).toSet().toList();
      final nameMap = await _resolveStaffNames(db, storeId, userIds);

      return rows.map<ShiftRecord>((r) {
        final m = r as Map<String, dynamic>;
        final uid = m['user_id'] as String;
        final name = nameMap[uid] ?? 'Nhân viên';
        return ShiftRecord.fromMap(m, userName: name);
      }).toList();
    } catch (e, st) {
      debugPrint('[StaffService.getShifts] ERROR: $e\n$st');
      return [];
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // THỐNG KÊ THEO THÁNG
  // ══════════════════════════════════════════════════════════════════════════
  static Future<List<ShiftRecord>> getShiftsForMonth({
    required String storeId,
    String? userId,
    required int year,
    required int month,
  }) async {
    final db = _db;
    if (db == null) return [];
    try {
      final from = DateTime(year, month, 1).toUtc().toIso8601String();
      final nextMonth = month == 12
          ? DateTime(year + 1, 1, 1)
          : DateTime(year, month + 1, 1);
      final to = nextMonth.toUtc().toIso8601String();
      const sel = '*';
      final List<dynamic> rows;
      if (userId != null) {
        rows = await db
            .from('staff_shifts')
            .select(sel)
            .eq('store_id', storeId)
            .eq('user_id', userId)
            .gte('clock_in', from)
            .lt('clock_in', to)
            .order('clock_in', ascending: false);
      } else {
        rows = await db
            .from('staff_shifts')
            .select(sel)
            .eq('store_id', storeId)
            .gte('clock_in', from)
            .lt('clock_in', to)
            .order('clock_in', ascending: false);
      }
      if (rows.isEmpty) return [];

      final userIds = rows.map((r) => r['user_id'] as String).toSet().toList();
      final nameMap = await _resolveStaffNames(db, storeId, userIds);

      return rows.map<ShiftRecord>((r) {
        final m = r as Map<String, dynamic>;
        final uid = m['user_id'] as String;
        final name = nameMap[uid] ?? 'Nhân viên';
        return ShiftRecord.fromMap(m, userName: name);
      }).toList();
    } catch (e) {
      return [];
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // XÁC NHẬN & ĐIỀU CHỈNH CA — AUDIT LOG MINH BẠCH CHO NHÂN VIÊN
  // ══════════════════════════════════════════════════════════════════════════

  /// Kiểm tra vai trò quản lý chấm công thống nhất (hỗ trợ cả "Quản lý nhà hàng", "Quản lý ca"...).
  static bool isAttendanceManagerRole({
    required bool isOwner,
    required String role,
  }) {
    if (isOwner) return true;
    final canonical = canonicalRole(role);
    return canonical == 'owner' || canonical == 'manager';
  }

  static bool _isMissingRpcError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('pgrst202') ||
        s.contains('42883') ||
        s.contains('could not find the function') ||
        s.contains('does not exist');
  }

  static String friendlyShiftError(Object e) {
    final s = e.toString();
    if (s.contains('SHIFT_PAYROLL_LOCKED')) {
      return 'Kỳ lương chứa ca này đã duyệt hoặc đã trả, không thể chỉnh sửa.';
    }
    if (s.contains('SHIFT_MANAGER_ONLY')) {
      return 'Chỉ Chủ quán hoặc Quản lý mới có quyền chỉnh sửa ca làm việc.';
    }
    if (s.contains('SHIFT_REASON_REQUIRED')) {
      return 'Vui lòng nhập lý do điều chỉnh để nhân viên đối chiếu.';
    }
    if (s.contains('SHIFT_NEGATIVE_DURATION')) {
      return 'Tổng thời gian ca sau khi trừ không thể nhỏ hơn 0 phút.';
    }
    if (s.contains('SHIFT_INVALID_RANGE')) {
      return 'Giờ ra ca phải sau giờ vào ca.';
    }
    if (s.contains('SHIFT_TOO_LONG')) {
      return 'Thời lượng ca sau điều chỉnh không được vượt quá 24 giờ.';
    }
    if (s.contains('SHIFT_DELTA_OUT_OF_RANGE')) {
      return 'Mỗi lần chỉ được cộng hoặc trừ tối đa 12 giờ (720 phút).';
    }
    if (s.contains('SHIFT_STAFF_NOT_IN_STORE')) {
      return 'Nhân viên không thuộc cửa hàng này.';
    }
    if (_isMissingRpcError(e)) {
      return 'Hệ thống chưa cập nhật bản DB chỉnh sửa ca (migration 20261213). Vui lòng áp migration trước.';
    }
    return 'Không thể lưu điều chỉnh ca. Vui lòng thử lại.';
  }

  /// Điều chỉnh ca làm việc (cộng/trừ phút, sửa giờ vào/ra, chốt ca hộ, miễn phạt muộn)
  /// và ghi log minh bạch vào `staff_shift_adjustments` để nhân viên xem được.
  static Future<({bool ok, String? error})> adjustShift({
    required String storeId,
    required String shiftId,
    required String reason,
    int deltaMinutes = 0,
    DateTime? newClockIn,
    DateTime? newClockOut,
    bool? waiveLate,
    bool clearForgot = true,
    String? actionType,
    String? actorName,
  }) async {
    final db = _db;
    if (db == null) {
      return (ok: false, error: 'Chưa kết nối máy chủ.');
    }
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty) {
      return (
        ok: false,
        error: 'Vui lòng nhập lý do điều chỉnh để nhân viên đối chiếu.',
      );
    }
    try {
      final params = <String, dynamic>{
        'p_store_id': storeId,
        'p_shift_id': shiftId,
        'p_reason': trimmedReason,
        'p_delta_minutes': deltaMinutes,
        'p_clear_forgot': clearForgot,
      };
      if (newClockIn != null) {
        params['p_new_clock_in'] = newClockIn.toUtc().toIso8601String();
      }
      if (newClockOut != null) {
        params['p_new_clock_out'] = newClockOut.toUtc().toIso8601String();
      }
      if (waiveLate != null) {
        params['p_waive_late'] = waiveLate;
      }
      if (actionType != null && actionType.isNotEmpty) {
        params['p_action_type'] = actionType;
      }
      if (actorName != null && actorName.trim().isNotEmpty) {
        params['p_actor_name'] = actorName.trim();
      }
      await db.rpc('adjust_staff_shift_v1', params: params);
      return (ok: true, error: null);
    } catch (e, st) {
      AppLogger.error(
        'staff_service',
        'Lỗi điều chỉnh ca $shiftId: $e',
        e,
        st,
      );
      debugPrint('[StaffService.adjustShift] Error: $e');
      return (ok: false, error: friendlyShiftError(e));
    }
  }

  /// Tạo ca bù thủ công (khi nhân viên đi làm nhưng quên chấm công) và ghi log minh bạch.
  static Future<({bool ok, String? shiftId, String? error})> createManualShift({
    required String storeId,
    required String userId,
    required DateTime clockIn,
    required DateTime clockOut,
    required String reason,
    String? actorName,
  }) async {
    final db = _db;
    if (db == null) {
      return (ok: false, shiftId: null, error: 'Chưa kết nối máy chủ.');
    }
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty) {
      return (
        ok: false,
        shiftId: null,
        error: 'Vui lòng nhập lý do tạo ca bù để nhân viên đối chiếu.',
      );
    }
    if (!clockOut.isAfter(clockIn)) {
      return (
        ok: false,
        shiftId: null,
        error: 'Giờ ra ca phải sau giờ vào ca.',
      );
    }
    try {
      final res = await db.rpc(
        'create_manual_shift_v1',
        params: {
          'p_store_id': storeId,
          'p_user_id': userId,
          'p_clock_in': clockIn.toUtc().toIso8601String(),
          'p_clock_out': clockOut.toUtc().toIso8601String(),
          'p_reason': trimmedReason,
          if (actorName != null && actorName.trim().isNotEmpty)
            'p_actor_name': actorName.trim(),
        },
      );
      final sid = res is Map ? res['shift_id']?.toString() : null;
      return (ok: true, shiftId: sid, error: null);
    } catch (e, st) {
      AppLogger.error(
        'staff_service',
        'Lỗi tạo ca bù cho $userId: $e',
        e,
        st,
      );
      debugPrint('[StaffService.createManualShift] Error: $e');
      return (ok: false, shiftId: null, error: friendlyShiftError(e));
    }
  }

  /// Lấy danh sách lịch sử điều chỉnh ca làm việc để hiển thị minh bạch cho nhân viên & quản lý.
  static Future<List<ShiftAdjustmentLog>> getShiftAdjustments({
    required String storeId,
    String? shiftId,
    String? userId,
    List<String>? shiftIds,
    int limit = 100,
  }) async {
    final db = _db;
    if (db == null || storeId.isEmpty) return const [];
    if (shiftIds != null && shiftIds.isEmpty) return const [];
    try {
      var query = db
          .from('staff_shift_adjustments')
          .select('*')
          .eq('store_id', storeId);
      if (shiftId != null && shiftId.isNotEmpty) {
        query = query.eq('shift_id', shiftId);
      }
      if (userId != null && userId.isNotEmpty) {
        query = query.eq('user_id', userId);
      }
      if (shiftIds != null && shiftIds.isNotEmpty) {
        query = query.inFilter('shift_id', shiftIds);
      }
      final rows = await query
          .order('created_at', ascending: false)
          .limit(limit);
      return (rows as List)
          .whereType<Map>()
          .map((e) => ShiftAdjustmentLog.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (e) {
      // Nếu DB chưa áp migration bảng staff_shift_adjustments thì trả danh sách rỗng an toàn.
      debugPrint('[StaffService.getShiftAdjustments] $e');
      return const [];
    }
  }

  static Future<bool> approveOt({
    required String shiftId,
    required String otReason,
    required String approvedBy,
    required String storeId,
    String? staffName,
  }) async {
    final db = _db;
    if (db == null) return false;
    try {
      // Ưu tiên RPC mới để ghi đồng thời vào bảng staff_shift_adjustments minh bạch với nhân viên
      try {
        await db.rpc(
          'approve_shift_ot_v1',
          params: {
            'p_store_id': storeId,
            'p_shift_id': shiftId,
            'p_reason': otReason.trim().isEmpty
                ? 'Xác nhận tăng ca (OT)'
                : otReason.trim(),
            'p_actor_name': approvedBy,
          },
        );
        return true;
      } catch (rpcErr) {
        if (!_isMissingRpcError(rpcErr)) rethrow;
      }

      await db
          .from('staff_shifts')
          .update({
            'is_ot_approved': true,
            'ot_reason': otReason,
            'ot_approved_by': approvedBy,
          })
          .eq('id', shiftId);

      try {
        await db.from('app_logs').insert({
          'store_id': storeId,
          'device_id': 'POS_APP',
          'staff_name': approvedBy,
          'level': 'INFO',
          'tag': 'STAFF_SHIFT_AUDIT',
          'message': 'Duyệt Tăng Ca (OT) cho ${staffName ?? "Nhân viên"}',
          'details':
              'Lý do OT: $otReason | Người duyệt: $approvedBy | Shift ID: $shiftId',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}
      return true;
    } catch (e, st) {
      AppLogger.error('staff_service', 'Lỗi duyệt OT ca $shiftId: $e', e, st);
      debugPrint('[StaffService.approveOt] Error: $e');
      return false;
    }
  }

  static Future<bool> overrideShift({
    required String shiftId,
    required String storeId,
    DateTime? newClockOut,
    required String overrideReason,
    required String approvedBy,
    String? staffName,
  }) async {
    final db = _db;
    if (db == null) return false;
    try {
      // Ưu tiên RPC mới để giữ nguyên giờ chấm gốc + ghi log vào staff_shift_adjustments
      try {
        await db.rpc(
          'adjust_staff_shift_v1',
          params: {
            'p_store_id': storeId,
            'p_shift_id': shiftId,
            'p_reason': overrideReason.trim().isEmpty
                ? 'Xác nhận điều chỉnh giờ ra ca thực tế'
                : overrideReason.trim(),
            'p_delta_minutes': 0,
            if (newClockOut != null)
              'p_new_clock_out': newClockOut.toUtc().toIso8601String(),
            'p_clear_forgot': true,
            'p_action_type': 'override_forgot',
            'p_actor_name': approvedBy,
          },
        );
        return true;
      } catch (rpcErr) {
        if (!_isMissingRpcError(rpcErr)) rethrow;
      }

      final Map<String, dynamic> updateData = {
        'is_manager_overridden': true,
        'is_forgot_clockout': false,
        'override_reason': overrideReason,
        'override_by': approvedBy,
      };
      if (newClockOut != null) {
        updateData['clock_out'] = newClockOut.toUtc().toIso8601String();
      }

      await db.from('staff_shifts').update(updateData).eq('id', shiftId);

      try {
        await db.from('app_logs').insert({
          'store_id': storeId,
          'device_id': 'POS_APP',
          'staff_name': approvedBy,
          'level': 'INFO',
          'tag': 'STAFF_SHIFT_AUDIT',
          'message': 'Điều chỉnh ca làm cho ${staffName ?? "Nhân viên"}',
          'details':
              'Lý do điều chỉnh: $overrideReason | Người duyệt: $approvedBy | Shift ID: $shiftId ${newClockOut != null ? "| ClockOut mới: ${newClockOut.toIso8601String()}" : ""}',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        });
      } catch (_) {}
      return true;
    } catch (e, st) {
      AppLogger.error(
        'staff_service',
        'Lỗi điều chỉnh ca quên chốt $shiftId: $e',
        e,
        st,
      );
      debugPrint('[StaffService.overrideShift] Error: $e');
      return false;
    }
  }

  /// Tra cứu tên nhân viên kết hợp 3 bảng: staff_members, store_members (với user_accounts) & user_accounts
  static Future<Map<String, String>> _resolveStaffNames(
    SupabaseClient db,
    String storeId,
    List<String> userIds,
  ) async {
    final Map<String, String> nameMap = {};
    if (userIds.isEmpty) return nameMap;

    // 1. Tìm trong staff_members theo storeId
    try {
      final staffRows = await db
          .from('staff_members')
          .select('id, name')
          .eq('store_id', storeId)
          .inFilter('id', userIds);
      for (final u in staffRows) {
        final id = u['id'] as String?;
        final name = u['name'] as String?;
        if (id != null && name != null && name.trim().isNotEmpty) {
          nameMap[id] = name.trim();
        }
      }
    } catch (e) {
      debugPrint('[StaffService._resolveStaffNames] staff_members err: $e');
    }

    // 2. Tìm trong store_members (kèm user_accounts join) theo storeId
    final missingIds1 = userIds
        .where((id) => !nameMap.containsKey(id))
        .toList();
    if (missingIds1.isNotEmpty) {
      try {
        final storeMemberRows = await db
            .from('store_members')
            .select('user_id, user_accounts(id, display_name, phone)')
            .eq('store_id', storeId)
            .inFilter('user_id', missingIds1);
        for (final m in storeMemberRows) {
          final uid = m['user_id'] as String?;
          final userAcc = m['user_accounts'] as Map<String, dynamic>?;
          if (uid != null && userAcc != null) {
            final dn = userAcc['display_name'] as String?;
            final ph = userAcc['phone'] as String?;
            if (dn != null && dn.trim().isNotEmpty) {
              nameMap[uid] = dn.trim();
            } else if (ph != null && ph.trim().isNotEmpty) {
              nameMap[uid] = 'NV ($ph)';
            }
          }
        }
      } catch (e) {
        debugPrint('[StaffService._resolveStaffNames] store_members err: $e');
      }
    }

    // 3. Tra cứu trực tiếp user_accounts theo ID cho các tài khoản còn thiếu
    final missingIds2 = userIds
        .where((id) => !nameMap.containsKey(id))
        .toList();
    if (missingIds2.isNotEmpty) {
      try {
        final userAccRows = await db
            .from('user_accounts')
            .select('id, display_name, phone')
            .inFilter('id', missingIds2);
        for (final u in userAccRows) {
          final id = u['id'] as String?;
          final dn = u['display_name'] as String?;
          final ph = u['phone'] as String?;
          if (id != null) {
            if (dn != null && dn.trim().isNotEmpty) {
              nameMap[id] = dn.trim();
            } else if (ph != null && ph.trim().isNotEmpty) {
              nameMap[id] = 'NV ($ph)';
            }
          }
        }
      } catch (e) {
        debugPrint('[StaffService._resolveStaffNames] user_accounts err: $e');
      }
    }

    // 4. Đối với các user_id cũ không còn tài khoản: dùng format NV-(4 ký tự cuối UUID) thay vì "Nhân viên"
    for (final uid in userIds) {
      if (!nameMap.containsKey(uid) || nameMap[uid]!.isEmpty) {
        final shortId = uid.length >= 4
            ? uid.substring(uid.length - 4).toUpperCase()
            : uid;
        nameMap[uid] = 'Nhân viên ($shortId)';
      }
    }

    return nameMap;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PHÂN QUYỀN MODULE
  static String canonicalRole(String roleName) {
    final n = roleName.toLowerCase().trim();
    if (n.contains('owner') ||
        n.contains('chủ quán') ||
        n.contains('chu quan') ||
        n == 'chủ' ||
        n == 'chu') {
      return 'owner';
    }
    if (n.contains('manager') ||
        n.contains('quản lý') ||
        n.contains('quan ly') ||
        n == 'ql' ||
        n.contains('quản trị') ||
        n.contains('quan tri') ||
        n.contains('admin')) {
      return 'manager';
    }
    if (n.contains('cashier') ||
        n.contains('thu ngân') ||
        n.contains('thu ngan') ||
        n == 'tn' ||
        n.contains('quầy') ||
        n.contains('quay') ||
        n.contains('bán hàng') ||
        n.contains('ban hang')) {
      return 'cashier';
    }
    if (n.contains('waiter') ||
        n.contains('waitress') ||
        n.contains('phục vụ') ||
        n.contains('phuc vu') ||
        n == 'pv' ||
        n.contains('chạy bàn') ||
        n.contains('chay ban')) {
      return 'waiter';
    }
    if (n.contains('kitchen') ||
        n.contains('bếp') ||
        n.contains('bep') ||
        n.contains('đầu bếp') ||
        n.contains('dau bep') ||
        n.contains('chef') ||
        n.contains('cook')) {
      return 'kitchen';
    }
    if (n.contains('stock') ||
        n.contains('kho')) {
      return 'stock';
    }
    return n;
  }

  // ══════════════════════════════════════════════════════════════════════════
  static List<String> _parseModules(dynamic raw) {
    if (raw == null) return [];
    if (raw is List) return raw.map((e) => e.toString()).toList();
    final str = raw.toString().trim();
    if (str.isEmpty) return [];
    try {
      final decoded = jsonDecode(str);
      if (decoded is List) return decoded.map((e) => e.toString()).toList();
    } catch (_) {}
    // Fallback parse chuỗi dạng [ban,kitchen,kay_ops] hoặc ban,kitchen
    final cleaned = str
        .replaceAll('[', '')
        .replaceAll(']', '')
        .replaceAll('"', '')
        .replaceAll("'", '');
    return cleaned
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static Future<List<String>> getModulePermissions(
    String storeId,
    String role, {
    String? userId,
  }) async {
    final db = _db;
    final canonical = canonicalRole(role);
    if (db == null) return List<String>.from(kDefaultPerms[canonical] ?? []);
    try {
      try {
        db.rest.headers['x-store-id'] = storeId;
      } catch (_) {}

      // 1. ƯU TIÊN SỐ 1: Đọc mảng modules trực tiếp từ store_roles mà Quản lý / Chủ quán đã thiết lập
      try {
        final roleRows = await db
            .from('store_roles')
            .select('name, modules')
            .eq('store_id', storeId);
        if (roleRows.isNotEmpty) {
          for (final row in roleRows) {
            final rName = (row['name'] as String?)?.trim() ?? '';
            final rCanon = canonicalRole(rName);
            if (rName == role ||
                rCanon == canonical ||
                rName.toLowerCase() == role.toLowerCase()) {
              if (row['modules'] != null) {
                final mods = _parseModules(row['modules']);
                if (mods.isNotEmpty) return mods;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[StaffService] store_roles perms query error: $e');
      }

      // 2. ƯU TIÊN SỐ 2: Đọc mảng modules cá nhân nếu có gán riêng
      if (userId != null && userId.isNotEmpty) {
        try {
          final staffRow = await db
              .from('staff_members')
              .select('modules')
              .eq('store_id', storeId)
              .eq('id', userId)
              .maybeSingle();
          if (staffRow != null && staffRow['modules'] != null) {
            final mods = _parseModules(staffRow['modules']);
            if (mods.isNotEmpty) return mods;
          }
        } catch (_) {}
      }

      // 3. Fallback: app_settings perm_role (hệ thống cũ)
      try {
        final resRows = await db
            .from('app_settings')
            .select('value')
            .eq('store_id', storeId)
            .inFilter('key', ['perm_$role', 'perm_$canonical']);
        if (resRows.isNotEmpty) {
          for (final res in resRows) {
            if (res['value'] != null) {
              final mods = _parseModules(res['value']);
              if (mods.isNotEmpty) return mods;
            }
          }
        }
      } catch (_) {}

      // 4. Fallback cuối cùng: kDefaultPerms (hardcoded)
      return List<String>.from(kDefaultPerms[canonical] ?? []);
    } catch (e) {
      debugPrint('[StaffService] getModulePermissions error: $e');
      return List<String>.from(kDefaultPerms[canonical] ?? []);
    }
  }

  /// Gán phân quyền Module & Hành động TRỰC TIẾP cho từng Nhân viên (Direct Per-User Permissions)
  static Future<void> saveDirectPermissions({
    required String storeId,
    required String userId,
    required List<String> modules,
    List<String>? actions,
    required String changedByUserId,
  }) async {
    final db = _db;
    if (db == null) return;

    final modulesJson = jsonEncode(modules);
    final actionsJson = actions != null ? jsonEncode(actions) : null;

    // 1. Cập nhật trực tiếp vào staff_members
    try {
      final updateData = <String, dynamic>{
        'modules': modulesJson,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      };
      if (actionsJson != null) updateData['actions'] = actionsJson;

      await db
          .from('staff_members')
          .update(updateData)
          .eq('store_id', storeId)
          .eq('id', userId);
    } catch (e) {
      debugPrint(
        '[StaffService] saveDirectPermissions staff_members error: $e',
      );
    }

    // 2. Cập nhật trực tiếp vào store_members
    try {
      final updateData = <String, dynamic>{'modules': modulesJson};
      if (actionsJson != null) updateData['actions'] = actionsJson;

      await db
          .from('store_members')
          .update(updateData)
          .eq('store_id', storeId)
          .eq('user_id', userId);
    } catch (e) {
      debugPrint(
        '[StaffService] saveDirectPermissions store_members error: $e',
      );
    }

    // 3. Ghi vết Audit Log
    AppLogger.logUserAction(
      tag: 'staff',
      action:
          'Gán trực tiếp phân quyền module cho nhân viên (${modules.length} modules)',
      details: {
        'target_user_id': userId,
        'by_user_id': changedByUserId,
        'modules': modules,
        'actions': actions,
      },
    );

    // 4. Phát lệnh Realtime Sync về thiết bị nhân viên
    unawaited(
      StaffSyncService.broadcastRoleChanged(
        storeId: storeId,
        targetUserId: userId,
        newRole: 'custom',
      ),
    );
    unawaited(
      StaffSyncService.broadcastPermsChanged(storeId: storeId, role: 'all'),
    );
  }

  static Future<void> setModulePermissions({
    required String storeId,
    required String role,
    required List<String> modules,
    required String changedByUserId,
  }) async {
    final db = _db;
    if (db == null) return;

    // ‼️ BUG FIX: Trước đây ghi vào app_settings (hệ thống cũ) — nay ghi vào store_roles.modules
    // Chẹy 2 việc: (1) update store_roles.modules, (2) upsert app_settings làm backup
    try {
      // 1. Cập nhật store_roles.modules (nguồn chính xác — getModulePermissions đọc từ đây)
      await db
          .from('store_roles')
          .update({'modules': jsonEncode(modules)})
          .eq('store_id', storeId)
          .eq('name', role);
    } catch (e) {
      debugPrint(
        '[StaffService] setModulePermissions store_roles update error: $e',
      );
    }
    try {
      // 2. Backup vào app_settings (tương thích ngược — có thể bỏ sau này)
      await db.from('app_settings').upsert({
        'store_id': storeId,
        'key': 'perm_$role',
        'value': jsonEncode(modules),
      }, onConflict: 'store_id,key');
    } catch (_) {} // silent — đây chỉ là backup

    await _logPermChange(
      storeId: storeId,
      byUser: changedByUserId,
      action: 'perm_change',
      detail: {'role': role, 'modules': modules},
    );
    // Real-time: notify tất cả nhân viên có role này
    unawaited(
      StaffSyncService.broadcastPermsChanged(storeId: storeId, role: role),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PHÂN QUYỀN HÀNH ĐỘNG (Action-level) — lưu vào app_settings
  // ══════════════════════════════════════════════════════════════════════════

  /// Lấy danh sách action được phép của một role.
  /// Fallback: kDefaultActionPerms nếu chưa cấu hình.
  static Future<Set<String>> getActionPermissions(
    String storeId,
    String role,
  ) async {
    final canonical = canonicalRole(role);
    if (canonical == 'owner' || canonical == 'manager') {
      return Set<String>.from(kAllActions);
    }
    final db = _db;
    if (db == null) {
      return guessDefaultPermsForRole(role); // offline fallback
    }
    try {
      final res = await db
          .from('app_settings')
          .select('value')
          .eq('store_id', storeId)
          .eq('key', 'action_perms_$role')
          .maybeSingle();
      // Màn "Hành động nhạy cảm" phải hiện ĐÚNG quyền thực tế: quyền đã lưu + quyền suy
      // từ module của vai trò − quyền đã tắt (trước đây chỉ hiện phần đã lưu → công tắc
      // "tắt" nhưng nhân viên vẫn có quyền nhờ module).
      final modules = await getModulePermissions(storeId, role);
      final derived = deriveActionPermsFromModules(modules, roleName: role);
      final denied = await _loadDeniedActions(
          db, storeId, roleSettingKeys(role, const []));
      if (res != null) {
        final decoded = jsonDecode(res['value'] as String) as List;
        final perms = decoded.cast<String>().toSet();
        if (canonical == 'cashier' && !perms.contains('pos.checkout') &&
            !denied.contains('pos.checkout')) {
          perms.add('pos.checkout');
          unawaited(
            setActionPermissions(storeId: storeId, role: role, actions: perms),
          );
        }
        return applyActionDeny(perms.union(derived), denied);
      }
      if (derived.isNotEmpty) return applyActionDeny(derived, denied);
    } catch (e) {
      debugPrint('[StaffService] getActionPermissions error: $e');
    }
    // Fallback: guess từ tên vai trò (tiếng Việt) thay vì canonical key
    return guessDefaultPermsForRole(role);
  }

  /// Đoán action permissions mặc định từ tên vai trò tiếng Việt phổ biến.
  /// Dùng khi role mới được tạo — auto-seed để NV có quyền hành động hợp lý ngay.
  static Set<String> guessDefaultPermsForRole(String roleName) {
    final n = roleName.toLowerCase().trim();
    // Thu ngân / Cashier
    if (n.contains('thu ngân') || n.contains('cashier') || n.contains('quầy')) {
      return Set<String>.from(kDefaultActionPerms['cashier'] ?? []);
    }
    // Quản lý / Manager
    if (n.contains('quản lý') ||
        n.contains('manager') ||
        n.contains('trưởng') ||
        n.contains('giám sát')) {
      return Set<String>.from(kDefaultActionPerms['manager'] ?? []);
    }
    // Kho / Stock
    if (n.contains('kho') || n.contains('stock') || n.contains('tồn kho')) {
      return Set<String>.from(kDefaultActionPerms['stock'] ?? []);
    }
    // Bếp / Kitchen
    if (n.contains('bếp') ||
        n.contains('kitchen') ||
        n.contains('đầu bếp') ||
        n.contains('nấu')) {
      return Set<String>.from(kDefaultActionPerms['kitchen'] ?? []);
    }
    // Mặc định: không có quyền đặc biệt (phục vụ, bảo vệ, giao hàng...)
    return <String>{};
  }

  /// Lưu danh sách action permissions cho một role.
  /// [changedByUserId] mặc định là 'system' khi auto-seed lúc tạo role.
  static Future<void> setActionPermissions({
    required String storeId,
    required String role,
    required Set<String> actions,
    String changedByUserId = 'system',
      Set<String>? denied
  }) async {
    final db = _db;
    if (db == null || role == 'owner') return; // owner không thể bị giới hạn

    try {
      await db.from('app_settings').upsert({
        'store_id': storeId,
        'key': 'action_perms_$role',
        'value': jsonEncode(actions.toList()),
      }, onConflict: 'store_id,key');
      if (denied != null) {
        await db.from('app_settings').upsert({
          'store_id': storeId,
          'key': deniedActionsKey(role),
          'value': jsonEncode(denied.toList())
        }, onConflict: 'store_id,key');
      }
    } catch (e) {
      debugPrint('[StaffService] setActionPermissions error: $e');
      if (denied != null) rethrow; // lưu từ màn Phân quyền: phải báo lỗi thật
    }

    await _logPermChange(
      storeId: storeId,
      byUser: changedByUserId,
      action: 'action_perm_change',
      detail: {'role': role, 'actions': actions.toList()},
    );
    // Real-time sync
    unawaited(
      StaffSyncService.broadcastPermsChanged(storeId: storeId, role: role),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LỊCH SỬ QUYỀN
  // ══════════════════════════════════════════════════════════════════════════
  static Future<List<PermLog>> getPermLogs(String storeId) async {
    final db = _db;
    if (db == null) return [];
    try {
      final rows = await db
          .from('staff_perm_logs')
          .select(
            'id, action, detail, created_at, by_user, target_user, user_accounts!by_user(display_name)',
          )
          .eq('store_id', storeId)
          .order('created_at', ascending: false)
          .limit(30);
      return rows.map<PermLog>((r) {
        final byUser = r['user_accounts'] as Map<String, dynamic>?;
        return PermLog(
          id: r['id'] as String,
          action: r['action'] as String? ?? '',
          detail: r['detail'] as String? ?? '{}',
          createdAt: DateTime.parse(r['created_at'] as String),
          byUserName: byUser?['display_name'] as String? ?? '',
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  // ── Private helpers ────────────────────────────────────────────────────────
  static Future<void> _logPermChange({
    required String storeId,
    required String byUser,
    String? targetUser,
    required String action,
    required Map<String, dynamic> detail,
  }) async {
    try {
      await _db?.from('staff_perm_logs').insert({
        'store_id': storeId,
        'by_user': byUser,
        'target_user': targetUser,
        'action': action,
        'detail': jsonEncode(detail),
      });
      AppLogger.logUserAction(
        tag: 'staff',
        action: 'Thay đổi phân quyền nhân viên [$action]',
        details: {'by_user': byUser, 'target_user': targetUser, ...detail},
      );
    } catch (_) {}
  }

  static String _defaultJobDesc(String role) {
    switch (role) {
      case 'manager':
        return 'Quản lý quán, hỗ trợ chủ quán điều hành và xử lý vấn đề phát sinh.';
      case 'cashier':
        return 'Tiếp nhận đơn hàng, thanh toán và chăm sóc khách hàng tại quầy.';
      case 'waiter':
        return 'Phục vụ tại bàn, ghi nhận order và mang đồ uống/thức ăn cho khách.';
      case 'kitchen':
        return 'Chuẩn bị và chế biến đồ uống/thức ăn theo phiếu bếp.';
      case 'stock':
        return 'Quản lý tồn kho, nhập hàng và kiểm tra nguyên liệu.';
      default:
        return '';
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STORE ROLES CRUD
// ─────────────────────────────────────────────────────────────────────────────
extension StoreRolesService on StaffService {
  // placeholder — see static methods below
}

class StoreRoleService {
  static SupabaseClient? get _db {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  // ── Lấy danh sách role của quán ──────────────────────────────────────────
  static Future<List<StoreRole>> getRoles(String storeId) async {
    final db = _db;
    if (db == null) return [];
    try {
      try {
        db.rest.headers['x-store-id'] = storeId;
      } catch (_) {}
      final rows = await db
          .from('store_roles')
          .select()
          .eq('store_id', storeId)
          .order('sort_order')
          .order('created_at');
      return rows.map<StoreRole>((r) => StoreRole.fromMap(r)).toList();
    } catch (e) {
      debugPrint('[StoreRoleService] getRoles error: $e');
      return [];
    }
  }

  // ── Tạo role mới ─────────────────────────────────────────────────────────
  static Future<StoreRole?> createRole({
    required String storeId,
    required String name,
    required String icon,
    required String color,
    required List<String> modules,
  }) async {
    final db = _db;
    if (db == null) return null;
    try {
      final res = await db
          .from('store_roles')
          .insert({
            'store_id': storeId,
            'name': name.trim(),
            'icon': icon,
            'color': color,
            'modules': jsonEncode(modules),
          })
          .select()
          .single();
      final role = StoreRole.fromMap(res);

      // 🔑 Auto-seed action permissions với defaults phù hợp tên vai trò.
      // Đảm bảo NV được gán role này có quyền hành động hợp lý ngay khi tạo,
      // không cần chủ quán phải vào Phân quyền → Hành động nhạy cảm → Lưu thủ công.
      unawaited(
        StaffService.setActionPermissions(
          storeId: storeId,
          role: role.name,
          actions: StaffService.guessDefaultPermsForRole(role.name),
        ),
      );

      return role;
    } on PostgrestException catch (e) {
      if (e.code == '23505') throw Exception('Tên vai trò "$name" đã tồn tại');
      rethrow;
    }
  }

  // ── Cập nhật role ────────────────────────────────────────────────────────
  static Future<void> updateRole({
    required String roleId,
    String? name,
    String? icon,
    String? color,
    List<String>? modules,
  }) async {
    final db = _db;
    if (db == null) return;
    final data = <String, dynamic>{};
    if (name != null) data['name'] = name.trim();
    if (icon != null) data['icon'] = icon;
    if (color != null) data['color'] = color;
    if (modules != null) data['modules'] = jsonEncode(modules);
    if (data.isEmpty) return;

    String? roleName;
    String? storeId;
    try {
      final roleRow = await db
          .from('store_roles')
          .select('name, store_id')
          .eq('id', roleId)
          .maybeSingle();
      if (roleRow != null) {
        roleName = roleRow['name'] as String?;
        storeId = roleRow['store_id'] as String?;
      }
    } catch (_) {}

    await db.from('store_roles').update(data).eq('id', roleId);

    final targetRole = name?.trim() ?? roleName;
    if (targetRole != null && storeId != null) {
      // 🔑 Cascading: Cập nhật danh sách modules mới sang TẤT CẢ nhân viên thuộc vai trò này
      if (modules != null) {
        final modulesJson = jsonEncode(modules);
        try {
          await db
              .from('staff_members')
              .update({
                'modules': modulesJson,
                'updated_at': DateTime.now().millisecondsSinceEpoch,
              })
              .eq('store_id', storeId)
              .eq('role', targetRole);
        } catch (e) {
          debugPrint(
            '[StoreRoleService] updateRole staff_members modules sync error: $e',
          );
        }
        try {
          await db
              .from('store_members')
              .update({'modules': modulesJson})
              .eq('store_id', storeId)
              .eq('role', targetRole);
        } catch (_) {}
      }

      // Đồng bộ đổi tên vai trò sang cả 2 bảng staff_members và store_members
      if (name != null && roleName != null && roleName != name.trim()) {
        final newName = name.trim();
        try {
          await db
              .from('staff_members')
              .update({
                'role': newName,
                'updated_at': DateTime.now().millisecondsSinceEpoch,
              })
              .eq('store_id', storeId)
              .eq('role', roleName);
        } catch (_) {}
        try {
          await db
              .from('store_members')
              .update({'role': newName})
              .eq('store_id', storeId)
              .eq('role', roleName);
        } catch (_) {}
      }
    }
  }

  /// Vai trò nhận nhân viên khi xoá một vai trò: vai trò đầu tiên KHÔNG phải Chủ quán/Quản lý
  /// (tránh vô tình nâng quyền). null = không có vai trò an toàn.
  static String? pickFallbackRole(List<String> remainingRoleNames) {
    for (final n in remainingRoleNames) {
      final c = StaffService.canonicalRole(n);
      if (c != 'owner' && c != 'manager') return n;
    }
    return null;
  }

  // ── Xoá role — chuyển NV sang vai trò thường đầu tiên còn lại ───────────
  static Future<void> deleteRole({
    required String roleId,
    required String storeId,
    required String roleName,
  }) async {
    final db = _db;
    if (db == null) return;

    final others = await db
        .from('store_roles')
        .select('name')
        .eq('store_id', storeId)
        .neq('id', roleId)
        .order('sort_order');
    final otherNames = [
      for (final r in others) (r['name'] as String?)?.trim() ?? ''
    ]..removeWhere((n) => n.isEmpty);
    final fallbackRole = pickFallbackRole(otherNames);
    if (fallbackRole == null) {
      throw Exception(
          'Không còn vai trò thường để chuyển nhân viên sang — hãy đổi vai trò cho từng nhân viên trước khi xoá.');
    }

    // Tài khoản vai trò chuẩn lưu MÃ ("waiter", "cashier"…) chứ không lưu tên → chuyển cả theo mã,
    // trừ khi còn vai trò khác cùng loại (khi đó không biết nhân viên thuộc vai trò nào).
    final roleKeys = <String>{roleName};
    final code = StaffService.canonicalRole(roleName);
    if (code != roleName.toLowerCase().trim() &&
        !otherNames.any((n) => StaffService.canonicalRole(n) == code)) {
      roleKeys.add(code);
    }

    // Lỗi phải báo ra (trước đây nuốt lỗi → xoá vai trò mà nhân viên vẫn mang vai trò cũ).
      await db
          .from('staff_members')
          .update({
            'role': fallbackRole,
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          })
          .eq('store_id', storeId)
          .inFilter('role', roleKeys.toList());
      await db
          .from('store_members')
          .update({'role': fallbackRole})
          .eq('store_id', storeId)
          .eq('is_owner', false)
        .inFilter('role', roleKeys.toList());

    // Xoá role
    await db.from('store_roles').delete().eq('id', roleId);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// DATA CLASSES
// ─────────────────────────────────────────────────────────────────────────────
class StaffMember {
  final String userId;
  final String name;
  final String phone;
  final String role;
  final bool isOwner;
  final double hourlyRate;
  final double baseSalary;
  final String jobDesc;
  final String? startDate;
  final bool isClockedIn;
  final String? shiftConfigId; // Ca làm việc được assign

  const StaffMember({
    required this.userId,
    required this.name,
    required this.phone,
    required this.role,
    required this.isOwner,
    required this.hourlyRate,
    required this.baseSalary,
    required this.jobDesc,
    this.startDate,
    required this.isClockedIn,
    this.shiftConfigId,
  });
}

class ShiftRecord {
  final String id;
  final String userId;
  final String userName;
  final DateTime clockIn;
  final DateTime? clockOut;
  final DateTime? originalClockIn;
  final DateTime? originalClockOut;
  final int timeAdjustmentMinutes;
  final bool lateWaived;
  final DateTime? lastAdjustedAt;
  final String? lastAdjustedByName;
  final String? lastAdjustmentReason;
  final String source;
  final String note;
  final String? photoUrl; // ảnh vào ca
  final double? latitude;
  final double? longitude;
  final String? address; // địa chỉ văn bản
  final String? driveFileId;
  final bool isOtApproved;
  final String? otReason;
  final String? otApprovedBy;
  final bool isForgotClockout;
  final DateTime? autoClosedAt;
  final bool isManagerOverridden;
  final String? overrideReason;
  final String? overrideBy;
  final bool isLate;
  final int lateMinutes;

  Duration get duration {
    final raw = (clockOut ?? DateTime.now()).difference(clockIn);
    // ‼️ FIX: guard âm khi server time lệch local — duration không bao giờ < 0
    return raw.isNegative ? Duration.zero : raw;
  }

  String get durationStr {
    final h = duration.inHours;
    final m = duration.inMinutes % 60;
    return h > 0 ? '${h}h${m.toString().padLeft(2, '0')}' : '${m}p';
  }

  /// Thời lượng tính lương (phút) = thời lượng thực tế + phút quản lý cộng/trừ.
  /// Ca đang mở quá 14h (treo quên chốt) trả 0 để không cộng vô hạn.
  int billableMinutesAt([DateTime? now]) {
    final end = clockOut ?? (now ?? DateTime.now());
    final raw = end.difference(clockIn);
    if (isOpen && raw.inHours >= 14) return 0;
    final rawMins = raw.isNegative ? 0 : raw.inMinutes;
    return (rawMins + timeAdjustmentMinutes).clamp(0, 24 * 60);
  }

  int get billableMinutes => billableMinutesAt();

  Duration get billableDuration => Duration(minutes: billableMinutes);

  String get billableDurationStr {
    final mins = billableMinutes;
    final h = mins ~/ 60;
    final m = mins % 60;
    return h > 0 ? '${h}h${m.toString().padLeft(2, '0')}' : '${m}p';
  }

  bool get hasAdjustment =>
      timeAdjustmentMinutes != 0 ||
      isManagerOverridden ||
      originalClockIn != null ||
      originalClockOut != null ||
      lateWaived ||
      (lastAdjustmentReason != null && lastAdjustmentReason!.trim().isNotEmpty);

  String get adjustmentMinutesLabel =>
      formatMinutesDelta(timeAdjustmentMinutes);

  static String formatMinutesDelta(int deltaMinutes) {
    if (deltaMinutes == 0) return '0p';
    final sign = deltaMinutes > 0 ? '+' : '-';
    final abs = deltaMinutes.abs();
    final h = abs ~/ 60;
    final m = abs % 60;
    if (h > 0 && m > 0) return '$sign${h}h${m.toString().padLeft(2, '0')}p';
    if (h > 0) return '$sign${h}h';
    return '$sign${m}p';
  }

  bool get isOpen => clockOut == null;

  /// Ca bị hệ thống tự động cắt do quá khung ca / quá 14h
  bool get isAutoClosed => autoClosedAt != null;

  /// Ca đang mở nhưng đã quá hạn (>= 14 tiếng) — không cộng giờ vô hạn
  bool get isStaleOpen => isOpen && duration.inHours >= 14;

  /// Phát hiện ca quên chốt (>= 14 tiếng, hoặc đã tự cắt, và chưa được quản lý điều chỉnh)
  bool get checkIsForgotClockout {
    if (isManagerOverridden) return false;
    if (isForgotClockout || autoClosedAt != null) return true;
    return duration.inHours >= 14;
  }

  const ShiftRecord({
    required this.id,
    required this.userId,
    required this.userName,
    required this.clockIn,
    this.clockOut,
    this.originalClockIn,
    this.originalClockOut,
    this.timeAdjustmentMinutes = 0,
    this.lateWaived = false,
    this.lastAdjustedAt,
    this.lastAdjustedByName,
    this.lastAdjustmentReason,
    required this.source,
    required this.note,
    this.photoUrl,
    this.latitude,
    this.longitude,
    this.address,
    this.driveFileId,
    this.isOtApproved = false,
    this.otReason,
    this.otApprovedBy,
    this.isForgotClockout = false,
    this.autoClosedAt,
    this.isManagerOverridden = false,
    this.overrideReason,
    this.overrideBy,
    this.isLate = false,
    this.lateMinutes = 0,
  });

  factory ShiftRecord.fromMap(
    Map<String, dynamic> r, {
    required String userName,
  }) {
    return ShiftRecord(
      id: r['id'] as String,
      userId: r['user_id'] as String? ?? '',
      userName: userName,
      clockIn: DateTime.parse(r['clock_in'] as String).toLocal(),
      clockOut: r['clock_out'] != null
          ? DateTime.parse(r['clock_out'] as String).toLocal()
          : null,
      originalClockIn: r['original_clock_in'] != null
          ? DateTime.tryParse(r['original_clock_in'].toString())?.toLocal()
          : null,
      originalClockOut: r['original_clock_out'] != null
          ? DateTime.tryParse(r['original_clock_out'].toString())?.toLocal()
          : null,
      timeAdjustmentMinutes:
          (r['time_adjustment_minutes'] as num?)?.toInt() ?? 0,
      lateWaived: (r['late_waived'] as bool?) ?? false,
      lastAdjustedAt: r['last_adjusted_at'] != null
          ? DateTime.tryParse(r['last_adjusted_at'].toString())?.toLocal()
          : null,
      lastAdjustedByName: r['last_adjusted_by_name'] as String?,
      lastAdjustmentReason: r['last_adjustment_reason'] as String?,
      source: (r['source'] as String?) ?? 'manual',
      note: (r['note'] as String?) ?? '',
      photoUrl: r['photo_url'] as String?,
      address: r['address'] as String?,
      latitude: (r['latitude'] as num?)?.toDouble(),
      longitude: (r['longitude'] as num?)?.toDouble(),
      driveFileId: r['drive_file_id'] as String?,
      isOtApproved: (r['is_ot_approved'] as bool?) ?? false,
      otReason: r['ot_reason'] as String?,
      otApprovedBy: r['ot_approved_by'] as String?,
      isForgotClockout: (r['is_forgot_clockout'] as bool?) ?? false,
      autoClosedAt: r['auto_closed_at'] != null
          ? DateTime.tryParse(r['auto_closed_at'].toString())?.toLocal()
          : null,
      isManagerOverridden: (r['is_manager_overridden'] as bool?) ?? false,
      overrideReason: r['override_reason'] as String?,
      overrideBy: r['override_by'] as String?,
      isLate: (r['is_late'] as bool?) ?? false,
      lateMinutes: (r['late_minutes'] as num?)?.toInt() ?? 0,
    );
  }

  ShiftRecord copyWith({
    DateTime? clockIn,
    DateTime? clockOut,
    DateTime? originalClockIn,
    DateTime? originalClockOut,
    int? timeAdjustmentMinutes,
    bool? lateWaived,
    DateTime? lastAdjustedAt,
    String? lastAdjustedByName,
    String? lastAdjustmentReason,
    bool? isOtApproved,
    String? otReason,
    String? otApprovedBy,
    bool? isForgotClockout,
    DateTime? autoClosedAt,
    bool? isManagerOverridden,
    String? overrideReason,
    String? overrideBy,
    bool? isLate,
    int? lateMinutes,
  }) {
    return ShiftRecord(
      id: id,
      userId: userId,
      userName: userName,
      clockIn: clockIn ?? this.clockIn,
      clockOut: clockOut ?? this.clockOut,
      originalClockIn: originalClockIn ?? this.originalClockIn,
      originalClockOut: originalClockOut ?? this.originalClockOut,
      timeAdjustmentMinutes:
          timeAdjustmentMinutes ?? this.timeAdjustmentMinutes,
      lateWaived: lateWaived ?? this.lateWaived,
      lastAdjustedAt: lastAdjustedAt ?? this.lastAdjustedAt,
      lastAdjustedByName: lastAdjustedByName ?? this.lastAdjustedByName,
      lastAdjustmentReason: lastAdjustmentReason ?? this.lastAdjustmentReason,
      source: source,
      note: note,
      photoUrl: photoUrl,
      latitude: latitude,
      longitude: longitude,
      address: address,
      driveFileId: driveFileId,
      isOtApproved: isOtApproved ?? this.isOtApproved,
      otReason: otReason ?? this.otReason,
      otApprovedBy: otApprovedBy ?? this.otApprovedBy,
      isForgotClockout: isForgotClockout ?? this.isForgotClockout,
      autoClosedAt: autoClosedAt ?? this.autoClosedAt,
      isManagerOverridden: isManagerOverridden ?? this.isManagerOverridden,
      overrideReason: overrideReason ?? this.overrideReason,
      overrideBy: overrideBy ?? this.overrideBy,
      isLate: isLate ?? this.isLate,
      lateMinutes: lateMinutes ?? this.lateMinutes,
    );
  }
}

/// Bản ghi nhật ký điều chỉnh ca làm việc — hiển thị minh bạch cho nhân viên & quản lý.
class ShiftAdjustmentLog {
  final String id;
  final String storeId;
  final String shiftId;
  final String userId;
  final String actionType;
  final int deltaMinutes;
  final DateTime? oldClockIn;
  final DateTime? oldClockOut;
  final DateTime? newClockIn;
  final DateTime? newClockOut;
  final String reason;
  final String? adjustedBy;
  final String adjustedByName;
  final DateTime createdAt;

  const ShiftAdjustmentLog({
    required this.id,
    required this.storeId,
    required this.shiftId,
    required this.userId,
    required this.actionType,
    required this.deltaMinutes,
    this.oldClockIn,
    this.oldClockOut,
    this.newClockIn,
    this.newClockOut,
    required this.reason,
    this.adjustedBy,
    required this.adjustedByName,
    required this.createdAt,
  });

  factory ShiftAdjustmentLog.fromMap(Map<String, dynamic> m) =>
      ShiftAdjustmentLog(
        id: m['id']?.toString() ?? '',
        storeId: m['store_id']?.toString() ?? '',
        shiftId: m['shift_id']?.toString() ?? '',
        userId: m['user_id']?.toString() ?? '',
        actionType: m['action_type']?.toString() ?? 'edit_clock_time',
        deltaMinutes: (m['delta_minutes'] as num?)?.toInt() ?? 0,
        oldClockIn: m['old_clock_in'] != null
            ? DateTime.tryParse(m['old_clock_in'].toString())?.toLocal()
            : null,
        oldClockOut: m['old_clock_out'] != null
            ? DateTime.tryParse(m['old_clock_out'].toString())?.toLocal()
            : null,
        newClockIn: m['new_clock_in'] != null
            ? DateTime.tryParse(m['new_clock_in'].toString())?.toLocal()
            : null,
        newClockOut: m['new_clock_out'] != null
            ? DateTime.tryParse(m['new_clock_out'].toString())?.toLocal()
            : null,
        reason: m['reason']?.toString() ?? '',
        adjustedBy: m['adjusted_by']?.toString(),
        adjustedByName: m['adjusted_by_name']?.toString() ?? 'Quản lý',
        createdAt: m['created_at'] != null
            ? (DateTime.tryParse(m['created_at'].toString())?.toLocal() ??
                  DateTime.now())
            : DateTime.now(),
      );

  String get actionLabel {
    switch (actionType) {
      case 'add_remove_minutes':
        return deltaMinutes >= 0
            ? 'Cộng ${ShiftRecord.formatMinutesDelta(deltaMinutes)}'
            : 'Trừ ${ShiftRecord.formatMinutesDelta(deltaMinutes)}';
      case 'edit_clock_time':
        return 'Sửa giờ vào/ra ca';
      case 'close_shift_manual':
        return 'Chốt ca hộ';
      case 'override_forgot':
        return 'Xác nhận ca quên chốt';
      case 'approve_ot':
        return 'Duyệt tăng ca (OT)';
      case 'waive_late':
        return 'Miễn phạt đi muộn';
      case 'create_manual_shift':
        return 'Tạo ca bù';
      case 'reassign_shift':
        return 'Gán lại nhân viên';
      default:
        return 'Điều chỉnh ca';
    }
  }
}

class AddStaffResult {
  final bool isSuccess;
  final String? userId;
  final String? userName;
  final String? errorMessage;

  const AddStaffResult._({
    required this.isSuccess,
    this.userId,
    this.userName,
    this.errorMessage,
  });
  factory AddStaffResult.success({
    required String userId,
    required String userName,
  }) => AddStaffResult._(isSuccess: true, userId: userId, userName: userName);
  factory AddStaffResult.error(String msg) =>
      AddStaffResult._(isSuccess: false, errorMessage: msg);
}

class PermLog {
  final String id;
  final String action;
  final String detail;
  final DateTime createdAt;
  final String byUserName;

  const PermLog({
    required this.id,
    required this.action,
    required this.detail,
    required this.createdAt,
    required this.byUserName,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// StoreRole — vai trò tùy chỉnh của quán
// ─────────────────────────────────────────────────────────────────────────────
class StoreRole {
  final String id;
  final String storeId;
  final String name;
  final String icon; // tên Material icon
  final String color; // hex string '#RRGGBB'
  final List<String> modules; // ['pos','ban',...]

  const StoreRole({
    required this.id,
    required this.storeId,
    required this.name,
    required this.icon,
    required this.color,
    required this.modules,
  });

  factory StoreRole.fromMap(Map<String, dynamic> m) {
    return StoreRole(
      id: m['id'] as String,
      storeId: m['store_id'] as String,
      name: m['name'] as String,
      icon: m['icon'] as String? ?? 'badge',
      color: m['color'] as String? ?? '#1C2151',
      modules: StaffService._parseModules(m['modules']),
    );
  }

  /// Chuyển hex '#RRGGBB' → Color
  Color get colorValue {
    try {
      final hex = color.replaceAll('#', '');
      return Color(int.parse('FF$hex', radix: 16));
    } catch (_) {
      return const Color(0xFF1C2151);
    }
  }

  /// Mã vai trò chuẩn hệ thống (manager, cashier, waiter, kitchen, stock, owner, hoặc tên tùy chỉnh)
  String get canonicalRole => StaffService.canonicalRole(name);

  /// Kiểm tra vai trò này có phải là vai trò chuẩn của hệ thống hay không
  bool get isStandardRole =>
      ['manager', 'cashier', 'waiter', 'kitchen', 'stock'].contains(canonicalRole);

  /// Kiểm tra có phải là vai trò Chủ quán (owner) hay không
  bool get isOwnerRole => canonicalRole == 'owner';

  StoreRole copyWith({
    String? name,
    String? icon,
    String? color,
    List<String>? modules,
  }) => StoreRole(
    id: id,
    storeId: storeId,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    color: color ?? this.color,
    modules: modules ?? this.modules,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// SHIFT CONFIG — Ca làm việc theo giờ
// ─────────────────────────────────────────────────────────────────────────────
class ShiftConfig {
  final String id;
  final String storeId;
  final String name;
  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final String color;
  final int sortOrder;
  final bool isActive;

  const ShiftConfig({
    required this.id,
    required this.storeId,
    required this.name,
    required this.startHour,
    this.startMinute = 0,
    required this.endHour,
    this.endMinute = 0,
    this.color = '#1C2151',
    this.sortOrder = 0,
    this.isActive = true,
  });

  factory ShiftConfig.fromMap(Map<String, dynamic> m) => ShiftConfig(
    id: m['id'] as String,
    storeId: m['store_id'] as String,
    name: m['name'] as String,
    startHour: (m['start_hour'] as num).toInt(),
    startMinute: (m['start_minute'] as num?)?.toInt() ?? 0,
    endHour: (m['end_hour'] as num).toInt(),
    endMinute: (m['end_minute'] as num?)?.toInt() ?? 0,
    color: m['color'] as String? ?? '#1C2151',
    sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
    isActive: m['is_active'] as bool? ?? true,
  );

  /// Label giờ VD: "06:00 – 14:00"
  String get timeLabel {
    final s =
        '${startHour.toString().padLeft(2, '0')}:${startMinute.toString().padLeft(2, '0')}';
    final e =
        '${endHour.toString().padLeft(2, '0')}:${endMinute.toString().padLeft(2, '0')}';
    return '$s – $e';
  }

  Color get colorValue {
    try {
      final hex = color.replaceAll('#', '');
      return Color(int.parse('FF$hex', radix: 16));
    } catch (_) {
      return const Color(0xFF1C2151);
    }
  }

  /// Kiểm tra giờ hiện tại có thuộc ca này không
  bool isCurrentShift(DateTime now) {
    final nowMins = now.hour * 60 + now.minute;
    final startMins = startHour * 60 + startMinute;
    final endMins = endHour * 60 + endMinute;
    if (startMins < endMins) {
      return nowMins >= startMins && nowMins < endMins; // Ca bình thường
    } else {
      return nowMins >= startMins || nowMins < endMins; // Ca qua đêm
    }
  }

  ShiftConfig copyWith({
    String? name,
    int? startHour,
    int? startMinute,
    int? endHour,
    int? endMinute,
    String? color,
    int? sortOrder,
  }) => ShiftConfig(
    id: id,
    storeId: storeId,
    name: name ?? this.name,
    startHour: startHour ?? this.startHour,
    startMinute: startMinute ?? this.startMinute,
    endHour: endHour ?? this.endHour,
    endMinute: endMinute ?? this.endMinute,
    color: color ?? this.color,
    sortOrder: sortOrder ?? this.sortOrder,
    isActive: isActive,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// SHIFT CONFIG SERVICE
// ─────────────────────────────────────────────────────────────────────────────
class ShiftConfigService {
  static SupabaseClient? get _db {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  static const _kDefault = [
    (n: 'Ca Sáng', sh: 7, sm: 0, eh: 12, em: 0, c: '#0EA5E9', o: 0),
    (n: 'Ca Chiều', sh: 12, sm: 0, eh: 17, em: 0, c: '#F59E0B', o: 1),
    (n: 'Ca Tối', sh: 17, sm: 0, eh: 22, em: 0, c: '#8B5CF6', o: 2),
  ];

  /// Lấy danh sách ca — tự seed mặc định nếu chưa có
  static Future<List<ShiftConfig>> getShifts(String storeId) async {
    final db = _db;
    if (db == null || storeId.isEmpty) return [];
    try {
      final rows = await db
          .from('store_shift_configs')
          .select()
          .eq('store_id', storeId)
          .eq('is_active', true)
          .order('sort_order');
      if (rows.isEmpty) {
        await _seed(db, storeId);
        final seeded = await db
            .from('store_shift_configs')
            .select()
            .eq('store_id', storeId)
            .eq('is_active', true)
            .order('sort_order');
        return seeded.map<ShiftConfig>(ShiftConfig.fromMap).toList();
      }
      return rows.map<ShiftConfig>(ShiftConfig.fromMap).toList();
    } catch (e) {
      debugPrint('[ShiftConfigService] getShifts: $e');
      return [];
    }
  }

  static Future<void> _seed(SupabaseClient db, String storeId) async {
    try {
      await db
          .from('store_shift_configs')
          .insert(
            _kDefault
                .map(
                  (s) => {
                    'store_id': storeId,
                    'name': s.n,
                    'start_hour': s.sh,
                    'start_minute': s.sm,
                    'end_hour': s.eh,
                    'end_minute': s.em,
                    'color': s.c,
                    'sort_order': s.o,
                    'is_active': true,
                  },
                )
                .toList(),
          );
    } catch (e) {
      debugPrint('[ShiftConfigService] seed: $e');
    }
  }

  static Future<ShiftConfig?> createShift({
    required String storeId,
    required String name,
    required int startHour,
    required int startMinute,
    required int endHour,
    required int endMinute,
    required String color,
    int sortOrder = 99,
  }) async {
    final db = _db;
    if (db == null) throw Exception('DB chưa khởi tạo');
    final res = await db
        .from('store_shift_configs')
        .insert({
          'store_id': storeId,
          'name': name.trim(),
          'start_hour': startHour,
          'start_minute': startMinute,
          'end_hour': endHour,
          'end_minute': endMinute,
          'color': color,
          'sort_order': sortOrder,
          'is_active': true,
        })
        .select()
        .single();
    return ShiftConfig.fromMap(res);
  }

  static Future<void> updateShift({
    required String shiftId,
    String? name,
    int? startHour,
    int? startMinute,
    int? endHour,
    int? endMinute,
    String? color,
  }) async {
    final db = _db;
    if (db == null) return;
    final d = <String, dynamic>{};
    if (name != null) d['name'] = name.trim();
    if (startHour != null) d['start_hour'] = startHour;
    if (startMinute != null) d['start_minute'] = startMinute;
    if (endHour != null) d['end_hour'] = endHour;
    if (endMinute != null) d['end_minute'] = endMinute;
    if (color != null) d['color'] = color;
    if (d.isEmpty) return;
    await db.from('store_shift_configs').update(d).eq('id', shiftId);
  }

  static Future<void> deleteShift(String shiftId) async => (await _db
      ?.from('store_shift_configs')
      .update({'is_active': false})
      .eq('id', shiftId));

  /// Assign 1 ca cho 1 nhân viên (1 nhân viên chỉ thuộc 1 ca)
  static Future<void> assignShiftToStaff({
    required String storeId,
    required String userId,
    String? shiftConfigId,
  }) async {
    final db = _db;
    if (db == null) return;
    await db
        .from('store_members')
        .update({'shift_config_id': shiftConfigId})
        .eq('store_id', storeId)
        .eq('user_id', userId);
  }
}

/// Tên theo tài khoản cho các mã chưa có hồ sơ ở quán đang mở. Mỗi người chỉ có MỘT dòng
/// staff_members (ở quán vào đầu tiên), nên nhân viên làm thêm quán thứ hai không có hồ sơ ở đó.
Future<Map<String, String>> accountNamesFor(
  SupabaseClient db,
  Iterable<String> ids,
) async {
  final need = ids.toSet().toList();
  if (need.isEmpty) return {};
  try {
    final rows = await db
        .from('user_accounts')
        .select('id, display_name')
        .inFilter('id', need);
    return {
      for (final r in rows)
        if ((r['display_name'] as String?)?.trim().isNotEmpty == true)
          r['id'] as String: (r['display_name'] as String).trim(),
    };
  } catch (e) {
    debugPrint('[accountNamesFor] $e');
    return {};
  }
}
