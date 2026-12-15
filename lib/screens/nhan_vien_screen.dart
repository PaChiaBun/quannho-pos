import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/utils/app_logger.dart';
import '../core/providers/session_provider.dart';
import '../core/services/staff_service.dart'
    show
        kActionLimitNotes,
        ShiftConfig,
        ShiftConfigService,
        StaffMember,
        StaffService,
        ShiftRecord,
        StoreRole,
        kAllActions,
        kActionMeta;
import '../core/services/staff_sync_service.dart';
import '../core/services/user_auth_service.dart' show SessionData;
import 'role_manager_screen.dart';
import 'staff_password_dialog.dart';
import 'staff_name_dialog.dart';
import 'dashboard_screen.dart' show permsVersionProvider;
import '../core/providers/permission_provider.dart'
    show userActionPermsProvider;
import '../core/utils/shift_schedule_utils.dart';
import '../modules/tinhluong/screens/staff_salary_config_screen.dart';
import '../shared/widgets/fnb_time_picker_sheet.dart';
import 'shift_schedule_widgets.dart';

// ── Constants ─────────────────────────────────────────────────────────────────
const _kNavy = Color(0xFF1C2151);
const _kOrange = Color(0xFFFF6B35);
const _kCream = Color(0xFFFFF8F0);
const _kBorder = Color(0xFFE0D8CC);
const _kMuted = Color(0xFF9E9085);

const _roles = {
  'owner': ('Chủ quán', Icons.star_rounded, Color(0xFFFF6B35)),
  'manager': ('Quản lý', Icons.manage_accounts_rounded, Color(0xFF7C3AED)),
  'cashier': ('Thu ngân', Icons.point_of_sale_rounded, Color(0xFF1D4ED8)),
  'waiter': ('Phục vụ', Icons.room_service_rounded, Color(0xFF065F46)),
  'kitchen': ('Bếp', Icons.local_fire_department_rounded, Color(0xFFDC2626)),
  'stock': ('Kho', Icons.inventory_2_rounded, Color(0xFF92400E)),
};


// ── Helper: tìm StoreRole khớp với role key/canonical ───────────────────────────
StoreRole? _findMatchingStoreRole(String roleKey, List<StoreRole> storeRoles) {
  if (roleKey.isEmpty) return null;
  final keyClean = roleKey.toLowerCase().trim();
  final canon = StaffService.canonicalRole(roleKey).toLowerCase().trim();

  // 1. Khớp chính xác case-insensitive theo name
  for (final r in storeRoles) {
    if (r.name.toLowerCase().trim() == keyClean) return r;
  }

  // 2. Khớp qua canonicalRole
  for (final r in storeRoles) {
    final rCanon = StaffService.canonicalRole(r.name).toLowerCase().trim();
    if (rCanon == canon || rCanon == keyClean || r.name.toLowerCase().trim() == canon) {
      return r;
    }
  }

  return null;
}

// ── Helper: tra cứu thông tin hiển thị role ───────────────────────────────────
// Ưu tiên store_roles (custom), fallback về _roles cũ để tương thích ngược
({String name, Color color, IconData icon}) _resolveRole(
  String roleKey,
  List<StoreRole> storeRoles,
) {
  if (StaffService.isUnassignedRole(roleKey)) {
    return (
      name: 'Chưa phân vai trò',
      color: const Color(0xFFFF6B35),
      icon: Icons.warning_amber_rounded,
    );
  }
  final canon = StaffService.canonicalRole(roleKey);
  // 1. Tìm trong store_roles qua helper chuẩn hóa
  final matched = _findMatchingStoreRole(roleKey, storeRoles);
  if (matched != null) {
    final icon =
        <String, IconData>{
          'badge': Icons.badge_rounded,
          'manage_accounts': Icons.manage_accounts_rounded,
          'support_agent': Icons.support_agent_rounded,
          'security': Icons.security_rounded,
          'supervisor': Icons.supervisor_account_rounded,
          'person': Icons.person_rounded,
          'people': Icons.people_rounded,
          'groups': Icons.groups_rounded,
          'kitchen': Icons.local_fire_department_rounded,
          'local_cafe': Icons.local_cafe_rounded,
          'restaurant': Icons.restaurant_rounded,
          'room_service': Icons.room_service_rounded,
          'lunch_dining': Icons.lunch_dining_rounded,
          'bakery': Icons.bakery_dining_rounded,
          'ramen': Icons.ramen_dining_rounded,
          'wine_bar': Icons.wine_bar_rounded,
          'local_bar': Icons.local_bar_rounded,
          'icecream': Icons.icecream_rounded,
          'cake': Icons.cake_rounded,
          'point_of_sale': Icons.point_of_sale_rounded,
          'storefront': Icons.storefront_rounded,
          'shopping_cart': Icons.shopping_cart_rounded,
          'receipt': Icons.receipt_long_rounded,
          'payments': Icons.payments_rounded,
          'local_atm': Icons.local_atm_rounded,
          'inventory': Icons.inventory_2_rounded,
          'warehouse': Icons.warehouse_rounded,
          'delivery': Icons.delivery_dining_rounded,
          'local_shipping': Icons.local_shipping_rounded,
          'forklift': Icons.warehouse_rounded,
          'table_bar': Icons.table_bar_rounded,
          'chair': Icons.chair_rounded,
          'cleaning': Icons.cleaning_services_rounded,
          'build': Icons.build_rounded,
          'handyman': Icons.handyman_rounded,
          'plumbing': Icons.plumbing_rounded,
          'electrical': Icons.electrical_services_rounded,
          'computer': Icons.computer_rounded,
          'design_services': Icons.design_services_rounded,
          'star': Icons.star_rounded,
          'diamond': Icons.diamond_rounded,
          'emoji_events': Icons.emoji_events_rounded,
          'school': Icons.school_rounded,
          'medical': Icons.medical_services_rounded,
          'sports': Icons.sports_rounded,
        }[matched.icon] ??
        Icons.badge_rounded;
    return (name: matched.name, color: matched.colorValue, icon: icon);
  }
  // 2. Fallback _roles cũ (cashier, kitchen, waiter...)
  final old = _roles[canon] ?? _roles[roleKey.toLowerCase().trim()];
  if (old != null) return (name: old.$1, color: old.$3, icon: old.$2);
  // 3. Default
  final displayRole = roleKey.isNotEmpty
      ? roleKey[0].toUpperCase() + roleKey.substring(1)
      : roleKey;
  return (name: displayRole, color: _kNavy, icon: Icons.badge_rounded);
}

// ── Providers ─────────────────────────────────────────────────────────────────
final _staffListProvider = FutureProvider.autoDispose<List<StaffMember>>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session?.storeId == null) return [];
  return StaffService.getStaffList(session!.storeId!);
});

final _shiftsProvider = FutureProvider.autoDispose<List<ShiftRecord>>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session?.storeId == null) return [];
  final isOwner =
      session!.isOwner ||
      session.role == 'manager' ||
      session.role.toLowerCase() == 'quản lý';
  return StaffService.getShifts(
    storeId: session.storeId!,
    userId: isOwner ? null : session.userId,
  );
});

/// Ca làm việc theo giờ (ShiftConfig)
final _shiftConfigsProvider = FutureProvider.autoDispose<List<ShiftConfig>>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session?.storeId == null) return [];
  return ShiftConfigService.getShifts(session!.storeId!);
});

/// Ca đang mở của user hiện tại: {id, clock_in} hoặc null nếu chưa vào ca
final _openShiftProvider = FutureProvider.autoDispose<Map<String, dynamic>?>((
  ref,
) async {
  final session = ref.watch(sessionProvider);
  if (session?.storeId == null || session?.userId == null) return null;
  try {
    final db = Supabase.instance.client;
    final res = await db
        .from('staff_shifts')
        .select('id, clock_in')
        .eq('user_id', session!.userId)
        .eq('store_id', session.storeId!)
        .isFilter('clock_out', null)
        .maybeSingle();
    return res;
  } catch (_) {
    return null;
  }
});

/// Ca trong tháng chỉ định (dùng family — key = DateTime tương thích mọi Riverpod version)
final _monthlyShiftsProvider = FutureProvider.autoDispose
    .family<List<ShiftRecord>, DateTime>((ref, month) async {
      final session = ref.watch(sessionProvider);
      if (session?.storeId == null) return [];
      final isManager =
          session!.isOwner ||
          session.role == 'manager' ||
          session.role.toLowerCase() == 'quản lý';
      return StaffService.getShiftsForMonth(
        storeId: session.storeId!,
        userId: isManager ? null : session.userId,
        year: month.year,
        month: month.month,
      );
    });

// ─────────────────────────────────────────────────────────────────────────────
// MAIN SCREEN
// ─────────────────────────────────────────────────────────────────────────────
class NhanVienScreen extends ConsumerStatefulWidget {
  const NhanVienScreen({super.key});
  @override
  ConsumerState<NhanVienScreen> createState() => _NhanVienScreenState();
}

class _NhanVienScreenState extends ConsumerState<NhanVienScreen>
    with TickerProviderStateMixin {
  late TabController _tab;
  StaffSyncService? _syncService;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    final isOwner = _isOwner();
    _tab = TabController(length: isOwner ? 2 : 1, vsync: this);
    _tab.addListener(() {
      if (mounted) setState(() => _tabIndex = _tab.index);
    });
    SchedulerBinding.instance.addPostFrameCallback((_) => _startSync());
  }

  Future<void> _startSync() async {
    final session = ref.read(sessionProvider);
    if (session?.storeId == null) return;
    final r = session?.role.toLowerCase().trim() ?? '';
    final isManager =
        session!.isOwner ||
        r == 'owner' ||
        r == 'chủ quán' ||
        r == 'chu quan' ||
        r == 'manager' ||
        r == 'quản lý' ||
        r == 'quan ly';
    if (isManager) return; // manager broadcast, không cần lắng nghe
    _syncService = StaffSyncService(
      storeId: session.storeId!,
      currentUserId: session.userId,
      currentRole: session.role,
      onRoleChanged: (newRole) {
        if (!mounted) return;
        final roleEntry = _roles[newRole];
        final label = roleEntry != null ? roleEntry.$1 : newRole;
        _showSyncBanner('🔄 Vai trò của bạn đã đổi sang: $label');
        // Cập nhật session → MainShell tự rebuild tabs ngay
        final currentSession = ref.read(sessionProvider);
        if (currentSession != null) {
          ref
              .read(sessionProvider.notifier)
              .setSession(
                SessionData(
                  userId: currentSession.userId,
                  phone: currentSession.phone,
                  displayName: currentSession.displayName,
                  storeId: currentSession.storeId,
                  storeName: currentSession.storeName,
                  storeCode: currentSession.storeCode,
                  role: newRole,
                  isOwner: currentSession.isOwner,
                ),
              );
        }
        ref.invalidate(_staffListProvider);
        ref.invalidate(storeRolesProvider);
      },
      onPermsChanged: () {
        if (!mounted) return;
        // 🔄 Bump version → _staffPermsProvider tự refetch → Dashboard rebuild
        ref.read(permsVersionProvider.notifier).bump();
        // 🔄 Invalidate action-level cache → PermissionGuard & canDo() refetch ngay
        ref.invalidate(userActionPermsProvider);
        _showSyncBanner('⚡ Quyền truy cập của bạn vừa được cập nhật');
      },
      onRemoved: () {
        if (!mounted) return;
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text(
              'Bạn đã bị xoá khỏi quán',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            content: const Text('Liên hệ quản lý để biết thêm chi tiết.'),
            actions: [
              TextButton(
                onPressed: () =>
                    Navigator.of(context).popUntil((r) => r.isFirst),
                child: const Text('Đóng'),
              ),
            ],
          ),
        );
      },
    );
    await _syncService!.start();
  }

  void _showSyncBanner(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showMaterialBanner(
      MaterialBanner(
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        leading: const Icon(Icons.sync_rounded, color: _kNavy),
        backgroundColor: const Color(0xFFF0F4FF),
        actions: [
          TextButton(
            onPressed: () =>
                ScaffoldMessenger.of(context).hideCurrentMaterialBanner(),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
    // ⭐ Auto-dismiss sau 3 giây — tránh block UI
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) ScaffoldMessenger.of(context).hideCurrentMaterialBanner();
    });
  }

  bool _isOwner() {
    final s = ref.read(sessionProvider);
    final r = s?.role.toLowerCase().trim() ?? '';
    return s?.isOwner == true || r == 'owner' || r == 'chủ quán' || r == 'chu quan';
  }


  void _syncTabController(bool isOwner) {
    final desiredLength = isOwner ? 2 : 1;
    if (_tab.length == desiredLength) return;

    final previous = _tab;
    final nextIndex = previous.index.clamp(0, desiredLength - 1);
    _tab = TabController(
      length: desiredLength,
      initialIndex: nextIndex,
      vsync: this,
    );
    _tab.addListener(() {
      if (mounted) setState(() => _tabIndex = _tab.index);
    });
    _tabIndex = nextIndex;
    previous.dispose();
  }

  @override
  void dispose() {
    _syncService?.stop();
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final r = session?.role.toLowerCase().trim() ?? '';
    final isOwner = session?.isOwner == true || r == 'owner' || r == 'chủ quán' || r == 'chu quan';
    final isManager = isOwner || r == 'manager' || r == 'quản lý' || r == 'quan ly';
    _syncTabController(isOwner);

    final mainContent = NestedScrollView(
      headerSliverBuilder: (_, __) => [
        _buildAppBar(isOwner: isOwner, isManager: isManager),
      ],
      body: TabBarView(
        controller: _tab,
        children: [
          _StaffListTab(isManager: isManager),
          if (isOwner) const _PermissionsTab(),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: _kCream,
      body: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 700) {
            return Row(
              children: [
                Expanded(flex: 3, child: mainContent),
                SizedBox(
                  width: 280,
                  child: _StaffRightPanel(
                    staffAsync: ref.watch(_staffListProvider),
                  ),
                ),
              ],
            );
          }
          return mainContent;
        },
      ),
      floatingActionButton: (_tabIndex == 1 && isOwner)
          ? FloatingActionButton.extended(
              heroTag: 'nhan_vien_fab',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const RoleManagerScreen(),
                ),
              ).then((_) => ref.invalidate(storeRolesProvider)),
              backgroundColor: _kNavy,
              icon: const Icon(
                Icons.manage_accounts_rounded,
                color: Colors.white,
              ),
              label: const Text(
                'Quản lý vai trò',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : null,
    );
  }

  SliverAppBar _buildAppBar({required bool isOwner, required bool isManager}) {
    return SliverAppBar(
      pinned: true,
      expandedHeight: 120,
      backgroundColor: _kNavy,
      flexibleSpace: FlexibleSpaceBar(
        background: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF1C2151), Color(0xFF2D3180)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Nhân Viên',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.5,
                    ),
                  ),
                  Consumer(
                    builder: (_, ref, __) {
                      final list = ref.watch(_staffListProvider);
                      final count = list.value?.length ?? 0;
                      final active =
                          list.value?.where((s) => s.isClockedIn).length ?? 0;
                      return Text(
                        '$count thành viên • $active đang làm ca',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      bottom: TabBar(
        controller: _tab,
        indicatorColor: _kOrange,
        indicatorWeight: 3,
        labelColor: Colors.white,
        unselectedLabelColor: Colors.white54,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        tabs: [
          const Tab(text: 'Nhân viên'),
          if (isOwner) const Tab(text: 'Phân quyền'),
        ],
      ),
    );
  }
}

String _stripVietnameseDiacritics(String text) {
  const map = {
    'à': 'a', 'á': 'a', 'ả': 'a', 'ã': 'a', 'ạ': 'a',
    'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a',
    'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ẩ': 'a', 'ẫ': 'a', 'ậ': 'a',
    'è': 'e', 'é': 'e', 'ẻ': 'e', 'ẽ': 'e', 'ẹ': 'e',
    'ê': 'e', 'ề': 'e', 'ế': 'e', 'ể': 'e', 'ễ': 'e', 'ệ': 'e',
    'ì': 'i', 'í': 'i', 'ỉ': 'i', 'ĩ': 'i', 'ị': 'i',
    'ò': 'o', 'ó': 'o', 'ỏ': 'o', 'õ': 'o', 'ọ': 'o',
    'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ổ': 'o', 'ỗ': 'o', 'ộ': 'o',
    'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ở': 'o', 'ỡ': 'o', 'ợ': 'o',
    'ù': 'u', 'ú': 'u', 'ủ': 'u', 'ũ': 'u', 'ụ': 'u',
    'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u',
    'ỳ': 'y', 'ý': 'y', 'ỷ': 'y', 'ỹ': 'y', 'ỵ': 'y',
    'đ': 'd',
    'À': 'a', 'Á': 'a', 'Ả': 'a', 'Ã': 'a', 'Ạ': 'a',
    'Ă': 'a', 'Ằ': 'a', 'Ắ': 'a', 'Ẳ': 'a', 'Ẵ': 'a', 'Ặ': 'a',
    'Â': 'a', 'Ầ': 'a', 'Ấ': 'a', 'Ẩ': 'a', 'Ẫ': 'a', 'Ậ': 'a',
    'È': 'e', 'É': 'e', 'Ẻ': 'e', 'Ẽ': 'e', 'Ẹ': 'e',
    'Ê': 'e', 'Ề': 'e', 'Ế': 'e', 'Ể': 'e', 'Ễ': 'e', 'Ệ': 'e',
    'Ì': 'i', 'Í': 'i', 'Ỉ': 'i', 'Ĩ': 'i', 'Ị': 'i',
    'Ò': 'o', 'Ó': 'o', 'Ỏ': 'o', 'Õ': 'o', 'Ọ': 'o',
    'Ô': 'o', 'Ồ': 'o', 'Ố': 'o', 'Ổ': 'o', 'Ỗ': 'o', 'Ộ': 'o',
    'Ơ': 'o', 'Ờ': 'o', 'Ớ': 'o', 'Ở': 'o', 'Ỡ': 'o', 'Ợ': 'o',
    'Ù': 'u', 'Ú': 'u', 'Ủ': 'u', 'Ũ': 'u', 'Ụ': 'u',
    'Ư': 'u', 'Ừ': 'u', 'Ứ': 'u', 'Ử': 'u', 'Ữ': 'u', 'Ự': 'u',
    'Ỳ': 'y', 'Ý': 'y', 'Ỷ': 'y', 'Ỹ': 'y', 'Ỵ': 'y',
    'Đ': 'd',
  };
  return text.split('').map((c) => map[c] ?? c.toLowerCase()).join();
}

bool _isUnassignedStaff(StaffMember m, List<StoreRole> storeRoles) {
  if (m.isOwner) return false;
  return StaffService.isUnassignedRole(m.role);
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 1: DANH SÁCH NHÂN VIÊN
// ─────────────────────────────────────────────────────────────────────────────
class _StaffListTab extends ConsumerStatefulWidget {
  final bool isManager;
  const _StaffListTab({required this.isManager});
  @override
  ConsumerState<_StaffListTab> createState() => _StaffListTabState();
}

class _StaffListTabState extends ConsumerState<_StaffListTab> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  String _roleFilter = 'all';
  RealtimeChannel? _shiftsChannel;
  RealtimeChannel? _staffSyncChannel;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _subscribeShifts();
      // Refresh mỗi 30s — fallback khi Realtime chưa bật trên Supabase
      _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) ref.invalidate(_staffListProvider);
      });
    });
  }

  void _subscribeShifts() {
    final session = ref.read(sessionProvider);
    final storeId = session?.storeId;
    if (storeId == null) return;
    try {
      // 1. Lắng nghe Broadcast (ca làm thay đổi)
      _shiftsChannel = Supabase.instance.client
          .channel('shifts:$storeId')
          .onBroadcast(
            event: 'shift_changed',
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          // 2. Lắng nghe Realtime DB khi nhân viên mới xin vào quán (store_members)
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'store_members',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'store_id',
              value: storeId,
            ),
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          // 3. Lắng nghe Realtime DB khi hồ sơ/role nhân viên thay đổi (staff_members)
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'staff_members',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'store_id',
              value: storeId,
            ),
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          .subscribe();

      // 4. Lắng nghe Broadcast đồng bộ nhân sự (đổi role, kick, nhân viên mới vào)
      _staffSyncChannel = Supabase.instance.client
          .channel('staff_sync_$storeId')
          .onBroadcast(
            event: 'role_changed',
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          .onBroadcast(
            event: 'staff_removed',
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          .onBroadcast(
            event: 'staff_joined',
            callback: (_) {
              if (mounted) ref.invalidate(_staffListProvider);
            },
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _shiftsChannel?.unsubscribe();
    _staffSyncChannel?.unsubscribe();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(_staffListProvider);
    final storeRoles = ref.watch(storeRolesProvider).value ?? [];

    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (all) {
        final unassignedCount = all
            .where((m) => _isUnassignedStaff(m, storeRoles))
            .length;

        // ── Filter ──
        final cleanQuery = _stripVietnameseDiacritics(_query.trim()).toLowerCase();
        final cleanDigits = _query.replaceAll(RegExp(r'\D'), '');

        final list = all.where((m) {
          final isUnassigned = _isUnassignedStaff(m, storeRoles);
          final matchRole =
              _roleFilter == 'all' ||
              (_roleFilter == 'unassigned' && isUnassigned) ||
              (!isUnassigned &&
                  (m.role.toLowerCase().trim() == _roleFilter.toLowerCase().trim() ||
                      StaffService.canonicalRole(m.role) ==
                          StaffService.canonicalRole(_roleFilter)));
          final matchSearch =
              _query.trim().isEmpty ||
              _stripVietnameseDiacritics(m.name).toLowerCase().contains(cleanQuery) ||
              (cleanDigits.isNotEmpty &&
                  m.phone.replaceAll(RegExp(r'\D'), '').contains(cleanDigits));
          return matchRole && matchSearch;
        }).toList();

        // 🚀 SẮP XẾP ƯU TIÊN HÀNG ĐẦU (PRIORITY SORT):
        // 1. Nhân viên CHƯA PHÂN VÀI TRÒ (isUnassigned = true) lên TRÊN CÙNG
        // 2. Nhân viên ĐANG LÀM CA tiếp theo
        // 3. Xếp theo tên A-Z
        list.sort((a, b) {
          final aUnassigned = _isUnassignedStaff(a, storeRoles);
          final bUnassigned = _isUnassignedStaff(b, storeRoles);
          if (aUnassigned && !bUnassigned) return -1;
          if (!aUnassigned && bUnassigned) return 1;

          if (a.isClockedIn && !b.isClockedIn) return -1;
          if (!a.isClockedIn && b.isClockedIn) return 1;

          return a.name.compareTo(b.name);
        });

        return Column(
          children: [
            // ── Search bar ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Tìm theo tên hoặc SĐT...',
                  hintStyle: const TextStyle(color: _kMuted, fontSize: 13),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: _kMuted,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.clear_rounded,
                            size: 18,
                            color: _kMuted,
                          ),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: Colors.grey.shade100,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            // ── Role filter chips ──
            Consumer(
              builder: (_, ref, __) {
                final roles = ref.watch(storeRolesProvider).value ?? [];
                final existingRoles = all
                    .where((m) => !m.isOwner && !_isUnassignedStaff(m, roles))
                    .map((m) => m.role.trim())
                    .where((r) => r.isNotEmpty)
                    .toSet();

                return SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                    children: [
                      _filterChip('all', 'Tất cả', Icons.people_rounded, null),
                      if (unassignedCount > 0)
                        _filterChip(
                          'unassigned',
                          'Chưa phân vai trò ($unassignedCount)',
                          Icons.warning_amber_rounded,
                          const Color(0xFFFF6B35),
                        ),
                      // Custom roles từ Supabase
                      ...roles.map((r) {
                        final icon =
                            <String, IconData>{
                              'badge': Icons.badge_rounded,
                              'star': Icons.star_rounded,
                              'kitchen': Icons.local_fire_department_rounded,
                              'point_of_sale': Icons.point_of_sale_rounded,
                              'inventory': Icons.inventory_2_rounded,
                              'table_bar': Icons.table_bar_rounded,
                              'room_service': Icons.room_service_rounded,
                              'manage_accounts': Icons.manage_accounts_rounded,
                              'local_cafe': Icons.local_cafe_rounded,
                              'security': Icons.security_rounded,
                            }[r.icon] ??
                            Icons.badge_rounded;
                        return _filterChip(r.name, r.name, icon, r.colorValue);
                      }),
                      // Bổ sung các vai trò thực tế của nhân viên nếu chưa có trong store_roles
                      ...existingRoles
                          .where((rName) => _findMatchingStoreRole(rName, roles) == null)
                          .map((rName) {
                        final resolved = _resolveRole(rName, roles);
                        return _filterChip(
                          rName,
                          resolved.name,
                          resolved.icon,
                          resolved.color,
                        );
                      }),
                    ],
                  ),
                );
              },
            ),

            // ── Danh sách ──
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off_rounded,
                            size: 48,
                            color: _kMuted.withValues(alpha: 0.4),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            all.isEmpty
                                ? 'Chưa có nhân viên nào'
                                : 'Không tìm thấy kết quả',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: _kNavy,
                            ),
                          ),
                          if (all.isEmpty && widget.isManager) ...[
                            const SizedBox(height: 6),
                            const Text(
                              'Nhân viên quét mã QR hoặc nhập mã quán để tham gia',
                              style: TextStyle(fontSize: 13, color: _kMuted),
                            ),
                          ],
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      color: _kNavy,
                      onRefresh: () async {
                        ref.invalidate(_staffListProvider);
                        await ref.read(_staffListProvider.future);
                      },
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                        itemCount: list.length,
                        itemBuilder: (_, i) => _StaffCard(
                          member: list[i],
                          isManager: widget.isManager,
                          onChanged: () => ref.invalidate(_staffListProvider),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _filterChip(String key, String label, IconData icon, Color? color) {
    final selected = _roleFilter == key;
    final c = color ?? _kNavy;
    return GestureDetector(
      onTap: () => setState(() => _roleFilter = key),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? c.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? c : _kBorder,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 13, color: selected ? c : _kMuted),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c : _kMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _StaffCard extends ConsumerWidget {
  final StaffMember member;
  final bool isManager;
  final VoidCallback onChanged;
  const _StaffCard({
    required this.member,
    required this.isManager,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storeRoles = ref.watch(storeRolesProvider).value ?? [];
    final isUnassigned = _isUnassignedStaff(member, storeRoles);
    final resolved = member.isOwner
        ? (
            name: 'Chủ quán',
            color: const Color(0xFFFF6B35),
            icon: Icons.star_rounded,
          )
        : (isUnassigned
              ? (
                  name: 'Chưa phân vai trò',
                  color: const Color(0xFFFF6B35),
                  icon: Icons.warning_amber_rounded,
                )
              : _resolveRole(member.role, storeRoles));
    final initial = member.name.isNotEmpty ? member.name[0].toUpperCase() : '?';
    final roleColor = resolved.color;

    return GestureDetector(
      onTap: () => _openDetail(context, ref),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: isUnassigned ? const Color(0xFFFFFBF7) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: isUnassigned
              ? Border.all(
                  color: const Color(0xFFFF8C00).withValues(alpha: 0.6),
                  width: 1.5,
                )
              : null,
          boxShadow: [
            BoxShadow(
              color: isUnassigned
                  ? const Color(0xFFFF8C00).withValues(alpha: 0.1)
                  : Colors.black.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: IntrinsicHeight(
            child: Row(
              children: [
                // Left accent stripe
                Container(width: 4, color: roleColor),
                // Content
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Avatar tròn
                        Stack(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: roleColor.withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  initial,
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: roleColor,
                                  ),
                                ),
                              ),
                            ),
                            if (isUnassigned)
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFF6B35),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.priority_high_rounded,
                                    size: 10,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(width: 12),
                        // Info
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      member.name,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy,
                                      ),
                                      // 2 dòng: máy 360dp có nhãn vai trò bên phải nên tên đầy đủ bị cắt "Nguyễn Thanh …"
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (isUnassigned) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(
                                          0xFFFF6B35,
                                        ).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Text(
                                        '⚡ MỚI',
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFFFF6B35),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                member.phone.isNotEmpty
                                    ? member.phone
                                    : 'Chưa cập nhật SĐT',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _kMuted,
                                  fontStyle: member.phone.isEmpty
                                      ? FontStyle.italic
                                      : FontStyle.normal,
                                ),
                              ),
                              const SizedBox(height: 5),
                              // Status row
                              Row(
                                children: [
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 300),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: member.isClockedIn
                                          ? const Color(0xFF22C55E)
                                          : const Color(0xFF9CA3AF),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    member.isClockedIn
                                        ? 'Đang làm ca'
                                        : 'Chưa vào ca',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: member.isClockedIn
                                          ? const Color(0xFF16A34A)
                                          : const Color(0xFF6B7280),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        // Role badge or Quick Cấp quyền button
                        if (isUnassigned && isManager)
                          ElevatedButton.icon(
                            onPressed: () => _openDetail(context, ref),
                            icon: const Icon(
                              Icons.edit_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                            label: const Text(
                              'Cấp quyền',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF6B35),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              elevation: 2,
                            ),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: roleColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: roleColor.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              resolved.name,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: roleColor,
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
        ),
      ),
    );
  }

  void _openDetail(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _StaffDetailSheet(
        member: member,
        isManager: isManager,
        onChanged: onChanged,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHEET: CHI TIẾT NHÂN VIÊN
// ─────────────────────────────────────────────────────────────────────────────
class _StaffDetailSheet extends ConsumerStatefulWidget {
  final StaffMember member;
  final bool isManager;
  final VoidCallback onChanged;
  const _StaffDetailSheet({
    required this.member,
    required this.isManager,
    required this.onChanged,
  });
  @override
  ConsumerState<_StaffDetailSheet> createState() => _StaffDetailSheetState();
}

class _StaffDetailSheetState extends ConsumerState<_StaffDetailSheet>
    with SingleTickerProviderStateMixin {
  late String _role;
  bool _saving = false;
  bool _editMode = false; // toggle edit profile

  // Profile form controllers
  late final TextEditingController _jobDescCtrl;
  late final TextEditingController _baseSalaryCtrl;
  late final TextEditingController _hourlyRateCtrl;
  late final TextEditingController _startDateCtrl;

  @override
  void initState() {
    super.initState();
    final m = widget.member;
    _role = m.role;
    _jobDescCtrl = TextEditingController(text: m.jobDesc);
    _baseSalaryCtrl = TextEditingController(
      text: m.baseSalary > 0 ? m.baseSalary.toInt().toString() : '',
    );
    _hourlyRateCtrl = TextEditingController(
      text: m.hourlyRate > 0 ? m.hourlyRate.toInt().toString() : '',
    );
    _startDateCtrl = TextEditingController(text: m.startDate ?? '');
  }

  @override
  void dispose() {
    _jobDescCtrl.dispose();
    _baseSalaryCtrl.dispose();
    _hourlyRateCtrl.dispose();
    _startDateCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final session = ref.watch(sessionProvider);
    final callerRole = session?.role.toLowerCase().trim() ?? '';
    final isCallerOwner = session?.isOwner == true ||
        callerRole == 'owner' ||
        callerRole == 'chủ quán' ||
        callerRole == 'chu quan';
    final targetRole = m.role.toLowerCase().trim();
    final isTargetOwner = m.isOwner ||
        targetRole == 'owner' ||
        targetRole == 'chủ quán' ||
        targetRole == 'chu quan';
    final isTargetManager =
        targetRole == 'manager' ||
        targetRole == 'quản lý' ||
        targetRole == 'quan ly';
    final isSelf = session?.userId != null && session!.userId == m.userId;

    // Rào chắn tôn ti:
    // 1. Không thể tự sửa vai trò hoặc tự xóa chính mình
    // 2. Chủ quán có thể quản trị mọi nhân viên khác (trừ Chủ quán)
    // 3. Quản lý chỉ được quản trị nhân viên cấp dưới (KHÔNG phải Chủ quán, KHÔNG phải Quản lý khác)
    final canManageTarget = widget.isManager &&
        !isSelf &&
        (isCallerOwner ? !isTargetOwner : (!isTargetOwner && !isTargetManager));

    // ‼️ FIX: Dùng storeRolesProvider thay vì _roles hardcode
    // — _roles chỉ có hardcode role cũ (cashier/waiter/...), custom role sẽ hiện sai màu
    final storeRoles = ref.watch(storeRolesProvider).value ?? [];
    final resolved = m.isOwner
        ? (
            name: 'Chủ quán',
            color: const Color(0xFFFF6B35),
            icon: Icons.star_rounded,
          )
        : _resolveRole(m.role, storeRoles);
    final roleColor = resolved.color;
    final initial = m.name.isNotEmpty ? m.name[0].toUpperCase() : '?';

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      minChildSize: 0.4,
      builder: (_, ctrl) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(20),
          children: [
            // Handle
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
            const SizedBox(height: 16),

            // ── Header: Avatar + Info ──
            Row(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: roleColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Center(
                    child: Text(
                      initial,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: roleColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                        ),
                      ),
                      Text(
                        m.phone,
                        style: const TextStyle(fontSize: 13, color: _kMuted),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: roleColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              resolved.name,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: roleColor,
                              ),
                            ),
                          ),
                          // Quán
                          Text(
                            '· ${ref.read(sessionProvider)?.storeName ?? ''}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: _kMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // Trạng thái + nút sửa
                Column(
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 10,
                          color: m.isClockedIn
                              ? const Color(0xFF22C55E)
                              : Colors.grey.shade400,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          m.isClockedIn ? 'Đang làm' : 'Nghỉ',
                          style: TextStyle(
                            fontSize: 10,
                            color: m.isClockedIn
                                ? const Color(0xFF22C55E)
                                : _kMuted,
                          ),
                        ),
                      ],
                    ),
                    if (widget.isManager && !m.isOwner) ...[
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () => setState(() => _editMode = !_editMode),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: _editMode
                                ? _kOrange.withValues(alpha: 0.12)
                                : _kNavy.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _editMode ? 'Xong' : 'Sửa',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _editMode ? _kOrange : _kNavy,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),

            const SizedBox(height: 20),
            const Divider(),

            // ── Hồ sơ (view / edit) ──
            const SizedBox(height: 12),
            _sectionLabel('Hồ sơ nhân viên'),
            const SizedBox(height: 12),

            if (_editMode && widget.isManager && !m.isOwner) ...[
              // ── EDIT MODE ──
              _fieldLabel('Mô tả công việc'),
              const SizedBox(height: 6),
              TextField(
                controller: _jobDescCtrl,
                maxLines: 3,
                decoration: _inputDec(
                  'Nhập mô tả...',
                  Icons.work_outline_rounded,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _kNavy.withValues(alpha: 0.12)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.request_quote_rounded,
                          color: _kNavy,
                          size: 18,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Cấu hình lương (Module Lương)',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: _kNavy,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Tất cả cấu hình Lương (Giờ/Tháng/Ngày, OT 1.5x, Khấu trừ đi muộn) được tập trung tại Module Lương để liên kết 3 data: Lương - Chấm Công - Nhân Viên.',
                      style: TextStyle(
                        fontSize: 11,
                        color: _kMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(context);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const StaffSalaryConfigScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.settings_rounded, size: 16),
                        label: const Text(
                          '⚙️ Mở Cấu Hình Lương Nâng Cao',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kNavy,
                          side: const BorderSide(color: _kNavy),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _fieldLabel('Ngày bắt đầu'),
              const SizedBox(height: 6),
              TextField(
                controller: _startDateCtrl,
                readOnly: true,
                decoration: _inputDec(
                  'Chọn ngày',
                  Icons.calendar_today_rounded,
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate:
                        DateTime.tryParse(_startDateCtrl.text) ??
                        DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                    locale: const Locale('vi'),
                  );
                  if (picked != null) {
                    _startDateCtrl.text = picked
                        .toIso8601String()
                        .split('T')
                        .first;
                  }
                },
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : _saveProfile,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _saving
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.save_rounded, size: 18),
                  label: const Text(
                    'Lưu hồ sơ',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ] else ...[
              // ── VIEW MODE ──
              if (m.jobDesc.isNotEmpty) ...[
                _fieldLabel('Mô tả công việc'),
                const SizedBox(height: 6),
                Text(
                  m.jobDesc,
                  style: const TextStyle(
                    fontSize: 14,
                    color: _kNavy,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _kBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: _kMuted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.isManager
                              ? 'Nhấn "Sửa" để thêm mô tả'
                              : 'Chưa có mô tả công việc',
                          style: const TextStyle(fontSize: 13, color: _kMuted),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kNavy.withValues(alpha: 0.1)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.verified_user_rounded,
                      color: _kNavy,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Cấu hình lương',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _kMuted,
                            ),
                          ),
                          Text(
                            'Đã liên kết Module Lương',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _kNavy,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.isManager)
                      TextButton(
                        onPressed: () {
                          Navigator.pop(context);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const StaffSalaryConfigScreen(),
                            ),
                          );
                        },
                        child: const Text(
                          'Thiết lập',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (m.startDate != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(
                      Icons.calendar_today_rounded,
                      size: 14,
                      color: _kMuted,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Bắt đầu: ${_fmtDate(m.startDate!)}',
                      style: const TextStyle(fontSize: 12, color: _kMuted),
                    ),
                  ],
                ),
              ],
            ],

            // ── Đổi vai trò + xoá (bảo vệ tôn ti trật tự) ──
            if (canManageTarget) ...[
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              _sectionLabel('Vai trò & Quyền hạn'),
              const SizedBox(height: 10),
              // Dropdown vai trò — dùng store_roles động
              ref
                  .watch(storeRolesProvider)
                  .when(
                    loading: () => const SizedBox(
                      height: 56,
                      child: Center(child: LinearProgressIndicator()),
                    ),
                    error: (_, __) => const SizedBox.shrink(),
                    data: (storeRoles) {
                      final availableRoles = storeRoles.where((r) {
                        final rName = r.name.toLowerCase().trim();
                        if (rName == 'owner' ||
                            rName == 'chủ quán' ||
                            rName == 'chu quan') {
                          return false;
                        }
                        if (!isCallerOwner &&
                            (rName == 'manager' ||
                                rName == 'quản lý' ||
                                rName == 'quan ly')) {
                          return false;
                        }
                        return true;
                      }).toList();

                      // Đảm bảo _role khớp đúng StoreRole trong availableRoles
                      final matchedRole = _findMatchingStoreRole(_role, availableRoles);
                      final validRole = matchedRole?.name ??
                          (availableRoles.any((r) => r.name == _role)
                              ? _role
                              : null);

                      if (storeRoles.isEmpty || availableRoles.isEmpty) {
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.orange.shade200),
                          ),
                          child: const Text(
                            '⚠️ Chưa có vai trò nào phù hợp trong quán.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.orange,
                            ),
                          ),
                        );
                      }

                      return DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: validRole,
                        hint: const Text(
                          'Chọn vai trò cho nhân viên...',
                          style: TextStyle(fontSize: 13, color: _kMuted),
                        ),
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          prefixIcon: const Icon(Icons.badge_rounded),
                        ),
                        items: availableRoles
                            .map(
                              (r) => DropdownMenuItem(
                                value: r.name,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      margin: const EdgeInsets.only(right: 8),
                                      decoration: BoxDecoration(
                                        color: r.colorValue,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    Flexible(
                                      child: Text(
                                        r.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _role = v);
                        },
                      );
                    },
                  ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _saving ? null : _saveRole,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kNavy,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: _saving
                          ? const SizedBox(
                              height: 16,
                              width: 16,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Lưu vai trò'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _confirmRemove,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      side: const BorderSide(color: Colors.red),
                      padding: const EdgeInsets.symmetric(
                        vertical: 13,
                        horizontal: 16,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.person_remove_rounded, size: 16),
                    label: const Text('Xóa'),
                  ),
                ],
              ),
              // ── Đổi tên + Đặt lại mật khẩu: CHỈ Chủ quán (hỗ trợ chủ quán H3, đổi tên an toàn) ──
              if (isCallerOwner) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('staff_rename'),
                        onPressed: _renameStaff,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kNavy,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.badge_outlined, size: 16),
                        label: const Text('Đổi tên'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('staff_reset_password'),
                        onPressed: _resetPassword,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kNavy,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.lock_reset_rounded, size: 16),
                        label: const Text('Đặt lại mật khẩu'),
                      ),
                    ),
                  ],
                ),
              ],
            ],

            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  // ── Helpers UI ──
  Widget _sectionLabel(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 13,
      color: _kMuted,
      fontWeight: FontWeight.w700,
    ),
  );
  Widget _fieldLabel(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 12,
      color: _kMuted,
      fontWeight: FontWeight.w600,
    ),
  );
  InputDecoration _inputDec(String hint, IconData icon) => InputDecoration(
    hintText: hint,
    prefixIcon: Icon(icon, size: 18),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  );

  // ── Actions ──
  Future<void> _saveProfile() async {
    setState(() => _saving = true);
    final session = ref.read(sessionProvider);
    await StaffService.updateProfile(
      storeId: session!.storeId!,
      userId: widget.member.userId,
      jobDesc: _jobDescCtrl.text.trim(),
      baseSalary:
          double.tryParse(_baseSalaryCtrl.text.replaceAll(',', '')) ??
          widget.member.baseSalary,
      hourlyRate:
          double.tryParse(_hourlyRateCtrl.text.replaceAll(',', '')) ??
          widget.member.hourlyRate,
      // ‼️ FIX: truyền start_date xuống DB — trước đây bị bỏ quên dù UI đã có date picker
      startDate: _startDateCtrl.text.isNotEmpty ? _startDateCtrl.text : null,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _editMode = false;
    });
    widget.onChanged();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('✅ Đã cập nhật hồ sơ'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _saveRole() async {
    if (StaffService.isUnassignedRole(_role)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng chọn vai trò cho nhân viên'),
          backgroundColor: Colors.orange,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final currentCanon = StaffService.canonicalRole(widget.member.role).toLowerCase().trim();
    final newCanon = StaffService.canonicalRole(_role).toLowerCase().trim();
    if (_role.toLowerCase().trim() == widget.member.role.toLowerCase().trim() ||
        (currentCanon.isNotEmpty && currentCanon == newCanon && currentCanon != 'custom')) {
      Navigator.pop(context);
      return;
    }
    final cleanRole = _role.toLowerCase().trim();
    if (cleanRole == 'owner' || cleanRole == 'chủ quán' || cleanRole == 'chu quan') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể gán vai trò Chủ quán'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final session = ref.read(sessionProvider);
    final callerRole = session?.role.toLowerCase().trim() ?? '';
    final isCallerOwner = session?.isOwner == true ||
        callerRole == 'owner' ||
        callerRole == 'chủ quán' ||
        callerRole == 'chu quan';

    if (!isCallerOwner &&
        (cleanRole == 'manager' ||
            cleanRole == 'quản lý' ||
            cleanRole == 'quan ly')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Quản lý không được phép gán vai trò Quản lý'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await StaffService.updateRole(
        storeId: session!.storeId!,
        userId: widget.member.userId,
        newRole: _role,
        changedByUserId: session.userId,
        oldRole: widget.member.role,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      Navigator.pop(context);
      widget.onChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Đã cập nhật vai trò'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '❌ Lỗi: ${e.toString().replaceAll('Exception: ', '').replaceAll('StateError: ', '')}',
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // Chủ quán đổi tên nhân viên (máy chủ kiểm lại mọi điều kiện). Xong thì đóng bảng chi tiết + tải lại danh sách
  // để mọi chỗ hiện tên mới.
  Future<void> _renameStaff() async {
    final storeId = ref.read(sessionProvider)?.storeId;
    if (storeId == null || storeId.isEmpty) return;
    final m = widget.member;
    final newName = await showStaffNameDialog(
      context,
      storeId: storeId,
      userId: m.userId,
      currentName: m.name,
    );
    if (newName == null || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    widget.onChanged();
    messenger?.showSnackBar(
      SnackBar(content: Text('Đã đổi tên thành "$newName".')),
    );
  }

  // Chủ quán đặt mật khẩu mới cho nhân viên (máy chủ kiểm lại mọi điều kiện)
  Future<void> _resetPassword() async {
    final storeId = ref.read(sessionProvider)?.storeId;
    if (storeId == null || storeId.isEmpty) return;
    final m = widget.member;
    final ok = await showStaffPasswordDialog(
      context,
      storeId: storeId,
      userId: m.userId,
      staffName: m.name.isEmpty ? 'nhân viên' : m.name,
    );
    if (!ok || !mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          'Đã đặt mật khẩu mới cho ${m.name.isEmpty ? 'nhân viên' : m.name}. '
          'Báo mật khẩu mới trực tiếp cho nhân viên.',
        ),
      ),
    );
  }

  void _confirmRemove() {
    // ‼️ FIX Bug #29: double guard — không bao giờ xóa chủ quán
    if (widget.member.isOwner) return;
    final session = ref.read(sessionProvider);
    final callerRole = session?.role.toLowerCase().trim() ?? '';
    final isCallerOwner = session?.isOwner == true ||
        callerRole == 'owner' ||
        callerRole == 'chủ quán' ||
        callerRole == 'chu quan';
    final targetRole = widget.member.role.toLowerCase().trim();

    if (!isCallerOwner &&
        (targetRole == 'manager' ||
            targetRole == 'quản lý' ||
            targetRole == 'quan ly')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Quản lý không được phép xóa Quản lý khác'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final targetUserId = widget.member.userId;
    final targetName = widget.member.name;

    showDialog(
      context: context,
      builder: (ctx) {
        bool isDeleting = false;
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: Text(
                'Xoá $targetName?',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              content: Text(
                'Nhân viên $targetName ($targetUserId) sẽ không còn truy cập quán này.',
              ),
              actions: [
                TextButton(
                  onPressed: isDeleting ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Huỷ'),
                ),
                ElevatedButton(
                  onPressed: isDeleting
                      ? null
                      : () async {
                          setDialogState(() => isDeleting = true);
                          try {
                            final session = ref.read(sessionProvider);
                            await StaffService.removeStaff(
                              storeId: session!.storeId!,
                              userId: targetUserId,
                              removedByUserId: session.userId,
                              staffName: targetName,
                            );
                            if (!mounted) return;
                            Navigator.pop(dialogCtx);
                            Navigator.pop(context);
                            widget.onChanged();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('✅ Đã xoá nhân viên $targetName'),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          } catch (e) {
                            if (dialogCtx.mounted)
                              setDialogState(() => isDeleting = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '❌ Lỗi: ${e.toString().replaceAll('Exception: ', '')}',
                                  ),
                                  backgroundColor: Colors.red,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: isDeleting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Xoá'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _fmtDate(String iso) {
    try {
      final d = DateTime.parse(iso);
      return DateFormat('dd/MM/yyyy').format(d);
    } catch (_) {
      return iso;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 2: CHẤM CÔNG
// ─────────────────────────────────────────────────────────────────────────────
class _ShiftsTab extends ConsumerStatefulWidget {
  final bool isManager;
  const _ShiftsTab({required this.isManager});
  @override
  ConsumerState<_ShiftsTab> createState() => _ShiftsTabState();
}

class _ShiftsTabState extends ConsumerState<_ShiftsTab> {
  late DateTime _selectedMonth;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month);
  }

  void _prevMonth() => setState(
    () => _selectedMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month - 1,
    ),
  );

  void _nextMonth() => setState(
    () => _selectedMonth = DateTime(
      _selectedMonth.year,
      _selectedMonth.month + 1,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final shiftsAsync = ref.watch(_shiftsProvider);
    final monthlyAsync = ref.watch(_monthlyShiftsProvider(_selectedMonth));
    ref.watch(sessionProvider); // watch để rebuild khi session thay đổi

    final now = DateTime.now();
    final isThisMonth =
        _selectedMonth.year == now.year && _selectedMonth.month == now.month;
    final monthLabel = 'Tháng ${_selectedMonth.month}/${_selectedMonth.year}';
    final isManager = widget.isManager;

    return CustomScrollView(
      slivers: [
        // ── Card chấm công ──
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: _ClockCard(),
          ),
        ),
        // ── Thống kê tháng ──
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _kBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                children: [
                  // ── Header tháng ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.bar_chart_rounded,
                          size: 16,
                          color: _kNavy,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Thống kê $monthLabel',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _kNavy,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                            Icons.chevron_left_rounded,
                            size: 20,
                          ),
                          onPressed: _prevMonth,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          color: _kMuted,
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: isThisMonth ? _kBorder : _kMuted,
                          ),
                          onPressed: isThisMonth ? null : _nextMonth,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  // ── Số liệu ──
                  monthlyAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(
                        child: SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                    error: (_, __) => const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Không tải được dữ liệu',
                        style: TextStyle(color: _kMuted, fontSize: 13),
                      ),
                    ),
                    data: (monthShifts) {
                      final done = monthShifts.where((s) => !s.isOpen).toList();
                      final totalMins = done.fold<int>(
                        0,
                        (sum, s) => sum + s.duration.inMinutes,
                      );
                      final totalH = totalMins / 60.0;
                      final cntDone = done.length;
                      final cntOpen = monthShifts.where((s) => s.isOpen).length;
                      final uniqueStaff = monthShifts
                          .map((s) => s.userId)
                          .toSet()
                          .length;

                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            _StatItem(
                              icon: Icons.schedule_rounded,
                              color: const Color(0xFF1D4ED8),
                              value: '${totalH.toStringAsFixed(1)}h',
                              label: 'Giờ làm',
                            ),
                            Container(
                              width: 1,
                              height: 44,
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              color: _kBorder,
                            ),
                            _StatItem(
                              icon: Icons.calendar_view_week_rounded,
                              color: const Color(0xFF065F46),
                              value: '$cntDone ca',
                              label: cntOpen > 0
                                  ? '+$cntOpen đang mở'
                                  : 'hoàn thành',
                            ),
                            Container(
                              width: 1,
                              height: 44,
                              margin: const EdgeInsets.symmetric(horizontal: 8),
                              color: _kBorder,
                            ),
                            _StatItem(
                              icon: isManager
                                  ? Icons.people_rounded
                                  : Icons.access_time_rounded,
                              color: const Color(0xFF92400E),
                              value: isManager
                                  ? '$uniqueStaff NV'
                                  : (cntDone > 0
                                        ? '${(totalH / cntDone).toStringAsFixed(1)}h'
                                        : '—'),
                              label: isManager ? 'có ca tháng này' : 'TB/ca',
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        // ── Tiêu đề lịch sử ──
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                const Icon(Icons.history_rounded, size: 16, color: _kMuted),
                const SizedBox(width: 6),
                Text(
                  isManager
                      ? 'Lịch sử toàn bộ nhân viên'
                      : 'Lịch sử ca của bạn',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _kMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        // ── Danh sách ca ──
        shiftsAsync.when(
          loading: () => const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 32),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
          error: (e, _) =>
              SliverToBoxAdapter(child: Center(child: Text('Lỗi: $e'))),
          data: (shifts) => shifts.isEmpty
              ? const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: Center(
                      child: Text(
                        'Chưa có ca làm việc nào',
                        style: TextStyle(color: _kMuted),
                      ),
                    ),
                  ),
                )
              : SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (_, i) =>
                          _ShiftCard(shift: shifts[i], showName: isManager),
                      childCount: shifts.length,
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _StatItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;
  const _StatItem({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color, size: 18),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w900,
            color: color,
          ),
        ),
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: _kMuted),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// CLOCK IN / OUT CARD — Card chính với timer đếm giờ
// ─────────────────────────────────────────────────────────────────────────────
class _ClockCard extends ConsumerStatefulWidget {
  const _ClockCard();
  @override
  ConsumerState<_ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends ConsumerState<_ClockCard> {
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  bool _loading = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer(DateTime clockIn) {
    _timer?.cancel();
    _elapsed = DateTime.now().difference(clockIn);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted)
        setState(() => _elapsed = DateTime.now().difference(clockIn));
    });
  }

  String _formatElapsed(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0)
      return '${h}g ${m.toString().padLeft(2, '0')}p ${s.toString().padLeft(2, '0')}s';
    return '${m.toString().padLeft(2, '0')}p ${s.toString().padLeft(2, '0')}s';
  }

  Future<void> _clockIn() async {
    final session = ref.read(sessionProvider);
    if (session?.storeId == null) return;
    setState(() => _loading = true);
    await StaffService.clockIn(session!.userId, session.storeId!);
    if (!mounted) return;
    setState(() => _loading = false);
    ref.invalidate(_openShiftProvider);
    ref.invalidate(_shiftsProvider);
    ref.invalidate(_staffListProvider);
    HapticFeedback.mediumImpact();
  }

  Future<void> _clockOut(String shiftId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Kết thúc ca?',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        content: Text('Thời gian làm: ${_formatElapsed(_elapsed)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Tiếp tục làm'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: _kOrange,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('Kết thúc ca'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _loading = true);
    await StaffService.clockOut(shiftId);
    _timer?.cancel();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _elapsed = Duration.zero;
    });
    ref.invalidate(_openShiftProvider);
    ref.invalidate(_shiftsProvider);
    ref.invalidate(_staffListProvider);
    HapticFeedback.mediumImpact();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('✅ Ca làm việc đã kết thúc'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final openAsync = ref.watch(_openShiftProvider);

    return openAsync.when(
      loading: () => _buildShell(
        child: const Center(
          child: SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(
              color: Colors.white,
              strokeWidth: 2,
            ),
          ),
        ),
      ),
      error: (_, __) => const SizedBox.shrink(),
      data: (shift) {
        final isClockedIn = shift != null;

        // Bắt timer khi phát hiện ca đang mở
        if (isClockedIn) {
          // ‼️ FIX: parse UTC → toLocal để tính elapsed đúng với DateTime.now() (local)
          final clockIn = DateTime.parse(shift['clock_in'] as String).toLocal();
          if (_timer == null || !_timer!.isActive) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _startTimer(clockIn),
            );
          }
        } else {
          _timer?.cancel();
        }

        return _buildShell(
          isClockedIn: isClockedIn,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Icon + trạng thái
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isClockedIn ? Icons.timer_rounded : Icons.login_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isClockedIn ? 'Đang trong ca' : 'Chưa bắt đầu ca',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (isClockedIn)
                        Text(
                          _formatElapsed(_elapsed),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1,
                          ),
                        )
                      else
                        const Text(
                          'Nhấn để bắt đầu ca làm việc',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              if (isClockedIn) ...[
                const SizedBox(height: 6),
                Text(
                  'Bắt đầu lúc ${DateFormat('HH:mm').format(DateTime.parse(shift['clock_in'] as String).toLocal())}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              // Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _loading
                      ? null
                      : () {
                          if (isClockedIn)
                            _clockOut(shift['id'] as String);
                          else
                            _clockIn();
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isClockedIn ? _kOrange : Colors.white,
                    foregroundColor: isClockedIn ? Colors.white : _kNavy,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: _loading
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          isClockedIn
                              ? Icons.logout_rounded
                              : Icons.login_rounded,
                          size: 18,
                        ),
                  label: Text(
                    isClockedIn ? 'Kết thúc ca' : 'Bắt đầu ca',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildShell({required Widget child, bool isClockedIn = false}) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isClockedIn
              ? [const Color(0xFF065F46), const Color(0xFF047857)]
              : [const Color(0xFF1C2151), const Color(0xFF2D3180)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: (isClockedIn ? const Color(0xFF065F46) : _kNavy).withValues(
              alpha: 0.4,
            ),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _ShiftCard extends ConsumerStatefulWidget {
  final ShiftRecord shift;
  final bool showName; // true = manager view (hiện tên + nút sửa)
  const _ShiftCard({required this.shift, required this.showName});
  @override
  ConsumerState<_ShiftCard> createState() => _ShiftCardState();
}

class _ShiftCardState extends ConsumerState<_ShiftCard> {
  bool _saving = false;

  Future<void> _editShift(BuildContext ctx) async {
    final s = widget.shift;
    DateTime newIn = s.clockIn.toLocal();
    DateTime newOut = (s.clockOut ?? DateTime.now()).toLocal();

    // Dialog sửa giờ
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder: (dctx) => _EditShiftDialog(
        initialIn: newIn,
        initialOut: newOut,
        isOpen: s.isOpen,
        onChanged: (ci, co) {
          newIn = ci;
          newOut = co;
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    await StaffService.updateShift(
      s.id,
      clockIn: newIn,
      clockOut: s.isOpen ? null : newOut,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    // Refresh dữ liệu
    ref.invalidate(_shiftsProvider);
    ref.invalidate(
      _monthlyShiftsProvider(DateTime(s.clockIn.year, s.clockIn.month)),
    );
    ScaffoldMessenger.of(ctx).showSnackBar(
      const SnackBar(
        content: Text('✅ Đã cập nhật giờ ca'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.shift;
    final fmt = DateFormat('HH:mm');
    final dateFmt = DateFormat('dd/MM/yyyy');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: s.isOpen
                  ? const Color(0xFF22C55E).withValues(alpha: 0.1)
                  : _kNavy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: _saving
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    s.isOpen ? Icons.login_rounded : Icons.access_time_rounded,
                    color: s.isOpen ? const Color(0xFF22C55E) : _kNavy,
                    size: 22,
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.showName)
                  Text(
                    s.userName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _kNavy,
                    ),
                  ),
                Text(
                  dateFmt.format(s.clockIn),
                  style: const TextStyle(fontSize: 12, color: _kMuted),
                ),
                Text(
                  '${fmt.format(s.clockIn)} → ${s.clockOut != null ? fmt.format(s.clockOut!) : "Đang làm"}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _kNavy,
                  ),
                ),
              ],
            ),
          ),
          // Nút sửa — chỉ manager, không sửa ca đang mở
          if (widget.showName && !s.isOpen) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _saving ? null : () => _editShift(context),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: _kNavy.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.edit_rounded, size: 14, color: _kNavy),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: s.isOpen
                  ? const Color(0xFF22C55E).withValues(alpha: 0.12)
                  : _kNavy.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              s.isOpen ? 'Đang ca' : s.durationStr,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: s.isOpen ? const Color(0xFF22C55E) : _kNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// EDIT SHIFT DIALOG — Manager sửa giờ vào/ra
// ─────────────────────────────────────────────────────────────────────────────
class _EditShiftDialog extends StatefulWidget {
  final DateTime initialIn;
  final DateTime initialOut;
  final bool isOpen;
  final void Function(DateTime ci, DateTime co) onChanged;
  const _EditShiftDialog({
    required this.initialIn,
    required this.initialOut,
    required this.isOpen,
    required this.onChanged,
  });
  @override
  State<_EditShiftDialog> createState() => _EditShiftDialogState();
}

class _EditShiftDialogState extends State<_EditShiftDialog> {
  late DateTime _ci;
  late DateTime _co;

  static const _kNavy = Color(0xFF1E1C5E);

  @override
  void initState() {
    super.initState();
    _ci = widget.initialIn;
    _co = widget.initialOut;
  }

  Future<void> _pickTime(BuildContext ctx, bool isIn) async {
    final init = isIn ? _ci : _co;
    final picked = await showFnbTimePicker(
      context: ctx,
      initialTime: TimeOfDay(hour: init.hour, minute: init.minute),
      title: isIn ? 'Sửa giờ vào ca' : 'Sửa giờ ra ca',
      subtitle: 'Chọn nhanh bằng bánh xe hoặc gõ trực tiếp theo giờ 24h',
      isEndPicker: !isIn,
      referenceStartTime: isIn
          ? null
          : TimeOfDay(hour: _ci.hour, minute: _ci.minute),
      pairedEndTime: isIn
          ? TimeOfDay(hour: _co.hour, minute: _co.minute)
          : null,
      accentColor: _kNavy,
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isIn) {
        _ci = DateTime(
          _ci.year,
          _ci.month,
          _ci.day,
          picked.hour,
          picked.minute,
        );
      } else {
        _co = DateTime(
          _co.year,
          _co.month,
          _co.day,
          picked.hour,
          picked.minute,
        );
      }
    });
    widget.onChanged(_ci, _co);
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('HH:mm dd/MM');
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: const [
          Icon(Icons.edit_calendar_rounded, color: _kNavy, size: 20),
          SizedBox(width: 8),
          Text(
            'Sửa giờ ca',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Giờ vào
          _TimeRow(
            label: 'Giờ vào',
            icon: Icons.login_rounded,
            time: fmt.format(_ci),
            color: const Color(0xFF065F46),
            onTap: () => _pickTime(context, true),
          ),
          const SizedBox(height: 12),
          // Giờ ra (ẩn khi ca chưa đóng)
          if (!widget.isOpen)
            _TimeRow(
              label: 'Giờ ra',
              icon: Icons.logout_rounded,
              time: fmt.format(_co),
              color: const Color(0xFFB45309),
              onTap: () => _pickTime(context, false),
            ),
          if (_ci.isAfter(_co) && !widget.isOpen) ...[
            const SizedBox(height: 8),
            const Text(
              '⚠️ Giờ vào phải trước giờ ra',
              style: TextStyle(fontSize: 12, color: Colors.red),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Huỷ'),
        ),
        ElevatedButton(
          onPressed: (!widget.isOpen && _ci.isAfter(_co))
              ? null
              : () => Navigator.pop(context, true),
          style: ElevatedButton.styleFrom(
            backgroundColor: _kNavy,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}

class _TimeRow extends StatelessWidget {
  final String label, time;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _TimeRow({
    required this.label,
    required this.time,
    required this.icon,
    required this.color,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Text(
            time,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.edit_rounded,
            size: 14,
            color: color.withValues(alpha: 0.5),
          ),
        ],
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// TAB 2: PHÂN QUYỀN — Embedded role list, tap → _RoleCard sheet
// ─────────────────────────────────────────────────────────────────────────────
class _PermissionsTab extends ConsumerWidget {
  const _PermissionsTab();

  static const _iconMap = <String, IconData>{
    // Nhân viên & quản lý
    'badge': Icons.badge_rounded,
    'manage_accounts': Icons.manage_accounts_rounded,
    'support_agent': Icons.support_agent_rounded,
    'security': Icons.security_rounded,
    'supervisor': Icons.supervisor_account_rounded,
    'person': Icons.person_rounded,
    'people': Icons.people_rounded,
    'groups': Icons.groups_rounded,
    // F&B
    'kitchen': Icons.local_fire_department_rounded,
    'local_cafe': Icons.local_cafe_rounded,
    'restaurant': Icons.restaurant_rounded,
    'room_service': Icons.room_service_rounded,
    'lunch_dining': Icons.lunch_dining_rounded,
    'bakery': Icons.bakery_dining_rounded,
    'ramen': Icons.ramen_dining_rounded,
    'wine_bar': Icons.wine_bar_rounded,
    'local_bar': Icons.local_bar_rounded,
    'icecream': Icons.icecream_rounded,
    'cake': Icons.cake_rounded,
    // Bán hàng & thu ngân
    'point_of_sale': Icons.point_of_sale_rounded,
    'storefront': Icons.storefront_rounded,
    'shopping_cart': Icons.shopping_cart_rounded,
    'receipt': Icons.receipt_long_rounded,
    'payments': Icons.payments_rounded,
    'local_atm': Icons.local_atm_rounded,
    // Kho & vận chuyển
    'inventory': Icons.inventory_2_rounded,
    'warehouse': Icons.warehouse_rounded,
    'delivery': Icons.delivery_dining_rounded,
    'local_shipping': Icons.local_shipping_rounded,
    'forklift': Icons.warehouse_rounded,
    // Bàn & dịch vụ
    'table_bar': Icons.table_bar_rounded,
    'chair': Icons.chair_rounded,
    'cleaning': Icons.cleaning_services_rounded,
    // Kỹ thuật & khác
    'build': Icons.build_rounded,
    'handyman': Icons.handyman_rounded,
    'plumbing': Icons.plumbing_rounded,
    'electrical': Icons.electrical_services_rounded,
    'computer': Icons.computer_rounded,
    'design_services': Icons.design_services_rounded,
    // Chung
    'star': Icons.star_rounded,
    'diamond': Icons.diamond_rounded,
    'emoji_events': Icons.emoji_events_rounded,
    'school': Icons.school_rounded,
    'medical': Icons.medical_services_rounded,
    'sports': Icons.sports_rounded,
  };


  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rolesAsync = ref.watch(storeRolesProvider);
    final session = ref.watch(sessionProvider);

    return rolesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Lỗi: $e')),
      data: (roles) {
        if (roles.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 56,
                  color: Colors.grey.shade300,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Chưa có vai trò nào',
                  style: TextStyle(fontWeight: FontWeight.w700, color: _kMuted),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Nhấn "Quản lý vai trò" để tạo mới',
                  style: TextStyle(fontSize: 12, color: _kMuted),
                ),
              ],
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          children: [
            // ── Header vai trò ──
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF1C2151), Color(0xFF2D3180)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.shield_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${roles.length} vai trò đang hoạt động',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const Text(
                        'Nhấn vào vai trò để chỉnh module',
                        style: TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            ...roles.map((r) {
              final color = r.colorValue;
              final iconData = _iconMap[r.icon] ?? Icons.badge_rounded;
              return GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const RoleManagerScreen()),
                ).then((_) => ref.invalidate(storeRolesProvider)),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.05),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: IntrinsicHeight(
                      child: Row(
                        children: [
                          Container(width: 4, color: color),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: color.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Icon(
                                          iconData,
                                          color: color,
                                          size: 18,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              r.name,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: color,
                                              ),
                                            ),
                                            Text(
                                              '${r.modules.where(kRoleModuleNames.containsKey).length}/${kRoleModuleNames.length} module',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: color.withValues(
                                                  alpha: 0.75,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color.withValues(alpha: 0.1),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'Chỉnh',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: color,
                                              ),
                                            ),
                                            const SizedBox(width: 3),
                                            Icon(
                                              Icons.tune_rounded,
                                              size: 12,
                                              color: color,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (r.modules.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children:
                                          r.modules
                                              .take(5)
                                              .map(
                                                (m) => Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: color.withValues(
                                                      alpha: 0.08,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    kRoleModuleNames[m]?.$1 ?? m,
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: color,
                                                    ),
                                                  ),
                                                ),
                                              )
                                              .toList()
                                            ..addAll(
                                              r.modules.length > 5
                                                  ? [
                                                      Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 3,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: Colors
                                                              .grey
                                                              .shade100,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                6,
                                                              ),
                                                        ),
                                                        child: Text(
                                                          '+${r.modules.length - 5}',
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 10,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: _kMuted,
                                                              ),
                                                        ),
                                                      ),
                                                    ]
                                                  : [],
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
            }),

            // ── Hành động nhạy cảm ──────────────────────────────────────────
            const SizedBox(height: 24),
            _ActionPermsSection(storeId: session?.storeId ?? ''),

            // ── Khung giờ & Ca làm việc (thiết kế lại F&B thực tế) ─────────
            const SizedBox(height: 24),
            _ShiftScheduleSection(storeId: session?.storeId ?? ''),
          ],
        );
      },
    );
  }
}

Future<void> _showShiftEditorSheet({
  required BuildContext context,
  required String storeId,
  ShiftConfig? existing,
  required List<ShiftConfig> existingShifts,
  required VoidCallback onSaved,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 640;
  final sheet = _ShiftFormSheet(
    storeId: storeId,
    existing: existing,
    existingShifts: existingShifts,
    onSaved: onSaved,
    isDialog: isWide,
  );
  if (isWide) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 740),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: sheet,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => sheet,
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// SECTION: KHUNG GIỜ & CA LÀM VIỆC (F&B Thực Tế)
// ─────────────────────────────────────────────────────────────────────────────
class _ShiftScheduleSection extends ConsumerStatefulWidget {
  final String storeId;
  const _ShiftScheduleSection({required this.storeId});

  @override
  ConsumerState<_ShiftScheduleSection> createState() =>
      _ShiftScheduleSectionState();
}

class _ShiftScheduleSectionState extends ConsumerState<_ShiftScheduleSection> {
  bool _applyingPack = false;

  Future<void> _applyTemplatePack(List<ShiftConfig> currentShifts) async {
    final pack = await showFnbShiftTemplatePicker(
      context: context,
      existingShiftCount: currentShifts.length,
    );
    if (pack == null || !mounted) return;

    if (currentShifts.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: Text(
            'Áp dụng "${pack.title}"?',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _kNavy,
            ),
          ),
          content: Text(
            'Hệ thống sẽ ẩn ${currentShifts.length} ca hiện tại và tạo mới ${pack.shifts.length} ca theo mẫu này. Nhân viên từng gắn ca cũ sẽ cần xếp lại vào ca mới.',
            style: const TextStyle(fontSize: 13.5, height: 1.45),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Huỷ'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _kNavy),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Áp dụng mẫu'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _applyingPack = true);
    try {
      for (final old in currentShifts) {
        await ShiftConfigService.deleteShift(old.id);
      }
      for (var i = 0; i < pack.shifts.length; i++) {
        final s = pack.shifts[i];
        await ShiftConfigService.createShift(
          storeId: widget.storeId,
          name: s.name,
          startHour: s.startHour,
          startMinute: s.startMinute,
          endHour: s.endHour,
          endMinute: s.endMinute,
          color: s.color,
          sortOrder: i,
        );
      }
      ref.invalidate(_shiftConfigsProvider);
      ref.invalidate(_staffListProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Đã áp dụng mẫu "${pack.title}"'),
            backgroundColor: _kNavy,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (err, st) {
      AppLogger.error(
        'nhan_vien_screen',
        'Lỗi áp dụng mẫu ca làm việc: $err',
        err,
        st,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Áp dụng mẫu ca thất bại. Hãy chụp lại báo chủ app.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _applyingPack = false);
    }
  }

  Future<void> _assignStaffForShift(
    ShiftConfig shift,
    List<StaffMember> allStaff,
    Map<String, ShiftConfig> shiftsById,
  ) async {
    final beforeIds = allStaff
        .where((m) => !m.isOwner && m.shiftConfigId == shift.id)
        .map((m) => m.userId)
        .toSet();
    final nextIds = await showMultiStaffShiftAssignSheet(
      context: context,
      shift: shift,
      allStaff: allStaff,
      shiftsById: shiftsById,
    );
    if (nextIds == null || !mounted) return;

    final toAdd = nextIds.difference(beforeIds);
    final toRemove = beforeIds.difference(nextIds);
    if (toAdd.isEmpty && toRemove.isEmpty) return;

    try {
      await Future.wait([
        for (final uid in toAdd)
          ShiftConfigService.assignShiftToStaff(
            storeId: widget.storeId,
            userId: uid,
            shiftConfigId: shift.id,
          ),
        for (final uid in toRemove)
          ShiftConfigService.assignShiftToStaff(
            storeId: widget.storeId,
            userId: uid,
            shiftConfigId: null,
          ),
      ]);
      ref.invalidate(_staffListProvider);
      ref.invalidate(_shiftConfigsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '✅ Đã cập nhật phân ca "${shift.name}" (${nextIds.length} nhân viên)',
            ),
            backgroundColor: _kNavy,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (err, st) {
      AppLogger.error(
        'nhan_vien_screen',
        'Lỗi gán nhân viên vào ca: $err',
        err,
        st,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Lưu phân ca thất bại. Hãy chụp lại báo chủ app.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final shiftsAsync = ref.watch(_shiftConfigsProvider);
    final staffAsync = ref.watch(_staffListProvider);
    final allStaff = staffAsync.value ?? const <StaffMember>[];
    final nonOwnerStaff = allStaff.where((m) => !m.isOwner).toList();
    final shifts = shiftsAsync.value ?? const <ShiftConfig>[];
    final shiftsById = {for (final s in shifts) s.id: s};
    final assignedStaffCount = nonOwnerStaff
        .where(
          (m) =>
              m.shiftConfigId != null && shiftsById.containsKey(m.shiftConfigId),
        )
        .length;
    final unassignedStaffCount = nonOwnerStaff.length - assignedStaffCount;
    final now = DateTime.now();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header đồng bộ với khối Hành động nhạy cảm ──
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF0F4C75), Color(0xFF1C2151)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.schedule_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Khung giờ & Ca làm việc',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Chia giờ mở quán, xếp nhân viên & lọc việc Vận Hành',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const ShiftInfoHintButton(
                      title: 'Khung giờ & Ca làm việc',
                      whatIsIt:
                          'Chia giờ hoạt động trong ngày thành các ca cụ thể (VD: Ca Sáng 07:00–12:00, Ca Chiều 12:00–17:00, Ca Tối 17:00–22:00) và gán nhân viên phụ trách từng ca. Module Vận Hành sẽ tự hiện đúng checklist công việc theo ca đang chạy.',
                      tip:
                          'Bấm "Mẫu chia ca F&B" để áp nhanh bộ 2 ca / 3 ca / Ca gãy phù hợp quán, sau đó bấm "Xếp NV" trên từng ca. Lưu ý: chấm công & tính lương vẫn theo giờ bấm Vào ca / Ra ca thực tế của nhân viên.',
                      darkBackground: true,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _HeaderStatPill(
                      icon: Icons.layers_rounded,
                      label: '${shifts.length} ca đang dùng',
                    ),
                    _HeaderStatPill(
                      icon: Icons.groups_rounded,
                      label:
                          '$assignedStaffCount/${nonOwnerStaff.length} NV đã xếp ca',
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ── Body ──
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Hàng nút hành động: Mẫu chia ca F&B + Thêm ca
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _applyingPack
                            ? null
                            : () => _applyTemplatePack(shifts),
                        icon: _applyingPack
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 16),
                        label: const Text(
                          'Mẫu chia ca F&B',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _kNavy,
                          side: const BorderSide(color: Color(0xFFCBD2E6)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _applyingPack
                          ? null
                          : () => _showShiftEditorSheet(
                              context: context,
                              storeId: widget.storeId,
                              existingShifts: shifts,
                              onSaved: () =>
                                  ref.invalidate(_shiftConfigsProvider),
                            ),
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text(
                        'Thêm ca',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: _kOrange,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                shiftsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Không thể tải danh sách ca làm việc.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              ref.invalidate(_shiftConfigsProvider),
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  ),
                  data: (list) {
                    if (list.isEmpty) {
                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: _kCream,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFED7AA)),
                        ),
                        child: const Column(
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 30,
                              color: _kOrange,
                            ),
                            SizedBox(height: 6),
                            Text(
                              'Chưa có ca làm việc nào',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: _kNavy,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Bấm "Mẫu chia ca F&B" để tạo nhanh 2 ca hoặc 3 ca chuẩn, hoặc tự thêm ca riêng.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, color: _kMuted),
                            ),
                          ],
                        ),
                      );
                    }

                    return Column(
                      children: [
                        ShiftTimelineOverviewBar(
                          shifts: list,
                          now: now,
                          unassignedStaffCount: unassignedStaffCount,
                        ),
                        const SizedBox(height: 12),
                        ...list.map((s) {
                          final assigned = nonOwnerStaff
                              .where((m) => m.shiftConfigId == s.id)
                              .toList();
                          return _ShiftConfigCard(
                            shift: s,
                            assignedStaff: assigned,
                            isCurrentShift: s.isCurrentShift(now),
                            onAssignStaff: () =>
                                _assignStaffForShift(s, allStaff, shiftsById),
                            onEdit: () => _showShiftEditorSheet(
                              context: context,
                              storeId: s.storeId,
                              existing: s,
                              existingShifts: list,
                              onSaved: () =>
                                  ref.invalidate(_shiftConfigsProvider),
                            ),
                            onDelete: () async {
                              try {
                                await ShiftConfigService.deleteShift(s.id);
                                ref.invalidate(_shiftConfigsProvider);
                                ref.invalidate(_staffListProvider);
                              } catch (err, st) {
                                AppLogger.error(
                                  'nhan_vien_screen',
                                  'Lỗi xoá ca làm việc: $err',
                                  err,
                                  st,
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Xoá ca thất bại. Hãy chụp lại báo chủ app.',
                                      ),
                                      backgroundColor: Colors.red,
                                    ),
                                  );
                                }
                              }
                            },
                          );
                        }),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderStatPill extends StatelessWidget {
  final IconData icon;
  final String label;
  const _HeaderStatPill({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WIDGET: SHIFT CONFIG CARD (hiện rõ thời lượng, ca đang chạy, danh sách NV & xác nhận xoá)
// ─────────────────────────────────────────────────────────────────────────────
class _ShiftConfigCard extends StatelessWidget {
  final ShiftConfig shift;
  final List<StaffMember> assignedStaff;
  final bool isCurrentShift;
  final VoidCallback onAssignStaff;
  final VoidCallback onEdit;
  final Future<void> Function() onDelete;

  const _ShiftConfigCard({
    required this.shift,
    required this.assignedStaff,
    required this.isCurrentShift,
    required this.onAssignStaff,
    required this.onEdit,
    required this.onDelete,
  });

  Future<void> _confirmAndDelete(BuildContext context) async {
    final staffNote = assignedStaff.isEmpty
        ? 'Thao tác này sẽ ẩn ca "${shift.name}" khỏi danh sách.'
        : 'Hiện có ${assignedStaff.length} nhân viên đang thuộc ca "${shift.name}". Sau khi xoá, các nhân viên này sẽ chuyển về chưa xếp ca.';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          'Xoá ca "${shift.name}"?',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: _kNavy,
          ),
        ),
        content: Text(
          staffNote,
          style: const TextStyle(fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Huỷ'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xoá ca'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = shift.colorValue;
    final mins = shiftDurationMinutes(
      shift.startHour,
      shift.startMinute,
      shift.endHour,
      shift.endMinute,
    );
    final overnight = isOvernightShift(
      shift.startHour,
      shift.startMinute,
      shift.endHour,
      shift.endMinute,
    );
    final shiftIcon = iconForShiftTime(
      shift.startHour,
      shift.startMinute,
      shift.endHour,
      shift.endMinute,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(
          color: isCurrentShift ? c.withValues(alpha: 0.5) : _kBorder,
          width: isCurrentShift ? 1.5 : 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: c),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Hàng 1: Icon + Tên + Badge đang trực + Nút Sửa/Xoá
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: c.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(shiftIcon, color: c, size: 19),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      shift.name,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: _kNavy,
                                      ),
                                    ),
                                    if (isCurrentShift)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFECFDF5),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFFA7F3D0),
                                          ),
                                        ),
                                        child: const Text(
                                          'Đang trực',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F9D69),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      shift.timeLabel,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: c,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF3F4F6),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        formatShiftDuration(mins),
                                        style: const TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: _kNavy,
                                        ),
                                      ),
                                    ),
                                    if (overnight)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFFFFBEB),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: const Color(0xFFFDE68A),
                                          ),
                                        ),
                                        child: const Text(
                                          'Qua đêm',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: Color(0xFFB45309),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Sửa ca',
                            icon: const Icon(
                              Icons.edit_rounded,
                              size: 18,
                              color: _kNavy,
                            ),
                            onPressed: onEdit,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Xoá ca',
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: Colors.red.shade400,
                            ),
                            onPressed: () => _confirmAndDelete(context),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      // Hàng 2: Danh sách nhân viên trong ca + nút Xếp NV
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0xFFE5E7F0),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: assignedStaff.isEmpty
                                  ? const Text(
                                      'Chưa có nhân viên phụ trách ca này',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFFB45309),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    )
                                  : Wrap(
                                      spacing: 5,
                                      runSpacing: 5,
                                      children: assignedStaff.map((m) {
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            border: Border.all(
                                              color: c.withValues(alpha: 0.3),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 16,
                                                height: 16,
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(
                                                  color: c.withValues(
                                                    alpha: 0.15,
                                                  ),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Text(
                                                  m.name.isNotEmpty
                                                      ? m.name[0].toUpperCase()
                                                      : '?',
                                                  style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: c,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                m.name,
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: _kNavy,
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }).toList(),
                                    ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: onAssignStaff,
                              icon: Icon(
                                assignedStaff.isEmpty
                                    ? Icons.person_add_alt_1_rounded
                                    : Icons.group_rounded,
                                size: 14,
                              ),
                              label: Text(
                                assignedStaff.isEmpty
                                    ? 'Xếp NV'
                                    : 'Xếp NV (${assignedStaff.length})',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c,
                                side: BorderSide(
                                  color: c.withValues(alpha: 0.45),
                                ),
                                backgroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(0, 32),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
// ACTION PERMISSIONS SECTION
// Phần kiểm soát hành động nhạy cảm trong từng module (action-level)
// ─────────────────────────────────────────────────────────────────────────────
class _ActionPermsSection extends ConsumerStatefulWidget {
  final String storeId;
  const _ActionPermsSection({required this.storeId});
  @override
  ConsumerState<_ActionPermsSection> createState() =>
      _ActionPermsSectionState();
}

class _ActionPermsSectionState extends ConsumerState<_ActionPermsSection> {
  // Dùng role.name làm key — khớp với session.role trong userActionPermsProvider
  String _selectedRoleName = '';
  Set<String> _enabledActions = {};
  bool _loading = false;
  bool _saving = false;
  bool _autoSelected = false; // Tránh auto-select chạy nhiều lần

  Future<void> _loadPermissions(String roleName) async {
    if (widget.storeId.isEmpty || roleName.isEmpty) return;
    setState(() => _loading = true);
    final perms = await StaffService.getActionPermissions(
      widget.storeId,
      roleName,
    );
    // Đổi vai trò nhanh: bỏ kết quả của vai trò cũ, kẻo lưu nhầm sang vai trò mới.
    if (roleName != _selectedRoleName) return;
    if (mounted)
      setState(() {
        _enabledActions = perms;
        _loading = false;
      });
  }

  Future<void> _save() async {
    final session = ref.read(sessionProvider);
    if (session?.userId == null || _selectedRoleName.isEmpty) return;
    setState(() => _saving = true);
    try {
      // Quyền có nhờ module mà công tắc đang tắt → lưu vào danh sách tắt (thắng quyền module).
      final modules = await StaffService.getModulePermissions(
          widget.storeId, _selectedRoleName);
      final derived = StaffService.deriveActionPermsFromModules(modules,
          roleName: _selectedRoleName);
      await StaffService.setActionPermissions(
        storeId: widget.storeId,
        role: _selectedRoleName,
        actions: _enabledActions,
        changedByUserId: session!.userId,
          denied: StaffService.computeDeniedActions(
              derived: derived, enabled: _enabledActions)
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: Colors.white,
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text('Đã lưu quyền cho "$_selectedRoleName"')),
              ],
            ),
            backgroundColor: const Color(0xFF1C2151),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e, st) {
      AppLogger.error('nhan_vien_screen', 'Lỗi lưu thông tin nhân viên: $e', e, st);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Lưu thông tin thất bại. Hãy chụp lại báo chủ app.'),
            backgroundColor: Colors.red,
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _onRoleChanged(String roleName) {
    if (_selectedRoleName == roleName) return;
    setState(() {
      _selectedRoleName = roleName;
      _enabledActions = {};
    });
    _loadPermissions(roleName);
  }

  @override
  Widget build(BuildContext context) {
    // ── Load vai trò thực từ DB (dynamic) — khớp với session.role ──
    final roles = ref.watch(storeRolesProvider).value ?? [];

    // Auto-select vai trò đầu tiên khi provider load xong lần đầu
    if (!_autoSelected && roles.isNotEmpty) {
      _autoSelected = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onRoleChanged(roles.first.name);
      });
    }

    // ── Lấy thông tin StoreRole đang chọn để lọc Lego modules ──
    final selectedRoleObj = roles.firstWhere(
      (r) => r.name == _selectedRoleName,
      orElse: () => StoreRole(
        id: '',
        storeId: '',
        name: '',
        icon: '',
        color: '#1C2151',
        modules: [],
      ),
    );
    final allowedModules = selectedRoleObj.modules
        .map((m) => m.toLowerCase().trim())
        .toSet();

    // Group actions by module group label (chỉ lấy hành động thuộc Module được cấp)
    final grouped = <String, List<String>>{};
    for (final key in kAllActions) {
      final modulePrefix = key.split('.').first.toLowerCase();
      // Nếu vai trò không sở hữu module Lego này thì không hiển thị công tắc nhạy cảm
      final isModuleAllowed =
          allowedModules.contains(modulePrefix) ||
          (modulePrefix == 'kho' && allowedModules.contains('kho_pro')) ||
          // Quyền printer.* đi kèm module 'bill_printer' (tiền tố khác tên module).
          (modulePrefix == 'printer' && allowedModules.contains('bill_printer')) ||
          // "Thanh toán hoá đơn" cũng có nhờ module Bàn → vai trò chỉ có Bàn vẫn phải tắt được.
          (key == 'pos.checkout' && allowedModules.contains('ban')) ||
          allowedModules.contains(key) ||
          StaffService.canonicalRole(selectedRoleObj.name) == 'owner';
      if (!isModuleAllowed) continue;

      final group = kActionMeta[key]?.$3 ?? 'Khác';
      grouped.putIfAbsent(group, () => []).add(key);
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFF1C2151), Color(0xFF3D2C8D)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.lock_person_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hành động nhạy cảm',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        'Kiểm soát điều nhân viên được làm',
                        style: TextStyle(color: Colors.white60, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Role picker — dynamic từ storeRoles ──
                const Text(
                  'Chọn vai trò',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kMuted,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 8),

                if (roles.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 14,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kBorder),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 15,
                          color: _kMuted,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Chưa có vai trò nào. Tạo vai trò trước.',
                            style: TextStyle(fontSize: 12, color: _kMuted),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: roles.map((role) {
                        final selected = _selectedRoleName == role.name;
                        final color = role.colorValue;
                        return GestureDetector(
                          onTap: () => _onRoleChanged(role.name),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? color.withValues(alpha: 0.12)
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected ? color : Colors.transparent,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: selected ? color : _kMuted,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  role.name,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: selected ? color : _kMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),

                const SizedBox(height: 16),

                // ── Action toggles grouped by module ──
                if (_loading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(),
                    ),
                  )
                else if (_selectedRoleName.isEmpty)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'Chọn một vai trò để cấu hình quyền.',
                        style: TextStyle(color: _kMuted, fontSize: 13),
                      ),
                    ),
                  )
                else if (const {
                      'owner',
                      'manager'
                    }.contains(StaffService.canonicalRole(_selectedRoleName)))
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                              'Chủ quán và Quản lý luôn có đủ mọi quyền — không tắt được ở đây.',
                              style: TextStyle(color: _kMuted, fontSize: 13)))
                    else
                  ...grouped.entries.map((entry) {
                    final groupName = entry.key;
                    final actions = entry.value;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 3,
                                height: 14,
                                decoration: BoxDecoration(
                                  color: _kNavy.withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                groupName,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: _kNavy,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.grey.shade50,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: _kBorder),
                          ),
                          child: Column(
                            children: actions.asMap().entries.map((e) {
                              final i = e.key;
                              final action = e.value;
                              final meta = kActionMeta[action]!;
                              final isLast = i == actions.length - 1;
                              final enabled = _enabledActions.contains(action);
                              return Column(
                                children: [
                                  InkWell(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() {
                                        if (enabled)
                                          _enabledActions.remove(action);
                                        else
                                          _enabledActions.add(action);
                                      });
                                    },
                                    borderRadius: BorderRadius.circular(14),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  meta.$1,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    color: enabled
                                                        ? _kNavy
                                                        : _kMuted,
                                                  ),
                                                ),
                                                Text(
                                                  meta.$2,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color: _kMuted)),
                                                      if (kActionLimitNotes[
                                                              action] !=
                                                          null)
                                                        Text(
                                                            kActionLimitNotes[
                                                                action]!,
                                                            style: const TextStyle(
                                                                fontSize: 11,
                                                                color: Color(
                                                                    0xFFB45309),
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          Switch.adaptive(
                                            value: enabled,
                                            activeThumbColor: _kNavy,
                                            activeTrackColor: _kNavy.withValues(
                                              alpha: 0.4,
                                            ),
                                            onChanged: (_) {
                                              HapticFeedback.selectionClick();
                                              setState(() {
                                                if (enabled) {
                                                  _enabledActions.remove(
                                                    action,
                                                  );
                                                } else {
                                                  _enabledActions.add(action);
                                                }
                                              });
                                            },
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (!isLast)
                                    Divider(
                                      height: 1,
                                      indent: 12,
                                      color: _kBorder.withValues(alpha: 0.5),
                                    ),
                                ],
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    );
                  }),

                const SizedBox(height: 8),

                // ── Save button ──
                if (_selectedRoleName.isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      onPressed: _saving ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kNavy,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 0,
                      ),
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.save_rounded, size: 18),
                      label: Text(
                        _saving
                            ? 'Đang lưu...'
                            : 'Lưu quyền cho "$_selectedRoleName"',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHEET: THÊM / SỬA CA (Thiết kế lại F&B thực tế + Bộ chọn giờ hiện đại)
// ─────────────────────────────────────────────────────────────────────────────
class _ShiftFormSheet extends StatefulWidget {
  final String storeId;
  final ShiftConfig? existing;
  final List<ShiftConfig> existingShifts;
  final VoidCallback onSaved;
  final bool isDialog;
  const _ShiftFormSheet({
    required this.storeId,
    this.existing,
    this.existingShifts = const [],
    required this.onSaved,
    this.isDialog = false,
  });
  @override
  State<_ShiftFormSheet> createState() => _ShiftFormSheetState();
}

class _ShiftFormSheetState extends State<_ShiftFormSheet> {
  late final TextEditingController _nameCtrl;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  String _color = '#0EA5E9';
  String? _errorMsg;
  bool _saving = false;

  static const _quickDurations = <int>[4, 5, 6, 8, 9, 10, 12];

  static const _colors = [
    '#0EA5E9',
    '#F59E0B',
    '#8B5CF6',
    '#10B981',
    '#EF4444',
    '#F97316',
    '#EC4899',
    '#1C2151',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _startTime = TimeOfDay(
      hour: e?.startHour ?? 7,
      minute: e?.startMinute ?? 0,
    );
    _endTime = TimeOfDay(
      hour: e?.endHour ?? 12,
      minute: e?.endMinute ?? 0,
    );
    _color = e?.color ?? '#0EA5E9';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _applyPreset(ShiftPresetOption p) {
    HapticFeedback.selectionClick();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _nameCtrl.text = p.name;
      _startTime = TimeOfDay(hour: p.startHour, minute: p.startMinute);
      _endTime = TimeOfDay(hour: p.endHour, minute: p.endMinute);
      _color = p.color;
      _errorMsg = null;
    });
  }

  void _applyQuickDuration(int hours) {
    HapticFeedback.selectionClick();
    final next = addMinutesToTime(
      _startTime.hour,
      _startTime.minute,
      hours * 60,
    );
    setState(() {
      _endTime = TimeOfDay(hour: next.hour, minute: next.minute);
      _errorMsg = null;
    });
  }

  Future<void> _pickTime(bool isStart) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final accent = parseShiftHexColor(_color);
    final picked = await showFnbTimePicker(
      context: context,
      initialTime: isStart ? _startTime : _endTime,
      title: isStart ? 'Giờ bắt đầu ca' : 'Giờ kết thúc ca',
      subtitle: isStart
          ? 'Mốc giờ mở ca theo định dạng 24 giờ'
          : 'Chọn giờ đóng ca hoặc bấm nhanh +4h / +5h / +8h',
      isEndPicker: !isStart,
      referenceStartTime: isStart ? null : _startTime,
      pairedEndTime: isStart ? _endTime : null,
      accentColor: accent,
    );
    if (picked != null && mounted) {
      setState(() {
        if (isStart) {
          _startTime = picked;
        } else {
          _endTime = picked;
        }
        _errorMsg = null;
      });
    }
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _errorMsg = 'Vui lòng nhập tên ca');
      return;
    }
    if (shiftDurationMinutes(
          _startTime.hour,
          _startTime.minute,
          _endTime.hour,
          _endTime.minute,
        ) <=
        0) {
      setState(
        () => _errorMsg = 'Giờ bắt đầu và giờ kết thúc không được trùng nhau',
      );
      return;
    }
    if (widget.storeId.isEmpty) {
      setState(
        () => _errorMsg = 'Lỗi: storeId rỗng — thử đăng xuất và đăng nhập lại',
      );
      return;
    }
    setState(() {
      _saving = true;
      _errorMsg = null;
    });
    try {
      final e = widget.existing;
      if (e == null) {
        await ShiftConfigService.createShift(
          storeId: widget.storeId,
          name: name,
          startHour: _startTime.hour,
          startMinute: _startTime.minute,
          endHour: _endTime.hour,
          endMinute: _endTime.minute,
          color: _color,
        );
      } else {
        await ShiftConfigService.updateShift(
          shiftId: e.id,
          name: name,
          color: _color,
          startHour: _startTime.hour,
          startMinute: _startTime.minute,
          endHour: _endTime.hour,
          endMinute: _endTime.minute,
        );
      }
      if (!mounted) return;
      Navigator.pop(context);
      widget.onSaved();
    } catch (err, st) {
      AppLogger.error('nhan_vien_screen', 'Lỗi lưu ca làm việc: $err', err, st);
      if (mounted) {
        setState(() {
          _saving = false;
          _errorMsg = 'Lưu ca thất bại. Hãy chụp lại báo chủ app.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = parseShiftHexColor(_color);
    final durationMins = shiftDurationMinutes(
      _startTime.hour,
      _startTime.minute,
      _endTime.hour,
      _endTime.minute,
    );
    final overlaps = findOverlapsForDraft(
      existingShifts: widget.existingShifts,
      editingShiftId: widget.existing?.id,
      draftName: _nameCtrl.text,
      startHour: _startTime.hour,
      startMinute: _startTime.minute,
      endHour: _endTime.hour,
      endMinute: _endTime.minute,
    );
    final viewInsets = MediaQuery.viewInsetsOf(context).bottom;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: widget.isDialog
            ? BorderRadius.circular(24)
            : const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: viewInsets),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Header gọn + nút ! + nút X ──
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
                child: Column(
                  children: [
                    if (!widget.isDialog)
                      Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.existing == null
                                    ? 'Thêm ca làm việc'
                                    : 'Sửa ca làm việc',
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: _kNavy,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Chọn mẫu F&B có sẵn hoặc chỉnh khung giờ theo quán',
                                style: TextStyle(fontSize: 12, color: _kMuted),
                              ),
                            ],
                          ),
                        ),
                        const ShiftInfoHintButton(
                          title: 'Thiết lập khung giờ ca',
                          whatIsIt:
                              'Định nghĩa tên ca và khoảng giờ hoạt động (24h). Nếu giờ kết thúc nhỏ hơn giờ bắt đầu (VD 22:00 → 06:00), hệ thống tự nhận là ca qua đêm sang ngày hôm sau.',
                          tip:
                              'Chọn nhanh theo khung giờ quán hay dùng (Ca Sáng 07:00–12:00, Ca Chiều 12:00–17:00, Ca Tối 17:00–22:00) hoặc chọn Giờ bắt đầu rồi bấm +4h / +5h / +8h.',
                        ),
                        IconButton(
                          tooltip: 'Đóng',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: _kMuted,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _kBorder),

              // ── Body cuộn mượt ──
              Flexible(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Banner lỗi inline
                      if (_errorMsg != null) ...[
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color(0xFFFECACA),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 16,
                                color: Color(0xFFB91C1C),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMsg!,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFB91C1C),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // 1. Mẫu ca F&B thực tế (hiện rõ khung giờ trên chip)
                      const Text(
                        'Chọn nhanh mẫu ca F&B',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: kSingleShiftPresets.map((p) {
                          final isSelected =
                              _nameCtrl.text.trim().toLowerCase() ==
                                  p.name.toLowerCase() &&
                              _startTime.hour == p.startHour &&
                              _startTime.minute == p.startMinute &&
                              _endTime.hour == p.endHour &&
                              _endTime.minute == p.endMinute;
                          final c = parseShiftHexColor(p.color);
                          return InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _applyPreset(p),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? c.withValues(alpha: 0.12)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected
                                      ? c
                                      : const Color(0xFFE5E7F0),
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: c,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    p.name,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: isSelected ? c : _kNavy,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    p.timeRangeLabel,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isSelected
                                          ? c.withValues(alpha: 0.85)
                                          : _kMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),

                      // 2. Tên ca
                      TextField(
                        controller: _nameCtrl,
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        onChanged: (_) => setState(() => _errorMsg = null),
                        decoration: InputDecoration(
                          labelText: 'Tên ca',
                          hintText: 'VD: Ca Sáng, Ca Trưa, Ca Gãy Tối...',
                          prefixIcon: Icon(
                            iconForShiftTime(
                              _startTime.hour,
                              _startTime.minute,
                              _endTime.hour,
                              _endTime.minute,
                            ),
                            color: accent,
                          ),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: Color(0xFFE5E7F0),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 3. Khung giờ ca + Bộ chọn giờ F&B + Chọn nhanh số tiếng
                      const Row(
                        children: [
                          Text(
                            'Khung giờ làm việc (24h)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _kNavy,
                            ),
                          ),
                          Spacer(),
                          Text(
                            'Chạm vào giờ để đổi',
                            style: TextStyle(fontSize: 11, color: _kMuted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _ShiftTimeTile(
                              key: const ValueKey('shift_start_time_btn'),
                              label: 'Giờ bắt đầu',
                              timeText: formatTime24(
                                _startTime.hour,
                                _startTime.minute,
                              ),
                              icon: Icons.play_arrow_rounded,
                              accent: accent,
                              onTap: () => _pickTime(true),
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(
                              Icons.arrow_forward_rounded,
                              color: _kMuted,
                              size: 18,
                            ),
                          ),
                          Expanded(
                            child: _ShiftTimeTile(
                              key: const ValueKey('shift_end_time_btn'),
                              label: 'Giờ kết thúc',
                              timeText: formatTime24(
                                _endTime.hour,
                                _endTime.minute,
                              ),
                              icon: Icons.stop_rounded,
                              accent: accent,
                              onTap: () => _pickTime(false),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Thanh chọn nhanh thời lượng ca từ giờ bắt đầu
                      Row(
                        children: [
                          const Text(
                            'Độ dài nhanh:',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _kMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: _quickDurations.map((hrs) {
                                  final selected = durationMins == hrs * 60;
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => _applyQuickDuration(hrs),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? _kOrange
                                              : const Color(0xFFFFF8F0),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: selected
                                                ? _kOrange
                                                : const Color(0xFFFED7AA),
                                          ),
                                        ),
                                        child: Text(
                                          '${hrs}h',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: selected
                                                ? Colors.white
                                                : const Color(0xFF9A3412),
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
                      const SizedBox(height: 10),

                      // Preview thanh 24h + thời lượng + cảnh báo qua đêm / giao ca
                      ShiftDraftTimelinePreview(
                        startHour: _startTime.hour,
                        startMinute: _startTime.minute,
                        endHour: _endTime.hour,
                        endMinute: _endTime.minute,
                        accentColor: accent,
                        overlaps: overlaps,
                      ),
                      const SizedBox(height: 14),

                      // 4. Màu nhận diện ca
                      const Text(
                        'Màu nhận diện ca',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 9,
                        runSpacing: 8,
                        children: _colors.map((hex) {
                          final selected = hex == _color;
                          return GestureDetector(
                            onTap: () => setState(() => _color = hex),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: parseShiftHexColor(hex),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: selected
                                      ? _kNavy
                                      : Colors.transparent,
                                  width: 2.5,
                                ),
                              ),
                              child: selected
                                  ? const Icon(
                                      Icons.check_rounded,
                                      color: Colors.white,
                                      size: 16,
                                    )
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Sticky Save Button ──
              Container(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: _kBorder)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: _kNavy,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _saving
                        ? const SizedBox(
                            height: 18,
                            width: 18,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.check_rounded, size: 19),
                    label: Text(
                      widget.existing == null
                          ? 'Tạo ca làm việc'
                          : 'Lưu thay đổi',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShiftTimeTile extends StatelessWidget {
  final String label;
  final String timeText;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  const _ShiftTimeTile({
    super.key,
    required this.label,
    required this.timeText,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF8FAFC),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFDDE2EE)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 14, color: accent),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _kMuted,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: accent.withValues(alpha: 0.75),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                timeText,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: _kNavy,
                  fontFeatures: [FontFeature.tabularFigures()],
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
// TABLET RIGHT PANEL — Staff Summary Sidebar
// ─────────────────────────────────────────────────────────────────────────────
class _StaffRightPanel extends ConsumerWidget {
  final AsyncValue<List<StaffMember>> staffAsync;
  const _StaffRightPanel({required this.staffAsync});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = staffAsync.value ?? [];
    final active = staff.where((s) => s.isClockedIn).length;
    final inactive = staff.length - active;
    final storeRoles = ref.watch(storeRolesProvider).value ?? [];

    // Group by resolved role name
    final roleGroups = <String, int>{};
    for (final s in staff) {
      final name = s.isOwner
          ? 'Chủ quán'
          : _resolveRole(s.role, storeRoles).name;
      roleGroups[name] = (roleGroups[name] ?? 0) + 1;
    }

    return Container(
      color: const Color(0xFFF5F0EA),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 80),
        children: [
          _SRightCard(
            title: 'Tổng quan',
            icon: Icons.groups_rounded,
            child: Column(
              children: [
                _SStatRow(
                  label: 'Tổng NV',
                  value: '${staff.length}',
                  color: _kNavy,
                ),
                const Divider(height: 1),
                _SStatRow(
                  label: 'Đang làm ca',
                  value: '$active',
                  color: const Color(0xFF22C55E),
                ),
                const Divider(height: 1),
                _SStatRow(
                  label: 'Chưa vào ca',
                  value: '$inactive',
                  color: _kMuted,
                ),
              ],
            ),
          ),
          if (roleGroups.isNotEmpty) ...[
            const SizedBox(height: 12),
            _SRightCard(
              title: 'Theo vai trò',
              icon: Icons.badge_rounded,
              child: Column(
                children: roleGroups.entries.map((e) {
                  return _SStatRow(
                    label: e.key,
                    value: '${e.value}',
                    color: _kOrange,
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SRightCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;
  const _SRightCard({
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

class _SStatRow extends StatelessWidget {
  final String label, value;
  final Color color;
  const _SStatRow({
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
